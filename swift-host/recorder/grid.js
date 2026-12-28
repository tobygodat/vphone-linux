const $ = selector => document.querySelector(selector);
const dialog = $("#open");
const controls = $("#controls");
const sessions = new Map();
const visible = new Set();
const names = {building: "Building…", starting: "Starting…", running: "Running", stopped: "Stopped", failed: "Failed"};
let current;
let openRevision = 0;
let loading = false;
let comparison;
let listing = 0;
let stopFilm = () => {};
const pointer = trackPointer($("#screen"), () => current?.state === "running" && !busy(), send);
const scroll = trackScroll($("#screen"), () => current?.state === "running" && !busy(), send, pointer);
const pinch = trackPinch($("#screen"), () => current?.state === "running" && !busy(), send);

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
  const difference = comparison?.different[number];
  row.className = difference ? `${state} different` : state;
  is.textContent = names[state];
  why.textContent = error ?? difference ?? "";
  why.hidden = !why.textContent;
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
  controls.inert = state !== "running" || busy();
  const difference = comparison?.different[number];
  $("#difference").textContent = difference ? `Differs at step ${comparison.step}. ${difference}` : "";
  $("#difference").hidden = !difference;
  for (const node of document.querySelectorAll("#steps button, #restart, #share")) node.disabled = busy() || !current.revision;
}

const busy = () => comparison?.state === "running";

/** Lists the steps of the open session. Going back to one keeps those after it, so that you can go forward again. */
async function listSteps(session) {
  const turn = ++listing;
  const steps = await (await fetch(`/steps/${session.number}`)).json();
  if (turn !== listing || session !== current) return;
  const kept = session.recording ?? [];
  if (!steps.every((step, i) => JSON.stringify(step) === JSON.stringify(kept[i]))) session.recording = steps;
  else session.recording = kept;
  const rows = [["start"], ...session.recording].map(([op, ...args], i) => {
    const row = document.createElement("li");
    const button = document.createElement("button");
    button.append(element("span", String(i)), element("span", op), element("span", args.map(arg => JSON.stringify(arg)).join(" ")));
    if (i > steps.length) row.className = "later";
    if (i === steps.length) button.setAttribute("aria-current", "step");
    button.onclick = () => open(session, session.recording.slice(0, i));
    row.append(button);
    return row;
  });
  $("#steps").replaceChildren(...rows);
  const now = rows[steps.length];
  $("#steps").scrollTop = now.offsetTop - $("#steps").offsetTop - $("#steps").clientHeight / 2;
  $("#share").hidden = !steps.length;
  describeCurrent();
}

async function open(session, steps) {
  session.queue.length = 0;
  say(session, steps.length ? "Running the steps…" : "Starting again…");
  const response = await post("/open", {session: session.number, steps});
  const result = await response.json();
  if (response.ok) show(result);
  say(session, response.ok ? "" : result.error);
}

function post(path, body) {
  return fetch(path, {method: "POST", headers: {"Content-Type": "application/json"}, body: JSON.stringify(body)});
}

async function compare(steps) {
  const response = await post("/compare", {steps});
  if (!response.ok) {
    $("#run").hidden = false;
    $("#result").textContent = (await response.json()).error;
  }
}

function showComparison(next) {
  comparison = next;
  const {state, step, steps, error} = next;
  const found = Object.keys(next.different);
  const result = $("#result");
  $("#run").hidden = false;
  $("#cancel").hidden = !busy();
  $("#compare").disabled = busy();
  result.className = state;
  result.replaceChildren({
    running: `Step ${step} of ${steps}: all the same so far.`,
    same: `All screens were the same after each of the ${steps} steps.`,
    cancelled: `Stopped at step ${step} of ${steps}.`,
    failed: `Every app failed at step ${step} of ${steps}. ${error}`,
    different: `Step ${step} of ${steps}: different in `,
  }[state]);
  found.slice(0, 12).forEach((number, i) => {
    const link = element("a", number);
    link.href = `#${number}`;
    result.append(i ? ", " : "", link);
  });
  if (found.length > 12) result.append(` and ${found.length - 12} more`);
  for (const session of sessions.values()) describe(session);
}

function count() {
  const totals = {};
  for (const {state} of sessions.values()) totals[state] = (totals[state] ?? 0) + 1;
  $("#states").className = "";
  $("#states").textContent = Object.keys(names).filter(state => totals[state])
    .map(state => `${totals[state]} ${names[state].toLowerCase()}`).join(" · ");
}

function apply({session: number, change, revision, state, error, step}) {
  const session = sessions.get(number);
  if (!session) return location.reload();
  // An answer can be older than an event that overtook it.
  if (change < session.change) return;
  Object.assign(session, {change, revision, state, error, step});
  if (state !== "running") session.queue.length = 0;
  describe(session);
}

