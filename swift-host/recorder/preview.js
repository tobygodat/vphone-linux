const $ = selector => document.querySelector(selector);
const tabs = document.querySelectorAll("nav button");
const controls = $("#controls");
const timing = $("#timing");
const message = $("#message");
const exact = $("#exact");
const limit = $("#limit");
const phone = $("#phone");
const isEntry = op => op === "enter" || op === "enterEnabled";
const isCheck = op => op === "expect" || op === "value" || op === "eventually";
let steps = [];
let pending = steps;
let running = false;
let lastFrame;
let scenario;
let watch;
let revision;
let live;
let changed = false;
let playing;
let sent = 0;
let known = [];
const pointer = trackPointer($("#screen"), () => lastFrame && !lastFrame.failed && (!live || revision) && pending.length < 127, record);
const scroll = trackScroll($("#screen"), () => lastFrame && !lastFrame.failed && (!live || revision) && pending.length < 127, record, pointer);
const pinch = trackPinch($("#screen"), () => lastFrame && !lastFrame.failed && (!live || revision) && pending.length < 127, record);
const touched = () => pointer.active || scroll.active || pinch.active;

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
  if (id === "inspect") $("#inspect").scrollTop = 0;
}

for (const tab of tabs) {
  tab.onclick = () => selectPane(tab.getAttribute("aria-controls"));
}

/** What the app already has of the last step, which can grow while a finger or wheel moves. */
function started(step) {
  const before = known[pending.length - 1];
  return before && step[0] === before[0] && step[1] === before[1] && `${step[2]} `.startsWith(`${before[2]} `) ? before : undefined;
}

function record(step) {
  if (step[0] === "pointer" && moving(step) && pending.length > sent && moving(pending.at(-1))) pending = pending.slice(0, -1);
  const joined = (!live || pending.length > sent) && join(pending.at(-1), step, live ? undefined : started(pending.at(-1)));
  if (!joined && following(step) && pending.length >= 127) {
    setStatus("Recording full", "Leave room for release. Start a new recording.");
    return;
  }
  if (live) {
    if (!revision || lastFrame?.failed) return;
    if (!joined && pending.length >= 128) {
      endLive("Recording full", "You can record up to 128 steps.");
      return;
    }
    pending = joined ? [...pending.slice(0, -1), joined] : [...pending, step];
    if (!running) advance();
    return;
  }
  if (lastFrame?.failed) {
    const corrected = steps.slice();
    corrected[lastFrame.failed - 1] = step;
    run(corrected);
    return;
  }
  if (joined) {
    run([...pending.slice(0, -1), joined]);
    return;
  }
  const previous = pending.at(-1);
  const replacing = isEntry(step[0]) && previous?.[0] === step[0] && previous[1] === step[1];
  run([...(replacing ? pending.slice(0, -1) : pending), step]);
}

$("#now").onclick = () => {
  if (exact.reportValidity()) record(["expect", exact.value]);
};
limit.oninput = () => limit.setCustomValidity("");
$("#assertion").onsubmit = event => {
  event.preventDefault();
  if (!/^[1-9][0-9]{0,4}$/.test(limit.value) || Number(limit.value) > 60000) {
    limit.setCustomValidity("Enter 1 to 60000 milliseconds without leading zeros.");
    limit.reportValidity();
    return;
  }
  record(["eventually", exact.value, limit.value]);
};

function controlCounts(items) {
  const counts = new Map();
  for (const {kind, title, target, disabled} of items) {
    if (kind === "text") continue;
    for (const key of new Set([title.normalize(), target.normalize()])) {
      const count = counts.get(key) ?? {all: 0, enabled: 0};
      count.all++;
      if (!disabled) count.enabled++;
      counts.set(key, count);
    }
  }
  return counts;
}

function draw(frame) {
  const {failed} = frame;
  const missed = failed ? steps[failed - 1] : null;
  const correction = !live && missed?.[0] === "expect";
  const editText = correction || (!live && missed?.[0] === "eventually");
  $("#assertion").hidden = !!failed && !editText;
  $("#replace").hidden = !editText;
  if (editText) $("#replace").textContent = `Replace the check at step ${failed}`;
  $("#row-tip").hidden = !!failed;
  $("#wait").textContent = "Wait for text";
  exact.value = editText ? missed[1] : "";
  limit.value = missed?.[0] === "eventually" ? missed[2] : "2000";
  limit.setCustomValidity("");
  $("#problem").hidden = true;
  $("#screen").inert = false;
  controls.inert = !!failed;
  $("#inspect").inert = false;
  drawScreen(frame);
}

