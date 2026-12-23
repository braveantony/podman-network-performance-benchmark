const CONTAINER = '.docusaurus-mermaid-container';

function close() {
  document.querySelectorAll('.mermaid-overlay').forEach((el) => el.remove());
  document.body.classList.remove('mermaid-zoom-open');
}

function show(node) {
  const overlay = document.createElement('div');
  overlay.className = 'mermaid-overlay';
  overlay.setAttribute('role', 'dialog');
  overlay.setAttribute('aria-label', '放大檢視（點一下或按 Esc 關閉）');
  overlay.appendChild(node);
  document.body.appendChild(overlay);
  document.body.classList.add('mermaid-zoom-open');
}

if (typeof window !== 'undefined') {
  document.addEventListener('click', (e) => {
    if (e.target.closest('.mermaid-overlay')) return close();
    const figure = e.target.closest('.np-figure');
    if (figure) return show(figure.cloneNode(true));
    const container = e.target.closest(CONTAINER);
    const svg = container && container.querySelector('svg');
    if (svg) {
      const clone = svg.cloneNode(true);
      ['style', 'width', 'height'].forEach((a) => clone.removeAttribute(a));
      return show(clone);
    }
    const img = e.target.closest('.markdown img');
    if (img) {
      const clone = img.cloneNode(true);
      clone.removeAttribute('style');
      clone.className = 'zoomed-shot';
      show(clone);
    }
  });
  document.addEventListener('keydown', (e) => { if (e.key === 'Escape') close(); });
}

export function onRouteDidUpdate() { close(); }