/** Draws what the server sent. Sessions with the same screen share one drawing. */
function show({sessions: states, drawings, film}, tracking = false) {
  const pictures = new Map();
  for (const state of states) {
    apply(state);
    const session = sessions.get(state.session);
    if (!state.drawing || state.revision !== session.revision) continue;
    const drawing = drawings[state.drawing];
    if (!pictures.has(state.drawing)) pictures.set(state.drawing, parsePicture(drawing.svg));
    const drawingNode = pictures.get(state.drawing);
    const follow = tracking && session === current && state.state === "running";
    if (!follow) {
      const picture = drawingNode.cloneNode(true);
      picture.style.cssText = "display:block;width:100%;height:auto";
      session.picture.shadowRoot.replaceChildren(picture);
      session.drawn = state.revision;
    }
    if (session === current) {
      showCurrent(follow ? drawingNode : drawingNode.cloneNode(true), drawing.items, film, follow);
      openRevision = state.revision;
    }
  }
  count();
}

/** Asks for the screens that changed and are in view: one request at a time, with whatever is due by then. */
async function load() {
  if (loading) return;
  loading = true;
  try {
    while (!document.hidden) {
      const due = [...(current ? [current] : visible)].filter(s =>
        s.revision && !s.busy && (s === current ? openRevision : s.drawn) !== s.revision);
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
  const joined = last && join(last, step);
  if (joined) {
    queue[queue.length - 1] = joined;
    return run(current);
  }
  if (last && last[0] !== "tap" && last[0] === step[0] && last[1] === step[1] &&
      (!touches(step) || moving(last) && moving(step))) queue.pop();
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
      const film = !following(step) && session === current && !matchMedia("(prefers-reduced-motion: reduce)").matches;
      const response = await post("/step", {session: session.number, revision: session.revision, step, film});
      const result = await response.json();
      if (!response.ok) {
        session.queue.length = 0;
        say(session, result.error);
        break;
      }
      show(result, following(step));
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
  const slider = item.kind === "slider";
  const node = document.createElement(field || slider ? "input" : "button");
  node.dataset.key = `${item.kind} ${item.target}`;
  if (field) {
    const edit = () => send([node.dataset.action, item.target, node.value]);
    node.autocomplete = "off";
    node.onclick = () => {
      const {typing, action} = current.items.find(({kind, target}) => kind === "field" && target === item.target) ?? {};
      if (!typing && action === "enter") send(["tap", item.target]);
    };
    node.enterKeyHint = "done";
    node.oninput = event => {
      if (!event.isComposing) edit();
    };
    node.oncompositionend = edit;
    node.onkeydown = event => {
      if (event.key === "Enter" && !event.isComposing) node.blur();
    };
  } else if (slider) {
    Object.assign(node, {type: "range", min: 0, max: 1, step: 0.01});
    node.onchange = () => send(["slide", item.target, node.value]);
  } else {
    node.onclick = () => send(["tap", item.target]);
  }
  return node;
}

/** Plays the movement to this picture. The earlier one stays until it is here, but the tile and the controls don't wait. */
async function play({number, revision}, picture) {
  let stopped = false;
  stopFilm = () => {
    stopped = true;
    $("#picture").replaceChildren(picture);
  };
  const response = await fetch(`/film/${number}/${revision}`).catch(() => {});
  const film = response?.ok && await response.json().catch(() => {});
  if (stopped) return;
  if (film) stopFilm = playFilm($("#picture"), film, picture);
  else stopFilm();
}

function showCurrent(picture, items, film, tracking) {
  stopFilm();
  if (tracking) {
    const previous = $("#picture").firstElementChild;
    if (previous) morph(previous, picture);
    else $("#picture").replaceChildren(picture);
    return;
  }
  const labels = picture.querySelectorAll("text:not([data-aside])");
  const old = new Map([...controls.children].map(node => [node.dataset.key, node]));
  current.items = items;
  listSteps(current);
  if (film) play(current, picture);
  else $("#picture").replaceChildren(picture);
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
      if (item.kind === "slider") {
        node.value = item.fraction;
        node.setAttribute("aria-valuetext", item.value);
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
  pointer.cancel();
  scroll.cancel();
  pinch.cancel();
  current = next;
  controls.replaceChildren();
  stopFilm();
  $("#picture").replaceChildren();
  $("#message").textContent = "";
  if (!current) {
    dialog.close();
  } else {
    describeCurrent();
    openRevision = 0;
    $("#steps").replaceChildren();
    listSteps(current);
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
    const message = JSON.parse(data);
    message.sessions.forEach(apply);
    if (message.comparison) showComparison(message.comparison);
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
  $("#stop").onclick = () => post("/stop", {session: current.number});
  $("#restart").onclick = () => open(current, []);
  $("#share").onclick = () => {
    const steps = current.recording.slice(0, current.step);
    back();
    compare(steps);
  };
  const recordings = await (await fetch("/recordings")).json();
  const known = Object.keys(recordings);
  $("#recording").append(...known.map(name => new Option(name)));
  $("#run").hidden = $("#choice").hidden = $("#compare").hidden = !known.length;
  $("#run").onsubmit = event => {
    event.preventDefault();
    compare(recordings[$("#recording").value]);
  };
  $("#cancel").onclick = () => post("/cancel", {});
  route();
  measure();
}
start();
