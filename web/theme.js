(() => {
  'use strict';
  const key = 'resonance.theme';
  const colors = { tide: '#123d43', dusk: '#2b2544', dune: '#493629', slopstrap: '#16132d' };

  function apply(value) {
    const theme = Object.hasOwn(colors, value) ? value : 'tide';
    document.documentElement.dataset.theme = theme;
    document.querySelector('meta[name="theme-color"]').content = colors[theme];
    const picker = document.getElementById('theme');
    if (picker) picker.value = theme;
    window.dispatchEvent(new Event('resonance-themechange'));
  }

  let initial = 'tide';
  try { initial = localStorage.getItem(key); } catch {}
  apply(initial);

  document.addEventListener('DOMContentLoaded', () => {
    const picker = document.getElementById('theme');
    picker.value = document.documentElement.dataset.theme;
    picker.addEventListener('change', () => {
      apply(picker.value);
      try { localStorage.setItem(key, picker.value); } catch {}
    });
  });
  window.addEventListener('storage', event => {
    if (event.key === key || event.key === null) apply(event.newValue);
  });
})();
