function element(tag, text) {
  const node = document.createElement(tag);
  node.textContent = text;
  return node;
}

function parsePicture(svg) {
  const picture = new DOMParser().parseFromString(svg, "image/svg+xml").documentElement;
  for (const style of picture.querySelectorAll("style")) {
    const [, name, url] = style.textContent.match(/font-family:"(\w+)";src:url\("([^"]+)"\)/);
    if (![...document.fonts].some(font => font.family === name)) document.fonts.add(new FontFace(name, `url("${url}")`));
    style.remove();
  }
  return picture;
}

function position(control, label, kind, box) {
  const hit = label.closest("[data-hit]")?.dataset.hit;
  let x, y, width, height;
  if (hit) {
    [x, y, width, height] = hit.split(" ").map(Number);
  } else {
    const toggle = kind === "toggle";
    const rect = toggle ? label.previousElementSibling.previousElementSibling : label.previousElementSibling;
    x = toggle ? label.x.baseVal[0].value : rect.x.baseVal.value;
    y = rect.y.baseVal.value - (toggle ? 8 : 0);
    width = rect.x.baseVal.value + rect.width.baseVal.value - x;
    height = rect.height.baseVal.value + (toggle ? 16 : 0);
  }
  control.style.left = `${100 * x / box.width}%`;
  control.style.top = `${100 * y / box.height}%`;
  control.style.width = `${100 * width / box.width}%`;
  control.style.height = `${100 * height / box.height}%`;
}

const moving = step => step?.[0] === "pointer" && step[2].startsWith("move ");
const panning = step => step?.[0] === "pan" && !step[2].startsWith("end");
const following = step => panning(step) || step?.[0] === "pointer" && (moving(step) || step[2].startsWith("begin "));

/**
 * Adds a movement to the step before it, so that one touch or turn of the wheel is one step. `sent` is what the app has
 * already got of that step. The movements after it go together, so that the app keeps up. Returns undefined for other steps.
 */
function join(last, step, sent) {
  const kind = step[2]?.slice(0, 3);
  if (!panning(last) || !panning(step) || last[1] !== step[1] || last[2].slice(0, 3) !== kind) return;
  const points = last[2].split(" ").slice(1).map(Number);
  let next = step[2].split(" ").slice(1).map(Number);
  const done = sent ? sent[2].split(" ").length - 1 : 0;
  if (points.length > done && next.length === 2) {
    const [x, y] = points.slice(-2);
    if (kind === "to ") points.length -= 2;
    else if (x * next[0] >= 0 && y * next[1] >= 0) {
      points.length -= 2;
      next = [x + next[0], y + next[1]].map(rounded);
    }
  }
  return [...last.slice(0, 2), kind + [...points, ...next].join(" ")];
}

const rounded = value => Math.round(value * 100) / 100 || 0;

function trackPointer(screen, ready, send) {
  let active;
  const point = (event, inverse) => new DOMPoint(event.clientX, event.clientY).matrixTransform(inverse);
  function sample(phase, event) {
    const touch = active;
    if (!touch || (event && touch.id !== event.pointerId)) return;
    if (event) {
      const place = point(event, touch.inverse);
      touch.x = Math.round((place.x - touch.left) * 100) / 100;
      touch.y = Math.round((place.y - touch.top) * 100) / 100;
    }
    const ms = phase === "begin" ? 0 : Math.max(touch.ms, Math.round((event?.timeStamp ?? performance.now()) - touch.start));
    touch.ms = ms;
    if (phase === "end" || phase === "cancel") {
      active = null;
      touch.timers.forEach(clearTimeout);
      if (screen.hasPointerCapture(touch.id)) screen.releasePointerCapture(touch.id);
    }
    send(["pointer", touch.number, `${phase} ${touch.x} ${touch.y} ${ms}`]);
  }
  screen.addEventListener("pointerdown", event => {
    if (active || !event.isPrimary || event.button !== 0 || event.target.closest("input") || !ready()) return;
    for (const zone of [...screen.querySelectorAll("#picture [data-pointer]")].reverse()) {
      const inverse = zone.getScreenCTM().inverse();
      const {x, y} = point(event, inverse);
      const box = zone.getBBox();
      if (!(x >= box.x && x <= box.x + box.width && y >= box.y && y <= box.y + box.height)) continue;
      const space = zone.ownerSVGElement.querySelector(`[data-pointer="${zone.dataset.space}"]`);
      const origin = space.getBBox();
      event.preventDefault();
      screen.setPointerCapture(event.pointerId);
      const touch = active = {id: event.pointerId, number: zone.dataset.pointer, inverse: space.getScreenCTM().inverse(), left: origin.x, top: origin.y,
        start: event.timeStamp, ms: 0, timers: []};
      for (const delay of new Set(zone.dataset.waits.split(" ").filter(Boolean).map(Number))) {
        touch.timers.push(setTimeout(() => {
          if (active === touch && touch.ms < delay) sample("move");
        }, delay + 1));
      }
      sample("begin", event);
      break;
    }
  }, true);
  screen.addEventListener("onpointerrawupdate" in window ? "pointerrawupdate" : "pointermove", event => sample("move", event));
  screen.addEventListener("pointerup", event => sample("end", event));
  screen.addEventListener("pointercancel", event => sample("cancel", event));
  screen.addEventListener("lostpointercapture", event => {
    if (event.pointerId === active?.id) sample("cancel");
  });
  const cancel = () => sample("cancel");
  window.addEventListener("blur", cancel);
  return {cancel, get active() { return !!active; }};
}

