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
