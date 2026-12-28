"""Read Maestro flows (YAML) and run them in an app from ./run.

load() checks a whole flow, with the flows it calls, before anything is built. play() then sends the app one
command at a time. Flow.swift finds the elements. Command names, defaults and waits follow Maestro 0d41142.
"""

import json
import os
import re
import select
import shutil
import signal
import subprocess
import time

LOOKUP, OPTIONAL_LOOKUP, SCROLL = 17000, 7000, 20000
MAX_ERASE = 50
# How far one scroll goes, and the height of the screen that percentages are of, in points.
PAGE, HEIGHT = 400, 874
MAX_STEPS = 4096
MAX_DEPTH = 32
SUFFIXES = (".yaml", ".yml")
TERM = r"""([A-Za-z_]\w*|maestro\.platform|"[^"\\]*"|'[^'\\]*')"""
EXPRESSION = re.compile(rf"{TERM}(?:\s*(\|\||\?\?|[=!]==?)\s*{TERM})?")
PLATFORMS = ("android", "ios", "web")

SELECTOR = {"text", "id", "index", "enabled", "checked", "focused"}
NO_EFFECT = {"label", "optional", "retryTapIfNoChange", "waitToSettleTimeoutMs", "waitUntilVisible"}
LAYOUT = "it needs positions on the screen, which this host does not compute"
REASONS = {
    **dict.fromkeys(("below", "above", "leftOf", "rightOf", "width", "height", "tolerance", "point"), LAYOUT),
    **dict.fromkeys(("childOf", "containsChild", "containsDescendants"),
                    "the host's groups differ from those iOS reports"),
    "selected": "the host does not record which tab or option is selected",
    "traits": "the host records no accessibility traits",
    "css": "it is for web pages",
}

NOTES = {
    "back": "Tapped the navigation Back button. On iOS, Maestro's back does nothing",
    "clearKeychain": "The host has no keychain, so there was nothing to clear",
    "hideKeyboard": "The host has no keyboard. The field lost its focus",
    "permissions": "Permissions have no effect here",
    "pressKey Enter": "Ran the field's submit actions. The field lost its focus unless the app chose another",
    "sideways": "Sideways scrolling is not supported: looked for the element without scrolling",
    "takeScreenshot": "Saved as an SVG drawing, not a PNG of a device",
    "waitForAnimationToEnd": "The host has no animations, so this did not wait",
}


class FlowError(ValueError):
    """Everything in a flow that this host cannot run."""


def is_flow(path):
    return path.suffix.lower() in SUFFIXES or path.is_dir()


def read(path):
    try:
        import yaml
    except ImportError:
        raise ValueError(
            "Maestro flows need PyYAML. Install it with 'sudo apt install python3-yaml' or 'python3 -m pip install pyyaml'"
        ) from None
    try:
        text = path.read_text(encoding="utf-8-sig")
        return yaml, [node for node in yaml.compose_all(text, getattr(yaml, "CSafeLoader", yaml.SafeLoader)) if node is not None]
    except UnicodeDecodeError:
        raise FlowError(f"{path.name}: not UTF-8 text") from None
    except yaml.YAMLError as error:
        mark = getattr(error, "problem_mark", None)
        line = f":{mark.line + 1}" if mark else ""
        raise FlowError(f"{path.name}{line}: not valid YAML: {getattr(error, 'problem', None) or error}") from None


