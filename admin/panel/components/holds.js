export default function(component) {
  const { parentElement, data, setTriggerValue } = component;
  const stage = parentElement.querySelector('.stage');
  const image = parentElement.querySelector('img');
  const svg = parentElement.querySelector('svg');
  const status = parentElement.querySelector('.status');
  const ns = 'http://www.w3.org/2000/svg';
  image.src = data.image;
  image.alt = data.title || 'Tablica chwytów';
  status.textContent = data.mode === 'draw' ? 'Przeciągnij po zdjęciu, aby dodać chwyt.' :
    data.mode === 'edit' ? 'Kliknij chwyt; przeciągnij go lub uchwyt w prawym dolnym rogu.' : 'Wybierz chwyt na zdjęciu.';
  svg.replaceChildren();
  svg.setAttribute('viewBox', '0 0 1 1');
  svg.setAttribute('preserveAspectRatio', 'none');
  let gesture = null;
  const clamp = (v, min = 0, max = 1) => Math.max(min, Math.min(max, v));
  const point = e => {
    const box = svg.getBoundingClientRect();
    return {x: clamp((e.clientX - box.left) / box.width), y: clamp((e.clientY - box.top) / box.height)};
  };
  const drawRect = (rect, p) => Object.entries(p).forEach(([key, value]) => rect.setAttribute(key, value));
  function region(hold) {
    const rect = document.createElementNS(ns, 'rect');
    const selected = hold.id === data.selected;
    drawRect(rect, hold.position);
    const hand = (data.highlights || {})[hold.id];
    rect.setAttribute('class', 'region' + (selected ? ' selected' : '') + (hand ? ' ' + hand.toLowerCase() : ''));
    rect.setAttribute('vector-effect', 'non-scaling-stroke');
    rect.setAttribute('tabindex', '0');
    rect.setAttribute('role', 'button');
    rect.setAttribute('aria-label', hold.name || hold.id);
    rect.dataset.id = hold.id;
    const title = document.createElementNS(ns, 'title');
    title.textContent = hold.name || hold.id;
    rect.appendChild(title);
    rect.addEventListener('keydown', e => {
      if (e.key === 'Enter' || e.key === ' ') {
        e.preventDefault();
        setTriggerValue('event', {type: 'select', id: hold.id});
      }
    });
    svg.appendChild(rect);
    if (selected && data.mode === 'edit') {
      const handle = document.createElementNS(ns, 'rect');
      drawRect(handle, {x: hold.position.x + hold.position.width - .008, y: hold.position.y + hold.position.height - .016, width: .016, height: .032});
      handle.setAttribute('class', 'handle');
      handle.dataset.resize = hold.id;
      svg.appendChild(handle);
    }
    return rect;
  }
  for (const hold of data.holds) region(hold);
  function down(e) {
    if (e.button !== 0) return;
    const start = point(e);
    const id = e.target.dataset.resize || e.target.dataset.id;
    const hold = data.holds.find(h => h.id === id);
    if (data.mode === 'draw') {
      const rect = document.createElementNS(ns, 'rect');
      rect.setAttribute('class', 'region selected');
      rect.setAttribute('vector-effect', 'non-scaling-stroke');
      svg.appendChild(rect);
      gesture = {start, rect, type: 'add', p: {x: start.x, y: start.y, width: 0, height: 0}};
    } else if (hold && data.mode === 'edit' && hold.id === data.selected) {
      gesture = {start, rect: [...svg.querySelectorAll('.region')].find(r => r.dataset.id === id),
        type: 'update', id, resize: Boolean(e.target.dataset.resize), original: {...hold.position}, p: {...hold.position}};
    } else if (hold) {
      setTriggerValue('event', {type: 'select', id});
      return;
    } else return;
    svg.setPointerCapture(e.pointerId);
    e.preventDefault();
  }
  function move(e) {
    if (!gesture) return;
    const current = point(e), g = gesture;
    if (g.type === 'add') {
      g.p = {x: Math.min(g.start.x, current.x), y: Math.min(g.start.y, current.y),
        width: Math.abs(g.start.x - current.x), height: Math.abs(g.start.y - current.y)};
    } else if (g.resize) {
      g.p = {...g.original, width: clamp(current.x - g.original.x, .002, 1 - g.original.x), height: clamp(current.y - g.original.y, .002, 1 - g.original.y)};
    } else {
      g.p = {...g.original, x: clamp(g.original.x + current.x - g.start.x, 0, 1 - g.original.width), y: clamp(g.original.y + current.y - g.start.y, 0, 1 - g.original.height)};
    }
    drawRect(g.rect, g.p);
  }
  function up(e) {
    if (!gesture) return;
    const g = gesture; gesture = null;
    if (svg.hasPointerCapture(e.pointerId)) svg.releasePointerCapture(e.pointerId);
    if (g.p.width < .002 || g.p.height < .002) { g.rect.remove(); return; }
    const p = Object.fromEntries(Object.entries(g.p).map(([k, v]) => [k, Number(v.toFixed(8))]));
    // Derive extents after rounding so rectangles on the boundary remain inside the image.
    p.width = Math.min(p.width, 1 - p.x); p.height = Math.min(p.height, 1 - p.y);
    setTriggerValue('event', {type: g.type, id: g.id || null, position: p});
  }
  function cancel() { gesture = null; }
  svg.addEventListener('pointerdown', down);
  svg.addEventListener('pointermove', move);
  svg.addEventListener('pointerup', up);
  svg.addEventListener('pointercancel', cancel);
  return () => {
    svg.removeEventListener('pointerdown', down); svg.removeEventListener('pointermove', move);
    svg.removeEventListener('pointerup', up); svg.removeEventListener('pointercancel', cancel);
  };
}
