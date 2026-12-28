const $ = selector => document.querySelector(selector);
const dialog = $("#open");
const controls = $("#controls");
const sessions = new Map();
const visible = new Set();
const names = {starting: "Starting…", running: "Running", stopped: "Stopped", failed: "Failed"};
let current;
let loading = false;

const size = kib => kib < 1024 ? `${kib} KiB` : `${(kib / 1024).toFixed(1)} MiB`;

function addTile({session: number, app}) {
  const row = document.createElement("li");
  const button = element("button", "");
  const shot = element("span", "");
  const picture = element("span", "");
  const why = element("span", "");
  const caption = element("span", "");
  const memory = element("span", "");
  const label = element("span", app);
  const is = element("span", "");
  button.className = "tile";
  shot.className = "shot";
  picture.className = "picture";
  why.className = "why";
  caption.className = "caption";
  memory.className = "size";
  label.className = "app";
  is.className = "is";
  // Drawings name their gradients and masks g0, g1 and so on. A shadow root keeps those apart between tiles.
  picture.attachShadow({mode: "open"});
  shot.append(picture, why);
  caption.append(element("b", String(number)), label, memory, is);
  button.append(shot, caption);
  button.onclick = () => location.hash = number;
  row.append(button);
  row.dataset.session = number;
  $("#tiles").append(row);
  watcher.observe(row);
  sessions.set(number, {number, app, row, button, picture, why, memory, is, queue: [], drawn: 0});
}

const watcher = new IntersectionObserver(entries => {
  for (const {target, isIntersecting} of entries) {
    const session = sessions.get(Number(target.dataset.session));
    if (isIntersecting) visible.add(session);
    else visible.delete(session);
  }
  load();
}, {rootMargin: "200px"});

function describe(session) {
  const {number, app, state, error, row, button, why, is} = session;
  row.className = state;
  is.textContent = names[state];
  why.textContent = error ?? "";
  why.hidden = !error;
  button.setAttribute("aria-label", `Open ${number}, ${app}. ${names[state]}`);
  if (session === current) describeCurrent();
}

function describeCurrent() {
  const {number, app, state, error, kib} = current;
  $("#name").textContent = `${number} · ${app}`;
  $("#state").textContent = names[state] + (kib ? ` · ${size(kib)} of memory` : "");
  $("#error").textContent = error ?? "";
  $("#error").hidden = !error;
  $("#screen").classList.toggle("ended", state === "stopped" || state === "failed");
  $("#stop").disabled = state !== "running" && state !== "starting";
  controls.inert = state !== "running";
}

function count() {
  const totals = {};
  for (const {state} of sessions.values()) totals[state] = (totals[state] ?? 0) + 1;
  $("#states").className = "";
  $("#states").textContent = Object.keys(names).filter(state => totals[state])
    .map(state => `${totals[state]} ${names[state].toLowerCase()}`).join(" · ");
}

function apply({session: number, change, revision, state, error}) {
  const session = sessions.get(number);
  if (!session) return location.reload();
  // An answer can be older than an event that overtook it.
  if (change < session.change) return;
  Object.assign(session, {change, revision, state, error});
  if (state !== "running") session.queue.length = 0;
  describe(session);
}

/** Draws what the server sent. Sessions with the same screen share one drawing. */
function show({sessions: states, drawings}) {
  const pictures = new Map();
  for (const state of states) {
    apply(state);
    const session = sessions.get(state.session);
    if (!state.drawing) continue;
    const drawing = drawings[state.drawing];
    if (!pictures.has(state.drawing)) pictures.set(state.drawing, parsePicture(drawing.svg));
    const picture = pictures.get(state.drawing).cloneNode(true);
    picture.style.cssText = "display:block;width:100%;height:auto";
    session.picture.shadowRoot.replaceChildren(picture);
    session.drawn = state.revision;
    if (session === current) showCurrent(pictures.get(state.drawing).cloneNode(true), drawing.items);
  }
  count();
}

/** Asks for the screens that changed and are in view: one request at a time, with whatever is due by then. */
async function load() {
  if (loading) return;
  loading = true;
  try {
    while (!document.hidden) {
      const due = [...(current ? [current] : visible)].filter(s => s.revision && s.drawn !== s.revision && !s.busy);
      if (!due.length) break;
      const response = await fetch(`/screens/${due.map(s => s.number).join(",")}`);
      if (!response.ok) break;
      show(await response.json());
    }
  } catch {
    // The event stream reports a lost server, and its next message loads again.
  } finally {
    loading = false;
  }
}

function send(step) {
  const {queue} = current;
  const last = queue.at(-1);
  if (last && last[0] !== "tap" && last[0] === step[0] && last[1] === step[1]) queue.pop();
  queue.push(step);
  run(current);
}

const matching = (items, [action, target]) => items.find(item => item.action === action && item.target === target);