class Reader:
    """Turns one flow file into steps. Collects problems instead of stopping at the first."""

    def __init__(self, path, env, problems, parents=(), apps=()):
        self.path, self.env, self.problems, self.apps = path, dict(env), problems, apps
        self.parents = (*parents, path)
        self.yaml, self.documents = read(path)

    def where(self, node):
        return f"{self.path.name}:{node.start_mark.line + 1}"

    def reject(self, node, message):
        self.problems.append(f"{self.where(node)}: {message}")

    def kind(self, node):
        return {self.yaml.ScalarNode: "text", self.yaml.SequenceNode: "list"}.get(type(node), "map")

    def is_null(self, node):
        return self.kind(node) == "text" and node.tag == "tag:yaml.org,2002:null"

    def fields(self, node, command, allowed):
        """The named options of a command. An option this host does not know is a problem, never ignored."""
        found = {}
        for key, value in node.value:
            name = key.value if self.kind(key) == "text" else "?"
            if name in found:
                self.reject(key, f"{command} has two {name} options")
            elif name not in allowed:
                reason = REASONS.get(name)
                self.reject(key, f"{command} option {name!r} is not supported" + (f": {reason}" if reason else ""))
            else:
                found[name] = value
        return found

    def text(self, node, command):
        if self.kind(node) != "text" or self.is_null(node):
            self.reject(node, f"{command} needs text here")
            return ""
        return self.expand(node, command)

    def expand(self, node, command):
        """Replace ${NAME}, ${NAME || 'text'} and ${NAME == 'text'}. Anything else inside ${} is JavaScript."""

        def term(text, match):
            if text[0] in "\"'":
                return text[1:-1]
            if text == "maestro.platform":
                return "ios"
            if text not in self.env:
                self.reject(node, f"{command} uses {match[0]}, which has no value. "
                                  f"Pass -e {text}=VALUE or set it under env")
            return self.env.get(text, "")

        def value(match):
            body = match[1].strip()
            if not body:
                return ""
            parts = EXPRESSION.fullmatch(body)
            if not parts:
                self.reject(node, f"{command} uses JavaScript, which is not supported: {match[0]}")
                return ""
            left, operator, right = parts.groups()
            if operator in ("||", "??"):
                return self.env.get(left) or term(right, match)
            if operator:
                return str((term(left, match) == term(right, match)) == (operator[0] == "=")).lower()
            return term(left, match)

        return re.sub(r"\\(\$\{[^$]*\})", r"\1", re.sub(r"(?<!\\)\$\{([^$]*?)\}", value, node.value))

    def flag(self, node, command, default=False):
        if node is None:
            return default
        text = self.text(node, command).lower()
        if text not in ("true", "false"):
            self.reject(node, f"{command} needs true or false here, not {text!r}")
        return text == "true"

    def number(self, node, command, default=None, minimum=0, maximum=86_400_000):
        if node is None:
            return default
        text = self.text(node, command)
        try:
            value = int(float(text.replace("_", "")))
        except (ValueError, OverflowError):
            value = None
        if value is None or not minimum <= value <= maximum:
            if text:
                self.reject(node, f"{command} needs a whole number from {minimum} here, not {text!r}")
            return default if default is not None else minimum
        return value

    def variables(self, node):
        if self.kind(node) != "map":
            return self.reject(node, "env needs NAME: value lines")
        for key, value in node.value:
            if self.is_null(value):
                self.reject(key, f"env {key.value} has no value")
            else:
                self.env[key.value] = self.text(value, "env")

    def selector(self, node, command, extra=()):
        """A string is a text pattern. Returns the selector, its description and the other options."""
        if self.kind(node) == "text":
            selector, options = {"text": self.text(node, command)}, {}
        elif self.kind(node) == "map":
            options = self.fields(node, command, SELECTOR | NO_EFFECT | set(extra))
            selector = {name: self.text(options[name], command) for name in ("text", "id") if name in options}
            if "index" in options:
                selector["index"] = self.number(options["index"], command, minimum=-10**6)
            for name in ("enabled", "checked", "focused"):
                if name in options:
                    selector[name] = self.flag(options[name], command)
            if not selector and not any(name in REASONS for name in (key.value for key, _ in node.value)):
                self.reject(node, f"{command} names no element. Give it a text or an id")
        else:
            self.reject(node, f"{command} needs a text or an id")
            selector, options = {}, {}
        named = [json.dumps(selector["text"], ensure_ascii=False)] if "text" in selector else []
        named += [f"{name} {value if name in ('id', 'index') else str(value).lower()}"
                  for name, value in selector.items() if name != "text"]
        return selector, " ".join(named), options

    def condition(self, node, command):
        """Returns (None, why) if it can never hold here, or the (op, selector, description) checks to make."""
        if self.kind(node) != "map":
            self.reject(node, f"{command} needs a condition such as visible: Text")
            return [], None
        options = self.fields(node, command, {"platform", "visible", "notVisible", "true", "label", "optional"})
        if "platform" in options:
            platform = self.text(options["platform"], command).lower()
            if platform not in PLATFORMS:
                self.reject(options["platform"], f"{command} has an unknown platform {platform!r}")
            elif platform != "ios":
                return None, f"this app runs as iOS, not {platform}"
        if "true" in options:
            value = self.text(options["true"], command).strip()
            zero = re.fullmatch(r"[+-]?0*\.?0*", value) and "0" in value
            if not value or value.lower() == "false" or value in ("undefined", "null") or zero:
                return None, "its condition is not true"
        checks = []
        for name, op in (("visible", "find"), ("notVisible", "gone")):
            if name in options:
                selector, described, _ = self.selector(options[name], f"{command} {name}")
                checks.append([op, selector, f"{'visible' if op == 'find' else 'not visible'} {described}"])
        return checks, None

    def flow(self):
        """Config, then commands."""
        documents = self.documents
        if len(documents) != 2 or self.kind(documents[0]) != "map" or self.kind(documents[1]) != "list":
            raise FlowError(f"{self.path.name}: not a Maestro flow. Expected appId, a line with ---, then a list of commands")
        config = {key.value: value for key, value in documents[0].value if self.kind(key) == "text"}
        if "url" in config:
            self.reject(config["url"], "web flows (url) are not supported")
        elif "appId" not in config:
            self.reject(documents[0], "the flow has no appId")
        else:
            self.apps = (*self.apps, config["appId"].value)
        if "env" in config:
            self.variables(config["env"])
        self.name = config["name"].value if "name" in config else self.path.stem
        steps = self.commands(config["onFlowStart"]) if "onFlowStart" in config else []
        steps += self.commands(documents[1])
        if "onFlowComplete" in config:
            steps += self.commands(config["onFlowComplete"])
        return steps

    def commands(self, node):
        if self.kind(node) != "list":
            self.reject(node, "expected a list of commands")
            return []
        steps = []
        for item in node.value:
            if self.kind(item) == "text":
                name, value = item.value, None
            elif self.kind(item) == "map" and len(item.value) == 1 and self.kind(item.value[0][0]) == "text":
                name, value = item.value[0][0].value, item.value[0][1]
            else:
                self.reject(item, "expected one command here. Check the indentation and the dash")
                continue
            method = getattr(self, "do_" + ("hideKeyboard" if name == "hide keyboard" else name), None)
            if method is None:
                self.reject(item, f"{name} is not supported")
            elif value is None and name not in BARE:
                self.reject(item, f"{name} needs a value")
            elif value is not None and self.is_null(value):
                self.reject(item, f"{name} has an empty value")
            else:
                steps.extend(method(item, name, value) or ())
        return steps

    def step(self, item, op, title, options=None, note=None, **values):
        options = options or {}
        step = {"op": op, "line": self.where(item), "title": title, **values}
        if self.flag(options.get("optional"), title):
            step["optional"] = True
        if note:
            step["note"] = NOTES[note]
        return [step]

    def options(self, item, name, value, allowed=()):
        """Options of a command that can stand alone."""
        if value is None:
            return {}
        if self.kind(value) != "map":
            self.reject(value, f"{name} takes no such value")
            return {}
        return self.fields(value, name, {"label", "optional", *allowed})

    def same_app(self, node, name):
        # An appId often comes from a variable. There is only one app here, so an unset variable is harmless.
        if node.value not in self.apps and not any("${" in name for name in (node.value, *self.apps)):
            self.reject(node, f"{name} names another app, {node.value!r}. Only the app under test can run")

    def do_launchApp(self, item, name, value):
        options = {}
        if value is not None and self.kind(value) == "text":
            self.same_app(value, name)
        else:
            options = self.options(item, name, value, ("appId", "clearState", "clearKeychain", "stopApp", "permissions"))
        if "appId" in options:
            self.same_app(options["appId"], name)
        note = "permissions" if "permissions" in options else None
        if self.flag(options.get("clearKeychain"), name):
            note = note or "clearKeychain"
        return self.step(item, "launch", name, options, note, clear=self.flag(options.get("clearState"), name),
                         stop=self.flag(options.get("stopApp"), name, True))

    def app_command(self, item, name, value, op):
        if value is not None and self.kind(value) == "text":
            self.same_app(value, name)
            value = None
        options = self.options(item, name, value, ("appId",))
        if "appId" in options:
            self.same_app(options["appId"], name)
        return self.step(item, op, name, options)

    def do_stopApp(self, item, name, value):
        return self.app_command(item, name, value, "stop")

    do_killApp = do_stopApp

    def do_clearState(self, item, name, value):
        return self.app_command(item, name, value, "clear")

    def do_tapOn(self, item, name, value, count=None):
        selector, described, options = self.selector(value, name, ("repeat", "delay"))
        count = count or max(1, self.number(options.get("repeat"), name, 1, maximum=1000))
        times = f" {count} times" if count > 1 else ""
        return self.step(item, "tap", f"{name} {described}{times}", options, selector=selector, count=count)

    def do_doubleTapOn(self, item, name, value):
        return self.do_tapOn(item, name, value, 2)

    def do_assertVisible(self, item, name, value):
        selector, described, options = self.selector(value, name)
        return self.step(item, "find" if name == "assertVisible" else "gone", f"{name} {described}", options,
                         selector=selector)

    do_assertNotVisible = do_assertVisible

    def do_extendedWaitUntil(self, item, name, value):
        options = self.fields(value, name, {"visible", "notVisible", "timeout", "label", "optional"}) \
            if self.kind(value) == "map" else {}
        wait = self.number(options.get("timeout"), name, LOOKUP)
        steps = []
        for key, op in (("visible", "find"), ("notVisible", "gone")):
            if key in options:
                selector, described, _ = self.selector(options[key], f"{name} {key}")
                steps += self.step(item, op, f"{name} {key} {described}", options, selector=selector, wait=wait)
        if not steps:
            self.reject(item, f"{name} needs visible or notVisible")
        return steps

    def do_inputText(self, item, name, value):
        options = {}
        if self.kind(value) == "map":
            options = self.fields(value, name, {"text", "label", "optional"})
            if "text" not in options:
                return self.reject(item, f"{name} needs a text")
            value = options["text"]
        text = self.text(value, name)
        return self.step(item, "type", f"{name} {json.dumps(text, ensure_ascii=False)}", options, text=text)

    def do_eraseText(self, item, name, value):
        options = {}
        if value is not None and self.kind(value) == "text":
            count = self.number(value, name)
        else:
            options = self.options(item, name, value, ("charactersToErase",))
            count = self.number(options.get("charactersToErase"), name, MAX_ERASE)
        return self.step(item, "erase", f"{name} {count}", options, count=count)

    def do_pressKey(self, item, name, value):
        options = {}
        if self.kind(value) == "map":
            options = self.fields(value, name, {"key", "label", "optional"})
            if "key" not in options:
                return self.reject(item, f"{name} needs a key")
            value = options["key"]
        key = self.text(value, name).lower()
        if key == "back":
            return self.do_back(item, f"{name} Back", None)
        if key == "enter":
            return self.step(item, "submit", f"{name} Enter", options, "pressKey Enter")
        if key == "backspace":
            return self.step(item, "erase", f"{name} Backspace", options, count=1)
        return self.reject(item, f"{name} {value.value} is not supported")

    def do_back(self, item, name, value):
        return self.step(item, "back", name, self.options(item, name, value), "back")

    def do_hideKeyboard(self, item, name, value):
        return self.step(item, "hide", name, self.options(item, name, value), "hideKeyboard")

    def do_scroll(self, item, name, value):
        return self.step(item, "scroll", name, self.options(item, name, value), acts=True, scroll=PAGE)

    def do_clearKeychain(self, item, name, value):
        return self.step(item, "look", name, self.options(item, name, value), name)

    def do_waitForAnimationToEnd(self, item, name, value):
        return self.step(item, "look", name, self.options(item, name, value, ("timeout",)), name, acts=True)

    def do_takeScreenshot(self, item, name, value):
        options = {}
        if self.kind(value) == "map":
            options = self.fields(value, name, {"path", "label", "optional"})
            if "path" not in options:
                return self.reject(item, f"{name} needs a path")
            value = options["path"]
        return self.step(item, "look", f"{name} {self.text(value, name)}", options, name)

    def do_scrollUntilVisible(self, item, name, value):
        options = self.fields(value, name, {
            "element", "direction", "timeout", "speed", "visibilityPercentage", "centerElement",
            "waitToSettleTimeoutMs", "label", "optional",
        }) if self.kind(value) == "map" else {}
        if "element" not in options:
            return self.reject(item, f"{name} needs an element")
        selector, described, _ = self.selector(options["element"], name)
        direction = self.text(options["direction"], name).upper() if "direction" in options else "DOWN"
        points = {"DOWN": {"scroll": PAGE}, "UP": {"scroll": -PAGE}}.get(direction, {})
        return self.step(item, "find", f"{name} {described}", options, None if points else "sideways", selector=selector, acts=True,
                         wait=self.number(options.get("timeout"), name, SCROLL), **points)

    def do_swipe(self, item, name, value):
        """Vertical swipes scroll. Others could page or delete, so they are refused."""
        options = self.fields(value, name, {
            "direction", "start", "end", "from", "duration", "waitToSettleTimeoutMs", "label", "optional",
        }) if self.kind(value) == "map" else {}
        if "direction" in options:
            title = self.text(options["direction"], name).upper()
            vertical, points = title in ("UP", "DOWN"), PAGE if title == "UP" else -PAGE
        elif "start" in options and "end" in options:
            start, end = (self.text(options[key], name) for key in ("start", "end"))
            title = f"{start} to {end}"
            places = [re.fullmatch(r"\s*(\d+)%?\s*,\s*(\d+)(%?)\s*", text) for text in (start, end)]
            vertical = all(places) and abs(int(places[0][2]) - int(places[1][2])) > abs(int(places[0][1]) - int(places[1][1]))
            points = (int(places[0][2]) - int(places[1][2])) * (HEIGHT / 100 if places[0][3] else 1) if vertical else 0
        else:
            return self.reject(item, f"{name} needs a direction, or a start and an end")
        if not vertical:
            return self.reject(item, f"{name} {title} is not supported: only vertical swipes, which scroll, can run here")
        if "from" in options:
            selector, described, _ = self.selector(options["from"], f"{name} from")
            return self.step(item, "scroll", f"{name} {title} from {described}", options, selector=selector, acts=True, scroll=points)
        return self.step(item, "scroll", f"{name} {title}", options, acts=True, scroll=points)

    def do_retry(self, item, name, value):
        options = self.fields(value, name, {"maxRetries", "file", "env", "commands", "label", "optional"}) \
            if self.kind(value) == "map" else {}
        retries = min(3, self.number(options.pop("maxRetries", None), name, 1))
        steps = self.nested(item, name, options)
        return steps and self.step(item, "retry", name, options, retries=retries, steps=steps)

    def do_repeat(self, item, name, value):
        options = self.fields(value, name, {"times", "while", "commands", "label", "optional"}) \
            if self.kind(value) == "map" else {}
        if "commands" not in options:
            return self.reject(item, f"{name} needs commands")
        times = self.number(options.get("times"), name, MAX_STEPS)
        checks, never = self.condition(options["while"], f"{name} while") if "while" in options else ([], None)
        if checks is None:
            return self.step(item, "skip", f"{name} (skipped: {never})")
        return self.step(item, "repeat", name, options, times=times, checks=checks,
                         steps=self.commands(options["commands"]))

    def nested(self, item, name, options):
        """The commands of a runFlow or retry, from its file or its list, with its own variables."""
        if ("file" in options) == ("commands" in options):
            return self.reject(item, f"{name} needs either a file or commands")
        path = self.text(options["file"], name) if "file" in options else None
        saved = self.env.copy()
        if "env" in options:
            self.variables(options["env"])
        steps = self.included(item, name, path) if path else self.commands(options.get("commands", item))
        self.env = saved
        return steps

    def do_runFlow(self, item, name, value):
        options = {"file": value}
        if self.kind(value) == "map":
            options = self.fields(value, name, {"file", "when", "env", "commands", "label", "optional"})
        title = f"{name} {options['file'].value}" if "file" in options else name
        checks, never = self.condition(options["when"], f"{name} when") if "when" in options else ([], None)
        if checks is None:
            return self.step(item, "skip", f"{title} (skipped: {never})")
        steps = self.nested(item, name, options)
        if not steps or (not checks and "optional" not in options):
            return steps
        return self.step(item, "when", title, options, checks=checks, steps=steps)

    def included(self, item, command, name):
        path = (self.path.parent / name).resolve()
        if path in self.parents or len(self.parents) >= MAX_DEPTH:
            self.reject(item, f"{command} {name} calls itself")
            return []
        if not path.is_file():
            self.reject(item, f"{command} {name}: no such file")
            return []
        return Reader(path, self.env, self.problems, self.parents, self.apps).flow()


