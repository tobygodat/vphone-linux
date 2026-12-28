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
const following = step => step?.[0] === "pointer" && (moving(step) || step[2].startsWith("begin "));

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
