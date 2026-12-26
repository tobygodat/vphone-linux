const $ = selector => document.querySelector(selector);
const tabs = document.querySelectorAll("nav button");
const controls = $("#controls");
const timing = $("#timing");
const message = $("#message");
let steps = [];
let pending = steps;
let running = false;
let lastFrame;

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
  if (id === "steps") $("#steps").scrollTop = $("#steps").scrollHeight;
}

for (const tab of tabs) {
  tab.onclick = () => selectPane(tab.getAttribute("aria-controls"));
}

function record(step) {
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

function draw({svg, items}) {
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
    inspector.append(row);

    if (kind === "text") {
      label.classList.add("label");
      label.setAttribute("aria-label", `Check ${title}`);
      label.onclick = () => record(check);
      const hint = document.createElementNS(picture.namespaceURI, "title");
      hint.textContent = "Check this text";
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

function displaySteps() {
  $("#start").hidden = steps.length > 0;
  $("#count").textContent = steps.length;
  $("ol").replaceChildren(...steps.map(([op, ...args]) => {
    const row = document.createElement("li");
    if (op === "expect" || op === "value") row.className = "check";
    row.append(element("strong", op), element("span", args.map(arg => JSON.stringify(arg)).join("  ")));
    return row;
  }));
  const lines = steps.map(step => "    " + JSON.stringify(step)).join(",\n");
  $("#json").textContent = `{\n  ${JSON.stringify(lastFrame.name)}: [\n${lines}\n  ]\n}\n`;
  selectPane("steps");
}

function disableTools() {
  $("#undo").disabled = $("#reset").disabled = running || !steps.length;
  $("#replay").disabled = running;
  $("#export").disabled = running || !checks();
}

async function run(next, replay = false) {
  pending = next;
  if (running) return;
  running = true;
  disableTools();
  const slow = setTimeout(() => { timing.textContent = "Running…"; }, 200);
  while (true) {
    const attempt = pending;
    try {
      const start = performance.now();
      const first = !lastFrame && !replay;
      const response = first ? await fetch("/initial") : await fetch("/frame", {
        method: "POST",
        headers: {"Content-Type": "application/json"},
        body: JSON.stringify(attempt),
      });
      const frame = await response.json();
      if (!response.ok) throw new Error(frame.error);
      if (pending === attempt) draw(frame);
      lastFrame = frame;
      steps = attempt;
      if (pending !== attempt) continue;
      $("#name").textContent = frame.name;
      document.title = `${frame.name} · Swift preview`;
      displaySteps();
      timing.className = "live";
      timing.textContent = first ? "Live" : `Live · ${Math.round(performance.now() - start)} ms`;
      timing.title = first ? "" : "Time from request to updated screen, before browser paint";
      message.className = "";
      const count = checks();
      message.textContent = count ? `${count} ${count === 1 ? "check" : "checks"} passed.` :
        "Select text or inspect a value to enable export.";
      if (replay && steps === next) message.textContent = "Replayed. " + message.textContent;
    } catch (error) {
      if (pending !== attempt) continue;
      pending = steps;
      if (lastFrame) {
        draw(lastFrame);
        displaySteps();
      }
      timing.className = "";
      timing.textContent = "Failed";
      timing.title = "";
      message.className = "error";
      message.textContent = error.message + " Try Replay or reset the test.";
    }
    break;
  }
  clearTimeout(slow);
  running = false;
  disableTools();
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
run([]);