BARE = {"launchApp", "stopApp", "killApp", "clearState", "clearKeychain", "eraseText", "back", "hideKeyboard",
        "hide keyboard", "scroll", "waitForAnimationToEnd"}


def load(path, env=None):
    """Check a flow, or every flow in a folder as Maestro does, and return {name: steps}."""
    shell = {k: v for k, v in os.environ.items() if k.startswith("MAESTRO_") and v}
    files = [path]
    if path.is_dir():
        files = sorted(p for p in path.iterdir() if p.suffix.lower() in SUFFIXES and p.stem != "config")
        if not files:
            raise ValueError(f"No .yaml flows in {path}")
    suite, problems = {}, []
    for file in files:
        try:
            reader = Reader(file.resolve(), {**shell, "MAESTRO_FILENAME": file.stem, **(env or {})}, problems)
            steps = reader.flow()
        except FlowError as error:
            problems.append(str(error))
            continue
        if not steps:
            problems.append(f"{file.name}: the flow has no commands")
        name = reader.name if reader.name.strip() and reader.name not in suite else file.name
        suite[name] = steps
    if problems:
        listed = list(dict.fromkeys(problems))
        raise FlowError("This flow cannot run here, so nothing was run.\n" + "\n".join(listed[:50])
                        + (f"\nand {len(listed) - 50} more" if len(listed) > 50 else ""))
    return suite


