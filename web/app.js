// UI of the playground. The conversion itself is firespec's Dart code,
// compiled to firespec.js, which defines window.firespecRun(yaml, mode).
'use strict';

const spec = document.getElementById('spec');
const out = document.getElementById('out');
const files = document.getElementById('files');
const mode = document.getElementById('mode');
const tabs = [...document.querySelectorAll('[role="tab"]')];

let tab = 'check';
let current = null; // last result
const chosen = {}; // tab -> selected file path

function el(tag, attrs, ...children) {
  const e = document.createElement(tag);
  Object.assign(e, attrs);
  for (const c of children) e.append(c);
  return e;
}

function render() {
  for (const t of tabs) t.setAttribute('aria-selected', String(t.dataset.tab === tab));
  files.replaceChildren();
  out.replaceChildren();
  if (!current) {
    out.append(el('p', { className: 'muted', textContent: 'Loading…' }));
    return;
  }
  if (tab === 'check') {
    out.append(
      el('div', {
        className: 'summary ' + (current.ok ? 'ok' : 'bad'),
        textContent: current.summary,
      }),
    );
    const items = [
      ...current.issues.map((i) => [i.severity, i.path, i.message]),
      ...current.notes.map((n) => ['note', 'rules', n]),
    ];
    if (items.length) {
      out.append(
        el('ul', { className: 'issues' },
          ...items.map(([sev, path, msg]) =>
            el('li', {},
              el('span', { className: 'sev-' + sev, textContent: sev }), ' ',
              el('span', { className: 'path', textContent: path }), ' ',
              msg,
            ),
          ),
        ),
      );
    }
    return;
  }
  const list = current[tab];
  if (!list.length) {
    out.append(el('p', { className: 'muted', textContent: 'Nothing generated: fix the errors on the Check tab.' }));
    return;
  }
  let path = chosen[tab];
  if (!list.some((f) => f.path === path)) {
    // Start on the first collection rather than the runtime helpers.
    path = (list.find((f) => !f.path.includes('runtime')) ?? list[0]).path;
  }
  chosen[tab] = path;
  if (list.length > 1) {
    for (const f of list) {
      const b = el('button', { type: 'button', textContent: f.path });
      if (f.path === path) b.setAttribute('aria-current', 'true');
      b.addEventListener('click', () => { chosen[tab] = f.path; render(); });
      files.append(b);
    }
  }
  out.append(el('pre', { textContent: list.find((f) => f.path === path).contents }));
}

let timer = 0;
function run() {
  if (typeof window.firespecRun !== 'function') return;
  current = JSON.parse(window.firespecRun(spec.value, mode.value));
  render();
}
function schedule() {
  clearTimeout(timer);
  timer = setTimeout(run, 250);
}

for (const t of tabs) {
  t.addEventListener('click', () => { tab = t.dataset.tab; render(); });
}
spec.addEventListener('input', schedule);
mode.addEventListener('change', run);
spec.addEventListener('keydown', (e) => {
  if (e.key !== 'Tab') return;
  e.preventDefault();
  spec.setRangeText('  ', spec.selectionStart, spec.selectionEnd, 'end');
  schedule();
});
document.getElementById('reset').addEventListener('click', () => {
  spec.value = window.FIRESPEC_EXAMPLE;
  run();
});

spec.value = window.FIRESPEC_EXAMPLE;
// firespec.js calls this once firespecRun exists.
window.firespecReady = run;
