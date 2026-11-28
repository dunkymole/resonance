(() => {
  'use strict';
  const key = 'resonance.theme';
  const motionKey = 'resonance.dialMotion';
  const colors = { tide: '#123d43', dusk: '#2b2544', dune: '#493629' };

  function apply(value) {
    const theme = Object.hasOwn(colors, value) ? value : 'tide';
    document.documentElement.dataset.theme = theme;
    document.querySelector('meta[name="theme-color"]').content = colors[theme];
    const picker = document.getElementById('theme');
    if (picker) picker.value = theme;
    window.dispatchEvent(new Event('resonance-themechange'));
  }

  function applyMotion(value) {
    const mode = value === 'steady' || value === 'full' ? value : 'system';
    document.documentElement.dataset.dialMotion = mode;
    const picker = document.getElementById('dialMotion');
    if (picker) picker.value = mode;
  }
  let initial = 'tide', initialMotion = 'system';
  try { initial = localStorage.getItem(key); initialMotion = localStorage.getItem(motionKey); } catch {}
  apply(initial);
  applyMotion(initialMotion);

  document.addEventListener('DOMContentLoaded', () => {
    const picker = document.getElementById('theme');
    picker.value = document.documentElement.dataset.theme;
    picker.addEventListener('change', () => {
      apply(picker.value);
      try { localStorage.setItem(key, picker.value); } catch {}
    });
    const motion = document.getElementById('dialMotion');
    motion.value = document.documentElement.dataset.dialMotion;
    motion.addEventListener('change', () => {
      applyMotion(motion.value);
      try { localStorage.setItem(motionKey, motion.value); } catch {}
    });
  });
  window.addEventListener('storage', event => {
    if (event.key === key || event.key === null) apply(event.newValue);
    if (event.key === motionKey || event.key === null) applyMotion(event.newValue);
  });
})();