phone.onchange = async () => {
  stopFilm();
  if (live && !(phone.checked ? lastFrame.phone : lastFrame.svg)) {
    const {signal} = live.controller;
    running = true;
    disableTools();
    clearTimeout(live.timer);
    try {
      const response = await postLive("look", revision, [], {signal});
      const look = await response.json();
      if (signal.aborted) return;
      if (!response.ok) throw new Error(look.error);
      Object.assign(lastFrame, look);
    } catch (error) {
      if (!signal.aborted) endLive("Session ended", error.message);
      return;
    }
    drawScreen(lastFrame);
    advance();
    return;
  }
  drawScreen(lastFrame);
};

function stopFilm() {
  playing?.stop();
  playing = null;
}

function drawScreen({svg, phone: light, items, scrolls, failed}) {
  stopFilm();
  $("#down").hidden = $("#up").hidden = !scrolls;
  $("#down").disabled = $("#up").disabled = !!failed;
  const correction = !live && failed && steps[failed - 1][0] === "expect";
  $("#screen").classList.toggle("phone", phone.checked);
  const picture = parsePicture(phone.checked ? light : svg);
  const labels = picture.querySelectorAll("text:not([data-aside])");
  if (labels.length !== items.length) throw new Error("Unexpected Swift screen layout.");
  const inspector = document.createDocumentFragment();
  const counts = controlCounts(items);
  let editing = controls.querySelector('input[data-kind="field"]:focus');
  let index = 0;
  items.forEach(({kind, title, name, target, value, disabled, ignored, fraction}, i) => {
    const label = labels[i];
    const field = kind === "field";
    const matches = counts.get(target.normalize());
    const shared = field && matches.all > 1;
    const check = value === null ? ["expect", title] : ["value", target, value];
    const row = element("button", "");
    const description = value === null ? title : `${target} = ${JSON.stringify(value)}`;
    let detail = kind === "button" && target !== title ? target : "";
    if (shared) detail = "shared title";
    if (disabled) detail = "disabled";
    row.append(element("small", kind), element("span", description), element("small", detail));
    row.onclick = () => record(check);
    row.disabled = ignored || shared || (!!failed && !(correction && check[0] === "expect"));
    inspector.append(row);

    if (kind === "text" || kind === "progress") {
      if (failed && !correction) return;
      label.classList.add("label");
      label.setAttribute("aria-label", correction ? `Replace step ${failed} with ${title}` : `Check ${title}`);
      label.onclick = () => record(check);
      const hint = document.createElementNS(picture.namespaceURI, "title");
      hint.textContent = correction ? `Replace step ${failed} with this text` : "Check this text";
      label.append(hint);
      return;
    }

    const slider = kind === "slider";
    const tag = field || slider ? "input" : "button";
    let control = controls.children[index++];
    if (editing && field && !disabled && matches.enabled === 1 && editing.dataset.target === target) {
      while (control !== editing) {
        control.remove();
        control = controls.children[index - 1];
      }
      editing = null;
    }
    if (control === editing || control?.dataset.kind !== kind || control.dataset.target !== target ||
        (live && !field && control.matches(":active") && control.getAttribute("aria-label") !== (name || title || target))) {
      const next = document.createElement(tag);
      next.dataset.kind = kind;
      next.dataset.target = target;
      if (slider) Object.assign(next, {type: "range", min: 0, max: 1, step: 0.01});
      if (control === editing) editing.before(next);
      else if (control) control.replaceWith(next);
      else controls.append(next);
      control = next;
    }
    control.setAttribute("aria-label", name || title || target);
    if (kind === "button" && value !== null) control.setAttribute("aria-description", value);
    else control.removeAttribute("aria-description");
    control.disabled = disabled;
    position(control, label, kind, picture.viewBox.baseVal);
    if (field) {
      const op = shared && matches.enabled === 1 ? "enterEnabled" : "enter";
      const edit = () => {
        const last = pending.at(-1);
        if (live && last?.[0] === op && last[1] === target && last[2] === control.value) return;
        record([op, target, control.value]);
      };
      if (control.value !== value) control.value = value;
      control.placeholder = title;
      control.enterKeyHint = "done";
      control.autocomplete = "off";
      control.oninput = event => {
        if (!event.isComposing) edit();
      };
      control.oncompositionend = edit;
      control.onkeydown = event => {
        if (event.key === "Enter" && !event.isComposing) control.blur();
      };
    } else if (slider) {
      control.value = fraction;
      control.setAttribute("aria-valuetext", value);
      control.onchange = () => record(["slide", target, control.value]);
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

function follow(frame) {
  stopFilm();
  const picture = parsePicture(phone.checked ? frame.phone : frame.svg);
  const previous = $("#picture").firstElementChild;
  if (previous && moving(steps.at(-1))) morph(previous, picture);
  else $("#picture").replaceChildren(picture);
}

function checks() {
  return steps.filter(([op]) => isCheck(op)).length;
}

function displaySteps({failed, waited} = {}) {
  $("#start").hidden = steps.length > 0;
  $("#count").textContent = steps.length;
  $("ol").replaceChildren(...steps.map(([op, ...args], i) => {
    const row = document.createElement("li");
    if (isCheck(op)) row.className = "check";
    const detail = element("span", args.map(arg => JSON.stringify(arg)).join("  "));
    if (op === "eventually") {
      const ms = waited?.[i + 1];
      detail.textContent = JSON.stringify(args[0]);
      detail.append(element("small", ms == null ? `Up to ${args[1]} ms` : `${ms} ms · limit ${args[1]} ms`));
    }
    row.append(element("strong", op), detail);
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
  const busy = running || touched() || (watch && !revision);
  phone.disabled = busy || !(live && revision) && (!lastFrame?.phone || !lastFrame.svg);
  $("#undo").disabled = $("#reset").disabled = busy || !steps.length;
  $('[aria-controls="inspect"]').disabled = !lastFrame;
  $("#replay").disabled = busy;
  $("#export").disabled = running || touched() || !checks();
  if (live) {
    $("#stop").disabled = !revision;
    $("#reset").disabled = running || !!revision;
    $("#undo").disabled = $("#replay").disabled = true;
  }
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
  const goesOn = playing?.film.loop != null && !frame.film && isCheck(steps.at(-1)?.[0]) ? playing.film : null;
  draw(frame);
  const film = frame.film ?? goesOn;
  if (film && !frame.failed) playing = {film, stop: playFilm($("#picture"), film, $("#picture").firstElementChild)};
  displaySteps(frame);
  if (frame.failed) {
    const step = steps[frame.failed - 1];
    let hint = frame.error;
    if (live) {
      hint = `${frame.error} Session ended. Export or start over.`;
    } else if (step?.[0] === "expect" && frame.error.includes(": expect ")) {
      hint = `Expected ${JSON.stringify(step[1])}. Select replacement text or edit in Inspect.`;
    } else if (step?.[0] === "eventually" && frame.error.includes("timed out after")) {
      hint = `Timed out after ${step[2]} ms waiting for ${JSON.stringify(step[1])}. Edit in Inspect.`;
    }
    setStatus(`Step ${frame.failed} failed`, hint, "error");
    return;
  }
  const count = checks();
  const result = count ? `${count} ${count === 1 ? "check" : "checks"} passed.` :
    "Select text or use Inspect to add a check.";
  const label = watch ? "Watching" : live ? "Live" : "Replay";
  const detail = live && count ? `${count} live ${count === 1 ? "check" : "checks"}. Export to verify from scratch.` :
    (replay ? "Replayed. " : "") + result;
  setStatus(elapsed ? `${label} · ${elapsed} ms` : label, detail, "live");
  if (elapsed) timing.title = "Time from request to updated screen, before browser paint";
}

function postLive(action, token, body, options) {
  const layout = phone.checked ? "phone" : "plain";
  return fetch(`/live/${action}`, {
    method: "POST",
    headers: {"Content-Type": "application/json", "X-Revision": token, "X-Layout": following(body[0]) ? `follow-${layout}` : layout},
    body: JSON.stringify(body),
    ...options,
  });
}

function release() {
  clearTimeout(live.timer);
  live.controller.abort();
  const token = live.owner;
  live.owner = null;
  revision = null;
  if (token) return postLive("stop", token, [], {keepalive: true}).catch(() => {});
}

async function endLive(label, detail, stopped = false) {
  running = true;
  pending = steps;
  const closed = release();
  const hint = checks() ? "Export your checks before starting over." : "Choose New recording to start again.";
  unavailable(label, detail, hint);
  if (stopped) setStatus("Stopped", hint);
  disableTools();
  await closed;
  running = false;
  disableTools();
}

function idle() {
  live.timer = setTimeout(() => endLive("Session ended", `No actions for ${live.idle / 60} minutes.`), live.idle * 1000);
}

function stillAvailable(before, after, [op, target]) {
  if (isCheck(op) || op === "scroll" || op === "pointer" || op === "spread" || op === "pan") return true;
  const matches = items => items.filter(item => item.kind !== "text" && !item.disabled && item.target === target);
  const previous = matches(before);
  const current = matches(after);
  return previous.length === 1 && current.length === 1 &&
    previous[0].kind === current[0].kind && previous[0].title === current[0].title;
}

async function advance() {
  running = true;
  disableTools();
  clearTimeout(live.timer);
  const {signal} = live.controller;
  const visible = lastFrame.items;
  try {
    while (steps.length < pending.length) {
      const step = pending[steps.length];
      if (visible !== lastFrame.items && !stillAvailable(visible, lastFrame.items, step)) {
        pending = steps;
        show(lastFrame);
        setStatus("Screen changed", "The control changed. Check the screen and try again.");
        break;
      }
      if (step[0] === "eventually") {
        $("#inspect").inert = $("#screen").inert = true;
        setStatus("Waiting…", `Waiting for ${JSON.stringify(step[1])} (up to ${step[2]} ms).`);
      }
      const start = performance.now();
      sent = steps.length + 1;
      const response = await postLive("step", revision, [step], {signal});
      const frame = await response.json();
      if (signal.aborted) return;
      if (!response.ok && !frame.failed) throw new Error(frame.error);
      revision = frame.revision;
      steps = pending.slice(0, steps.length + 1);
      const whole = steps.length > 1 && !frame.failed && join(steps.at(-2), step, steps.at(-2));
      if (whole) {
        steps = [...steps.slice(0, -2), whole];
        pending = [...steps, ...pending.slice(steps.length + 1)];
        sent = steps.length;
      }
      frame.waited = {...lastFrame.waited, ...frame.waited};
      lastFrame = frame;
      if (frame.failed) {
        live.owner = null;
        pending = steps;
      }
      if (following(step) && !frame.failed) follow(frame);
      else if (steps.length === pending.length) show(frame, Math.round(performance.now() - start));
    }
    running = false;
    disableTools();
    if (revision) idle();
    if (changed) reload();
  } catch (error) {
    if (!signal.aborted) endLive("Session ended", error.message);
  }
}

async function reload() {
  pointer.cancel();
  scroll.cancel();
  pinch.cancel();
  changed = true;
  if (running || !revision) return;
  changed = false;
  running = true;
  disableTools();
  clearTimeout(live.timer);
  const {signal} = live.controller;
  try {
    const begin = performance.now();
    const response = await postLive("reload", revision, [], {signal});
    const frame = await response.json();
    if (signal.aborted) return;
    if (!response.ok) throw new Error(frame.error);
    if (frame.restart) {
      live.owner = null;
      endLive("Restart needed", frame.restart);
      return;
    }
    revision = frame.revision;
    const ms = Math.round(performance.now() - begin);
    if (frame.buildError) {
      $("#screen").inert = $("#inspect").inert = true;
      setStatus("Build failed", `${frame.buildError}. Fix it and save. The app keeps its state.`, "error");
    } else if (frame.unchanged) {
      if (message.className === "error") show(lastFrame);
    } else {
      if (frame.restarted) {
        live.owner = frame.owner;
        steps = pending = [];
      }
      frame.waited = {...lastFrame.waited, ...frame.waited};
      lastFrame = frame;
      show(frame);
      setStatus(`${frame.patched ? "Patched" : "Restarted"} · ${ms} ms`,
        frame.patched ? "Your edit is in the running app. Its state is kept." : frame.restarted, "live");
    }
    running = false;
    disableTools();
    idle();
    if (changed) reload();
  } catch (error) {
    if (!signal.aborted) endLive("Session ended", error.message);
  }
}

function listen(session) {
  const events = new EventSource("/changes");
  let timer;
  events.onmessage = ({data}) => {
    clearTimeout(timer);
    if (!data.startsWith(session + ":")) return events.close();
    timer = setTimeout(reload, 45);
  };
}

async function startLive(initial) {
  live = {idle: initial.idle, controller: new AbortController()};
  $("#undo").hidden = $("#replay").hidden = true;
  $("#stop").hidden = false;
  $("#reset").textContent = "New recording";
  $("#reset").onclick = start;
  $("#stop").onclick = () => endLive("Session ended", "Your recording is still here.", true);
  $("#start h2").textContent = "Record live";
  $("#start p").textContent = `Each edit runs once. The app stops after ${live.idle / 60} idle minutes.`;
  running = true;
  disableTools();
  try {
    const response = await postLive("start", initial.live, [], {signal: live.controller.signal});
    const frame = await response.json();
    if (!response.ok) throw new Error(frame.error);
    live.owner = frame.owner;
    revision = frame.revision;
    steps = pending = [];
    lastFrame = frame;
    show(frame);
    running = false;
    disableTools();
    idle();
    if (changed) reload();
  } catch (error) {
    await endLive("Could not start", error.message);
  }
}

window.addEventListener("pagehide", () => {
  if (live) release();
});
window.addEventListener("pageshow", event => {
  if (live && event.persisted) endLive("Session ended", "Leaving the page stopped the app.", true);
});

async function run(next, replay = false) {
  pending = next;
  if (running) return;
  running = true;
  disableTools();
  const slow = setTimeout(() => {
    if (lastFrame && !pending.some(([op]) => op === "eventually")) {
      setStatus("Running…", "Replaying the recording…");
    }
  }, 200);
  while (!watch || revision) {
    const attempt = pending;
    sent = attempt.length;
    known = attempt;
    const requested = revision;
    const waits = attempt.filter(([op]) => op === "eventually");
    if (waits.length) {
      $("#inspect").inert = true;
      $("#wait").textContent = "Waiting…";
      if (!isEntry(attempt.at(-1)[0])) $("#screen").inert = true;
      const [, text, ms] = waits[0];
      setStatus("Replaying…", waits.length === 1 ?
        `Waiting for ${JSON.stringify(text)} (up to ${ms} ms).` : `Replaying ${waits.length} text waits…`);
    }
    try {
      const start = performance.now();
      const headers = {"Content-Type": "application/json"};
      const tracking = touched() && following(attempt.at(-1));
      if (watch) headers["X-Revision"] = revision;
      if (!watch && tracking) headers["X-Layout"] = phone.checked ? "follow-phone" : "follow-plain";
      if (lastFrame?.contact) headers["X-Contact"] = lastFrame.contact;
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
      if (!response.ok && response.status !== 422) throw new Error(frame.error);
      steps = attempt;
      if (watch) {
        try {
          sessionStorage.setItem(watch, JSON.stringify(steps));
        } catch {
          $("#storage").hidden = false;
        }
      }
      if (frame.buildError) {
        pending = steps;
        unavailable("Build failed", frame.buildError, "Fix the error and save to replay.");
        break;
      }
      if (frame.error && !frame.failed) {
        pending = steps;
        unavailable("Replay failed", frame.error, `${frame.error} Undo a step or try Replay.`);
        break;
      }
      lastFrame = frame;
      if (frame.failed) pending = steps;
      if (!frame.failed && tracking) {
        follow(frame);
        if (pending === attempt) break;
        continue;
      }
      if (pending !== attempt) continue;
      show(frame, Math.round(performance.now() - start), replay && steps === next);
    } catch (error) {
      if (requested !== revision || pending !== attempt) continue;
      pending = steps;
      if (lastFrame) {
        draw(lastFrame);
        displaySteps(lastFrame);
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
  if (lastFrame?.failed || steps.some(([op]) => op === "eventually")) displaySteps();
  lastFrame = null;
  $("#screen").inert = $("#inspect").inert = true;
  setStatus("Building…", "Checking the saved source…");
  disableTools();
}

async function start() {
  $("#reset").disabled = true;
  try {
    const response = await fetch("/initial");
    const initial = await response.json();
    if (!response.ok) throw new Error(initial.error);
    scenario = initial.scenario ?? initial.name;
    $("#name").textContent = initial.name;
    document.title = `${initial.name} · Swift preview`;
    if (initial.live) {
      if (initial.hot && !live) listen(initial.hot);
      return startLive(initial);
    }
    if (live) throw new Error("Preview restarted. Reload to open the new session.");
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
        revision = null;
        unavailable("Preview restarted", "Reload to open the new session.", "Export your steps before reloading.");
        disableTools();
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

$("#down").onclick = () => record(["scroll", "600"]);
$("#up").onclick = () => record(["scroll", "-600"]);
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
