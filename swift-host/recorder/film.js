/** Makes one picture look like the next and keeps the nodes that stay, so that images are not loaded again. */
function morph(node, next) {
  if (node.nodeType !== Node.ELEMENT_NODE || node.nodeName !== next.nodeName) {
    if (!node.isEqualNode(next)) node.replaceWith(next);
    return;
  }
  for (const {name} of [...node.attributes]) if (!next.hasAttribute(name)) node.removeAttribute(name);
  for (const {name, value} of next.attributes) if (node.getAttribute(name) !== value) node.setAttribute(name, value);
  const [old, fresh] = [[...node.childNodes], [...next.childNodes]];
  fresh.forEach((child, i) => old[i] ? morph(old[i], child) : node.append(child));
  old.slice(fresh.length).forEach(child => child.remove());
}

/**
 * Plays a movement in `holder`, 60 shots a second, and puts the picture `end` there afterwards. What repeats goes on until
 * the returned function stops it. `prepare` gets each picture before it is shown. See `film` in motion.py for the format.
 */
function playFilm(holder, {shots, loop}, end, prepare = () => {}) {
  if (shots.length < 2 || matchMedia("(prefers-reduced-motion: reduce)").matches) return () => {};
  const parse = lines => {
    const picture = new DOMParser().parseFromString(lines.join("\n"), "image/svg+xml").documentElement;
    prepare(picture);
    picture.style.pointerEvents = "none";
    return picture;
  };
  let lines = shots[0];
  let again = lines;
  let index = 0;
  let begin;
  let request;
  const picture = parse(lines);
  holder.replaceChildren(picture);
  const stop = () => {
    if (request === null) return;
    cancelAnimationFrame(request);
    request = null;
    holder.replaceChildren(end);
  };
  const step = now => {
    begin ??= now;
    let goal = Math.floor((now - begin) * 60 / 1000);
    if (goal >= shots.length && loop === null) return stop();
    if (loop !== null && goal - index > 60) {
      // The tab was in the background.
      begin = now - index * 1000 / 60;
      goal = index;
    }
    if (index < goal) {
      while (index < goal) {
        if (index + 1 === shots.length) {
          begin += (index - loop) * 1000 / 60;
          goal -= index - loop;
          [index, lines] = [loop, again];
          continue;
        }
        const next = shots[++index];
        lines = Array.isArray(next) ? next : lines.map((line, i) => next[i] ?? line);
        if (index === loop) again = lines;
      }
      morph(picture, parse(lines));
    }
    request = requestAnimationFrame(step);
  };
  request = requestAnimationFrame(step);
  return stop;
}