async function run(session) {
  if (session.busy) return;
  session.busy = true;
  const before = session.items;
  try {
    while (session.queue.length) {
      const step = session.queue.shift();
      if (session.items !== before && matching(session.items, step)?.title !== matching(before, step)?.title) {
        session.queue.length = 0;
        say(session, "The control changed. Check the screen and try again.");
        break;
      }
      say(session, "");
      const response = await fetch("/step", {
        method: "POST",
        headers: {"Content-Type": "application/json"},
        body: JSON.stringify({session: session.number, revision: session.revision, step}),
      });
      const result = await response.json();
      if (!response.ok) {
        session.queue.length = 0;
        say(session, result.error);
        break;
      }
      show(result);
    }
  } catch {
    session.queue.length = 0;
    say(session, "No answer from the server. The action may have run.");
  }
  session.busy = false;
  load();
}

function say(session, text) {
  if (session === current) $("#message").textContent = text;
}

function control(item) {
  const field = item.kind === "field";
  const node = document.createElement(field ? "input" : "button");
  node.dataset.key = `${item.kind} ${item.target}`;
  if (field) {
    const edit = () => send([node.dataset.action, item.target, node.value]);
    node.autocomplete = "off";
    node.enterKeyHint = "done";
    node.oninput = event => {
      if (!event.isComposing) edit();
    };
    node.oncompositionend = edit;
    node.onkeydown = event => {
      if (event.key === "Enter" && !event.isComposing) node.blur();
    };
  } else {
    node.onclick = () => send(["tap", item.target]);
  }
  return node;
}

function showCurrent(picture, items) {
  const labels = picture.querySelectorAll("text:not([data-aside])");
  const old = new Map([...controls.children].map(node => [node.dataset.key, node]));
  current.items = items;
  $("#picture").replaceChildren(picture);
  const nodes = [];
  if (labels.length === items.length) {
    items.forEach((item, i) => {
      if (!item.action) return;
      const node = old.get(`${item.kind} ${item.target}`) ?? control(item);
      node.dataset.action = item.action;
      node.setAttribute("aria-label", item.title || item.target);
      if (item.kind === "toggle") {
        node.setAttribute("role", "switch");
        node.setAttribute("aria-checked", String(item.value === "on"));
      }
      if (item.kind === "field") {
        node.placeholder = item.title;
        const typing = current.queue.some(step => step[1] === item.target);
        if (!typing && node.value !== item.value) node.value = item.value;
      }
      position(node, labels[i], item.kind, picture.viewBox.baseVal);
      nodes.push(node);
    });
  } else {
    say(current, "This screen can't be driven here: its labels and controls don't line up.");
  }
  for (const node of [...controls.children]) if (!nodes.includes(node)) node.remove();
  // Only nodes out of place move, so that a field keeps its focus and a press its button.
  nodes.forEach((node, i) => {
    if (controls.children[i] !== node) controls.insertBefore(node, controls.children[i] ?? null);
  });
}

function route() {
  const next = sessions.get(Number(location.hash.slice(1)));
  if (next === current) return;
  current = next;
  controls.replaceChildren();
  $("#picture").replaceChildren();
  $("#message").textContent = "";
  if (!current) {
    dialog.close();
  } else {
    describeCurrent();
    current.drawn = 0;
    if (!dialog.open) dialog.showModal();
  }
  load();
}

async function measure() {
  if (!document.hidden) {
    try {
      const {sessions: sizes, launchers, server} = await (await fetch("/memory")).json();
      let total = 0;
      for (const [number, kib] of Object.entries(sizes)) {
        const session = sessions.get(Number(number));
        session.kib = kib;
        session.memory.textContent = kib ? size(kib) : "";
        total += kib ?? 0;
      }
      const rows = [["Apps", total], ["Launcher", launchers], ["Page server", server]];
      $("#memory").replaceChildren(...rows.map(([name, kib]) => {
        const row = document.createElement("div");
        row.append(element("dt", name), element("dd", size(kib)));
        return row;
      }));
      if (current) describeCurrent();
    } catch {
      // The event stream reports a lost server.
    }
  }
  setTimeout(measure, 2000);
}

async function start() {
  for (const row of await (await fetch("/sessions")).json()) {
    addTile(row);
    apply(row);
  }
  count();
  const events = new EventSource("/events");
  events.onmessage = ({data}) => {
    JSON.parse(data).forEach(apply);
    count();
    load();
  };
  let lost = false;
  events.onopen = () => lost && location.reload();
  events.onerror = () => {
    lost = true;
    $("#states").className = "error";
    $("#states").textContent = "Disconnected. The server stopped or can't be reached.";
  };
  addEventListener("hashchange", route);
  document.addEventListener("visibilitychange", load);
  // The address decides what is open, also after Back and in a new tab.
  const back = () => location.hash = "";
  dialog.oncancel = event => {
    event.preventDefault();
    back();
  };
  dialog.onclose = () => current && !dialog.open && back();
  $("#close").onclick = back;
  $("#stop").onclick = async () => {
    const {number} = current;
    const headers = {"Content-Type": "application/json"};
    await fetch("/stop", {method: "POST", headers, body: JSON.stringify({session: number})});
  };
  route();
  measure();
}
start();
