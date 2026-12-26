const $ = selector => document.querySelector(selector);
const tabs = document.querySelectorAll("nav button");
const controls = $("#controls");
const timing = $("#timing");
const message = $("#message");
let steps = [];
let pending = steps;
let running = false;
let lastFrame;
let scenario;
let watch;
let revision;

function element(tag, text) {
  const node = document.createElement(tag);
  node.textContent = text;
  return node;
}

function selectPane(id) {
  for (const tab of tabs) {
    const pane = document.getElementById(tab.getAttribute("aria-controls"));
    tab.setAttribute("aria-pressed", String(pane.id === id));
    pane.hidden = pane.id !== id;
  }
  if (id === "steps") {
    const row = $("li.failed");
    $("#steps").scrollTop = row ? row.offsetTop - $("#steps").clientHeight / 2 : $("#steps").scrollHeight;
  }
}

for (const tab of tabs) {
  tab.onclick = () => selectPane(tab.getAttribute("aria-controls"));
}

function record(step) {
  if (lastFrame?.failed) {
    const corrected = steps.slice();
    corrected[lastFrame.failed - 1] = step;
    run(corrected);
    return;
  }
  const previous = pending.at(-1);
  const replacing = step[0] === "enter" && previous?.[0] === "enter" && previous[1] === step[1];
  run([...(replacing ? pending.slice(0, -1) : pending), step]);
}

function position(control, label, kind, box) {
  const toggle = kind === "toggle";
  const rect = toggle ? label.previousElementSibling.previousElementSibling : label.previousElementSibling;
  const x = toggle ? label.x.baseVal[0].value : rect.x.baseVal.value;
  const y = rect.y.baseVal.value - (toggle ? 8 : 0);
  control.style.left = `${100 * x / box.width}%`;
  control.style.top = `${100 * y / box.height}%`;
  control.style.width = `${100 * (rect.x.baseVal.value + rect.width.baseVal.value - x) / box.width}%`;
  control.style.height = `${100 * (rect.height.baseVal.value + (toggle ? 16 : 0)) / box.height}%`;
}

function draw({svg, items, failed}) {
  const correction = failed && steps[failed - 1]?.[0] === "expect";
  $("#problem").hidden = true;
  $("#screen").inert = false;
  controls.inert = !!failed;
  $("#inspect").inert = false;
  const picture = new DOMParser().parseFromString(svg, "image/svg+xml").documentElement;
  const labels = picture.querySelectorAll("text");
  if (labels.length !== items.length) throw new Error("Unexpected Swift screen layout.");
  const inspector = document.createDocumentFragment();
  let index = 0;
  items.forEach(({kind, title, target, value, disabled}, i) => {
    const label = labels[i];
    const check = value === null ? ["expect", title] : ["value", target, value];
    const row = element("button", "");
    const description = value === null ? title : `${target} = ${JSON.stringify(value)}`;
    const detail = disabled ? "disabled" : kind === "button" && target !== title ? target : "";
    row.append(element("small", kind), element("span", description), element("small", detail));
    row.onclick = () => record(check);
    row.disabled = !!failed && !(correction && check[0] === "expect");
    inspector.append(row);

    if (kind === "text") {
      if (failed && !correction) return;
      label.classList.add("label");
      label.setAttribute("aria-label", correction ? `Replace step ${failed} with ${title}` : `Check ${title}`);
      label.onclick = () => record(check);
      const hint = document.createElementNS(picture.namespaceURI, "title");
      hint.textContent = correction ? `Replace step ${failed} with this text` : "Check this text";
      label.append(hint);
      return;
    }

    const field = kind === "field";
    const tag = field ? "input" : "button";
    let control = controls.children[index++];
    if (control?.dataset.kind !== kind || control.dataset.target !== target) {
      const next = document.createElement(tag);
      next.dataset.kind = kind;
      next.dataset.target = target;
      if (control) control.replaceWith(next);
      else controls.append(next);
      control = next;
    }
    control.setAttribute("aria-label", title || target);
    control.disabled = disabled;
    position(control, label, kind, picture.viewBox.baseVal);
    if (field) {
      if (control.value !== value) control.value = value;
      control.placeholder = title;
      control.enterKeyHint = "done";
      control.autocomplete = "off";
      control.oninput = event => {
        if (!event.isComposing) record(["enter", target, control.value]);
      };
      control.oncompositionend = () => record(["enter", target, control.value]);
      control.onkeydown = event => {
        if (event.key === "Enter" && !event.isComposing) control.blur();
      };
    } else {
      if (kind === "toggle") {
        control.setAttribute("role", "switch");
        control.setAttribute("aria-checked", String(value === "on"));
      }
      control.onclick = () => record(["tap", target]);
    }
  });
  while (controls.children.length > index) controls.lastChild.remove();
  $("#picture").replaceChildren(picture);
  $("#items").replaceChildren(inspector);
}

function checks() {
  return steps.filter(([op]) => op === "expect" || op === "value").length;
}

function displaySteps(failed) {
  $("#start").hidden = steps.length > 0;
  $("#count").textContent = steps.length;
  $("ol").replaceChildren(...steps.map(([op, ...args], i) => {
    const row = document.createElement("li");
    if (op === "expect" || op === "value") row.className = "check";
    row.append(element("strong", op), element("span", args.map(arg => JSON.stringify(arg)).join("  ")));
    if (i + 1 === failed) {
      row.className = "failed";
      row.append(element("small", "Failed"));
    } else if (i + 1 > failed) {
      row.className = "skipped";
      row.append(element("small", "Not run"));
    }
    return row;
  }));
  const lines = steps.map(step => "    " + JSON.stringify(step)).join(",\n");
  $("#json").textContent = `{\n  ${JSON.stringify(scenario)}: [\n${lines}\n  ]\n}\n`;
  selectPane("steps");
}