class Unmet(Exception):
    """A command failed."""

    def __init__(self, message, waited=None):
        super().__init__(message)
        self.waited = waited


class Fatal(Unmet):
    """The app is gone or the host cannot go on. Not even an optional command survives this."""


class Session:
    """The app's process. Its files live in home, which a relaunch keeps and clearState empties."""

    def __init__(self, app, directory, timeout):
        self.app, self.directory, self.timeout = app, directory, timeout
        self.home = directory / "home"
        self.home.mkdir()
        self.process = self.pid = None
        self.unanswered = []

    def start(self, arguments=(), **environment):
        requests, send = os.pipe()
        self.receive, replies = os.pipe()
        self.send = os.fdopen(send, "wb")
        home = str(self.home)
        try:
            with open(self.directory / "app.log", "ab") as log:
                self.process = subprocess.Popen(
                    [self.app, "--swift-host-live", str(requests), str(replies), str(os.getpid()), *arguments],
                    pass_fds=(requests, replies), cwd=home, start_new_session=True,
                    env=dict(os.environ, HOME=home, TMPDIR=home, XDG_CACHE_HOME=home, **environment),
                    stdin=subprocess.DEVNULL, stdout=log, stderr=log,
                )
        finally:
            os.close(requests)
            os.close(replies)
        self.pid = self.process.pid
        self.pending = b""
        return self.reply(0)

    def stop(self):
        if self.process:
            try:
                os.killpg(self.process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            self.process.wait()
            self.send.close()
            os.close(self.receive)
            self.process = None

    def clear(self):
        shutil.rmtree(self.home)
        self.home.mkdir()

    def ask(self, wait=0, **request):
        if not self.process:
            raise Fatal("the app is not running. Use launchApp first")
        try:
            self.send.write(json.dumps(request).encode() + b"\n")
            self.send.flush()
        except BrokenPipeError:
            pass
        return self.reply(wait)

    def reply(self, wait):
        """--timeout limits each command, on top of the time the command itself may wait."""
        limit = time.monotonic() + self.timeout + wait / 1000
        poll = select.poll()
        poll.register(self.receive, select.POLLIN)
        parts = [self.pending]
        while b"\n" not in parts[-1]:
            left = limit - time.monotonic()
            if left <= 0 or not poll.poll(left * 1000):
                self.stop()
                raise Fatal(f"timed out: no answer from the app within {self.timeout}s")
            data = os.read(self.receive, 1 << 20)
            if not data:
                status = self.process.wait()
                self.stop()
                raise Fatal(f"the app exited with {status}; see app.log")
            parts.append(data)
        line, _, self.pending = b"".join(parts).partition(b"\n")
        reply = json.loads(line)
        self.unanswered = reply.get("unanswered", "").splitlines()
        return reply


class Run:
    def __init__(self, session):
        self.session = session
        self.steps, self.notes, self.frames = [], [], []
        self.unanswered = []
        self.tree = []
        self.last_change = time.monotonic()
        self.fresh = True

    def show(self, reply):
        frame = reply["frames"][-1]
        self.tree = frame["tree"]
        return frame.get("waited_ms")

    def begin(self, step, title=None):
        if len(self.steps) >= MAX_STEPS:
            raise Fatal(f"the flow ran {MAX_STEPS} steps without ending")
        self.steps.append(["maestro", step["line"], title or step["title"]])

    def end(self, waited=None, note=None):
        frame = {"step": len(self.steps), "tree": self.tree}
        if waited is not None:
            frame["waited_ms"] = waited
        self.frames.append(frame)
        if note:
            _, line, title = self.steps[-1]
            self.notes.append({"step": len(self.steps), "line": line, "command": title, "note": note})

    def wait(self, step, checking=False):
        """Maestro counts a lookup's time from the last command that changed something."""
        if "wait" in step and not checking:
            limit = step["wait"]
        else:
            limit = OPTIONAL_LOOKUP if checking or (step.get("optional") and step["op"] == "tap") else LOOKUP
        if step.get("acts"):
            return limit
        return max(0, round(limit - (time.monotonic() - self.last_change) * 1000))

    def ask(self, op, wait=None, **values):
        extra = {} if wait is None else {"timeout": wait}
        reply = self.session.ask(op=op, **extra, **values, wait=wait or 0)
        waited = self.show(reply)
        if reply["completed"] < 0:
            raise Fatal(reply["failure"])
        if reply["completed"] == 0:
            raise Unmet(reply["failure"], waited)
        return waited, reply.get("failure")

    def launch(self, step):
        if self.session.process and not step["stop"] and not step["clear"]:
            return None, "The app was already running"
        if self.fresh:
            return None, None
        self.remember_requests()
        self.session.stop()
        if step["clear"]:
            self.session.clear()
        reply = self.session.start()
        self.show(reply)
        if reply["completed"] < 0:
            raise Fatal(reply["failure"])
        return None, None

    def perform(self, step):
        op = step["op"]
        if op == "launch":
            return self.launch(step)
        if op in ("stop", "clear"):
            self.remember_requests()
            self.session.stop()
            if op == "clear":
                self.session.clear()
            return None, None
        if op in ("find", "gone") or op == "scroll" and "selector" in step:
            return self.ask(op, self.wait(step), **{k: step[k] for k in ("selector", "scroll") if k in step})
        if op == "tap":
            return self.ask(op, self.wait(step), selector=step["selector"], count=step["count"])
        return self.ask(op, **{k: step[k] for k in ("text", "count", "scroll") if k in step})

    def remember_requests(self):
        self.unanswered += [r for r in self.session.unanswered if r not in self.unanswered]
        self.session.unanswered = []

    def holds(self, step):
        """Whether a condition is met. Each one is a step of its own, so the report shows what was decided."""
        for op, selector, described in step["checks"]:
            self.begin(step, f"{step['title']} if {described}")
            try:
                waited, _ = self.ask(op, self.wait(step, checking=True), selector=selector)
            except Fatal:
                raise
            except Unmet as error:
                self.end(error.waited, "Condition not met, so its commands were skipped")
                return False
            self.end(waited)
        return True

    def commands(self, steps):
        for step in steps:
            op = step["op"]
            if op == "skip":
                self.begin(step)
                self.end()
            elif op == "retry":
                self.retry(step)
            elif op in ("when", "repeat"):
                self.group(step)
            else:
                self.begin(step)
                try:
                    waited, note = self.perform(step)
                except Fatal:
                    raise
                except Unmet as error:
                    if not step.get("optional"):
                        raise
                    self.end(error.waited, f"Optional, so the flow went on: {error}")
                    continue
                notes = [step.get("note"), note and note[0].upper() + note[1:]]
                self.end(waited, ". ".join(filter(None, notes)))
                self.fresh = False
                if step.get("acts") or op not in ("find", "gone", "look"):
                    self.last_change = time.monotonic()

    def group(self, step):
        count = 0
        try:
            while count < step.get("times", 1) and self.holds(step):
                before = len(self.steps)
                self.commands(step["steps"])
                count += 1
                if len(self.steps) == before:
                    break
        except Fatal:
            raise
        except Unmet as error:
            if not step.get("optional"):
                raise
            self.end(error.waited, f"The group is optional, so the flow went on: {error}")


    def retry(self, step):
        for left in range(step["retries"], -1, -1):
            try:
                return self.commands(step["steps"])
            except Fatal:
                raise
            except Unmet as error:
                if not left and not step.get("optional"):
                    raise
                more = "trying again" if left else "the group is optional, so the flow went on"
                self.end(error.waited, f"Failed, {more}: {error}")


def play(steps, app, directory, timeout):
    """Run one flow. Writes trace.json like the host does and returns its result fields."""
    session = Session(app, directory, timeout)
    run = Run(session)
    failure = None
    try:
        reply = session.start()
        run.show(reply)
        run.frames.append({"step": 0, "tree": run.tree})
        if reply["completed"] < 0:
            raise Fatal(reply["failure"])
        run.commands(steps)
    except Unmet as error:
        failure = error
        if not run.steps:
            run.steps.append(["maestro", steps[0].get("line", ""), "start the app"])
        elif run.frames[-1]["step"] != len(run.steps) and not isinstance(error, Fatal):
            run.end(error.waited)
        _, line, title = run.steps[-1]
        failure = f"{line} {title}: {failure}"
    finally:
        run.remember_requests()
        session.stop()
    trace = {"completed": len(run.steps) - bool(failure), "frames": run.frames}
    if failure:
        trace["failure"] = failure
    if run.unanswered:
        trace["unanswered"] = "\n".join(run.unanswered)
    if run.frames:
        (directory / "trace.json").write_text(json.dumps(trace, separators=(",", ":")))
    result = {"pid": session.pid, "steps": run.steps}
    if run.notes:
        result["notes"] = run.notes
    return result