/** Scrolls what is under the pointer with a wheel, a trackpad, or a finger that no control or gesture needs. */
function trackScroll(screen, ready, send, pointer) {
  const slack = 10;
  let finger;
  let wheel;
  // The innermost scroll view comes first.
  const under = event => document.elementsFromPoint(event.clientX, event.clientY).filter(node => node.dataset.scroll && screen.contains(node));
  const scale = zone => zone.getScreenCTM().a;
  function room(zones, x, y) {
    const side = Math.abs(x) >= Math.abs(y) ? (x < 0 ? 0 : 2) : y < 0 ? 1 : 3;
    return zones.some(zone => Number(zone.dataset.room.split(" ")[side]) > 0.5);
  }
  function rest() {
    if (!wheel) return;
    clearTimeout(wheel.timer);
    const {number} = wheel;
    wheel = null;
    send(["pan", number, "end"]);
  }
  screen.addEventListener("wheel", event => {
    if (event.ctrlKey || finger?.moves || pointer.active) return;
    const zones = under(event);
    if (!zones.length) return;
    const unit = (event.deltaMode === 0 ? 1 : event.deltaMode === 1 ? 16 : innerHeight) / scale(zones[0]);
    const [x, y] = [event.deltaX * unit, event.deltaY * unit];
    const moves = room(zones, x, y);
    if (!wheel) {
      if (!moves || !ready()) return;
      wheel = {number: zones[0].dataset.scroll};
    }
    event.preventDefault();
    clearTimeout(wheel.timer);
    wheel.timer = setTimeout(rest, 150);
    if (moves) send(["pan", wheel.number, `by ${rounded(x)} ${rounded(y)}`]);
  }, {passive: false});

  function release(event) {
    if (!finger || event && event.pointerId !== finger.id) return;
    // A button that held the touch until now loses it to the screen.
    if (event?.type === "lostpointercapture" && event.target !== screen) return;
    const {id, number, moves, trail, last} = finger;
    finger = null;
    if (!moves) return;
    screen.style.userSelect = "";
    if (screen.hasPointerCapture(id)) screen.releasePointerCapture(id);
    let speed = "";
    if (event?.type === "pointerup") {
      const from = trail.find(({time}) => event.timeStamp - time <= 100);
      const time = Math.max(event.timeStamp - from?.time, 16) / 1000;
      if (from && from !== last) speed = ` ${Math.round((last.x - from.x) / time)} ${Math.round((last.y - from.y) / time)}`;
      const stop = click => {
        click.stopPropagation();
        click.preventDefault();
      };
      window.addEventListener("click", stop, {capture: true, once: true});
      setTimeout(() => window.removeEventListener("click", stop, true));
    }
    send(["pan", number, `end${speed}`]);
  }
  screen.addEventListener("pointerdown", event => {
    if (finger || pointer.active || !event.isPrimary || event.button !== 0 || event.target.closest("input") || !ready()) return;
    const zones = under(event);
    if (!zones.length) return;
    rest();
    finger = {id: event.pointerId, number: zones[0].dataset.scroll, zones, scale: scale(zones[0]), x: event.clientX, y: event.clientY, trail: []};
  }, true);
  screen.addEventListener("pointermove", event => {
    if (event.pointerId !== finger?.id) return;
    // Content goes with the finger, so the scroll view goes the other way.
    const [x, y] = [(finger.x - event.clientX) / finger.scale, (finger.y - event.clientY) / finger.scale];
    if (!finger.moves) {
      const distance = Math.max(Math.abs(x), Math.abs(y));
      if (distance < slack) return;
      if (!room(finger.zones, x, y)) {
        finger = null;
        return;
      }
      finger.moves = true;
      finger.from = {x: x * slack / distance, y: y * slack / distance};
      screen.setPointerCapture(event.pointerId);
      screen.style.userSelect = "none";
      getSelection().removeAllRanges();
    }
    finger.last = {time: event.timeStamp, x: rounded(x - finger.from.x), y: rounded(y - finger.from.y)};
    finger.trail = [...finger.trail.filter(({time}) => event.timeStamp - time <= 100), finger.last];
    send(["pan", finger.number, `to ${finger.last.x} ${finger.last.y}`]);
  });
  for (const type of ["pointerup", "pointercancel", "lostpointercapture"]) screen.addEventListener(type, release);
  // Otherwise the browser scrolls the page and takes the touch away.
  screen.addEventListener("touchmove", event => {
    if (finger && event.cancelable) event.preventDefault();
  }, {passive: false});
  const cancel = () => {
    release();
    rest();
  };
  window.addEventListener("blur", cancel);
  return {cancel, get active() { return !!(finger?.moves || wheel); }};
}