function disableTools() {
  const busy = running || (watch && !revision);
  $("#undo").disabled = $("#reset").disabled = busy || !steps.length || !lastFrame;
  $('[aria-controls="inspect"]').disabled = !lastFrame;
  $("#replay").disabled = busy;
  $("#export").disabled = running || !checks();
}

function setStatus(label, text, state = "") {
  timing.className = state;
  timing.textContent = label;
  timing.title = "";
  message.className = state === "error" ? "error" : "";
  message.textContent = text;
}

function unavailable(label, detail, hint) {
  lastFrame = null;
  $("#picture").replaceChildren();
  controls.replaceChildren();
  $("#items").replaceChildren();
  $("#problem h2").textContent = label;
  $("#problem p").textContent = detail;
  $("#problem").hidden = false;
  $("#screen").inert = false;
  displaySteps();
  setStatus(label, hint, "error");
}

function show(frame, elapsed, replay) {
  draw(frame);
  displaySteps(frame.failed);
  if (frame.failed) {
    const step = steps[frame.failed - 1];
    const hint = step?.[0] === "expect" && frame.error.includes(": expect ") ?
      `Expected ${JSON.stringify(step[1])}. Select replacement text on the screen or save a fix.` : frame.error;
    setStatus(`Step ${frame.failed} failed`, hint, "error");
    return;
  }
  const count = checks();
  const result = count ? `${count} ${count === 1 ? "check" : "checks"} passed.` :
    "Select text or inspect a value to enable export.";
  const label = watch ? "Watching" : "Live";
  setStatus(elapsed ? `${label} · ${elapsed} ms` : label, (replay ? "Replayed. " : "") + result, "live");
  if (elapsed) timing.title = "Time from request to updated screen, before browser paint";
}

async function run(next, replay = false) {
  pending = next;
  if (running) return;
  running = true;
  disableTools();
  const slow = setTimeout(() => {
    if (lastFrame) setStatus("Running…", "Replaying the recording…");
  }, 200);
  while (!watch || revision) {
    const attempt = pending;
    const requested = revision;
    try {
      const start = performance.now();
      const headers = {"Content-Type": "application/json"};
      if (watch) headers["X-Revision"] = revision;
      const response = await fetch("/frame", {
        method: "POST",
        headers,
        body: JSON.stringify(attempt),
      });
      const frame = await response.json();
      if (requested !== revision) continue;
      if (watch && response.status === 409) {
        building();
        break;
      }
      if (frame.buildError) {
        pending = steps;
        unavailable("Build failed", frame.buildError, "Fix the Swift error and save to replay.");
        break;
      }
      if (!response.ok && !(watch && frame.failed)) throw new Error(frame.error);
      lastFrame = frame;
      steps = attempt;
      if (watch) {
        try {
          sessionStorage.setItem(watch, JSON.stringify(steps));
        } catch {
          $("#storage").hidden = false;
        }
      }
      if (pending !== attempt) continue;
      show(frame, Math.round(performance.now() - start), replay && steps === next);
    } catch (error) {
      if (requested !== revision || pending !== attempt) continue;
      pending = steps;
      if (lastFrame) {
        draw(lastFrame);
        displaySteps(lastFrame.failed);
        setStatus("Failed", error.message + " Try Replay or reset the test.", "error");
      } else {
        unavailable("Replay failed", error.message, "Check the source and try Replay.");
      }
    }
    break;
  }
  clearTimeout(slow);
  running = false;
  disableTools();
}

function building() {
  revision = null;
  if (lastFrame?.failed) displaySteps();
  lastFrame = null;
  $("#screen").inert = $("#inspect").inert = true;
  setStatus("Building…", "Checking the saved source…");
  disableTools();
}

async function start() {
  try {
    const response = await fetch("/initial");
    const initial = await response.json();
    if (!response.ok) throw new Error(initial.error);
    scenario = initial.scenario ?? initial.name;
    $("#name").textContent = initial.name;
    document.title = `${initial.name} · Swift preview`;
    if (!initial.watch) {
      lastFrame = initial;
      show(initial);
      disableTools();
      return;
    }
    watch = initial.watch;
    steps = initial.steps;
    try {
      steps = JSON.parse(sessionStorage.getItem(watch)) ?? initial.steps;
    } catch {
      $("#storage").hidden = false;
    }
    pending = steps;
    displaySteps();
    building();
    const events = new EventSource("/changes");
    let timer;
    events.onmessage = ({data}) => {
      clearTimeout(timer);
      if (!data.startsWith(watch + ":")) {
        events.close();
        unavailable("Preview restarted", "Reload to open the new session.", "Export your steps before reloading.");
        return;
      }
      building();
      timer = setTimeout(() => {
        revision = data;
        run(pending);
      }, 45);
    };
    events.onerror = () => {
      clearTimeout(timer);
      revision = null;
      unavailable("Disconnected", "Waiting for the preview server.", "Reconnect or export your recording.");
      disableTools();
    };
  } catch (error) {
    unavailable("Preview unavailable", error.message, "Reload to try again.");
  }
}

$("#undo").onclick = () => run(steps.slice(0, -1));
$("#reset").onclick = () => run([]);
$("#replay").onclick = () => run(steps, true);
$("#export").onclick = () => {
  const file = new Blob([$("#json").textContent], {type: "application/json"});
  const link = document.createElement("a");
  link.href = URL.createObjectURL(file);
  link.download = "checks.json";
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 1000);
};
start();
