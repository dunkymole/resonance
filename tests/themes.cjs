const assert = require('node:assert/strict');

function luminance(cssColor) {
  const values = cssColor.match(/[\d.]+/g).slice(0, 3).map(Number).map(channel => {
    const s = channel / 255;
    return s <= .04045 ? s / 12.92 : ((s + .055) / 1.055) ** 2.4;
  });
  return .2126 * values[0] + .7152 * values[1] + .0722 * values[2];
}

function contrast(a, b) {
  const l = [luminance(a), luminance(b)].sort((x, y) => x - y);
  return (l[1] + .05) / (l[0] + .05);
}

module.exports = async function checkThemes(page) {
  const theme = page.locator('#theme');
  assert.equal(await theme.inputValue(), 'tide');
  assert.deepEqual(await theme.locator('option').evaluateAll(options => options.map(option => option.value)),
    ['tide', 'dusk', 'dune']);
  await page.evaluate(() => localStorage.setItem('resonance.theme', 'slopstrap'));
  await page.reload();
  assert.equal(await theme.inputValue(), 'tide');
  for (const name of ['dusk', 'dune', 'tide']) {
    await theme.selectOption(name);
    await page.reload();
    assert.equal(await theme.inputValue(), name);
    assert.equal(await page.locator('html').getAttribute('data-theme'), name);
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth));

    // Exercise the exact active-session controls without recording a session or needing a strap.
    await page.evaluate(() => {
      for (const id of ['pause', 'stop']) document.getElementById(id).hidden = false;
      document.getElementById('pause').textContent = 'Resume';
    });
    for (const id of ['pause', 'stop']) {
      const button = page.locator('#' + id);
      for (const state of ['normal', 'hover', 'focus', 'disabled']) {
        if (state === 'hover') await button.hover();
        if (state === 'focus') {
          await page.keyboard.press('Tab');
          await button.focus();
        }
        if (state === 'disabled') await button.evaluate(b => { b.disabled = true; });
        const colors = await button.evaluate(b => {
          const style = getComputedStyle(b);
          return { text: style.color, fill: style.backgroundColor, outline: style.outlineColor,
            outlineStyle: style.outlineStyle, surface: getComputedStyle(b.closest('.pacer')).backgroundColor };
        });
        assert(contrast(colors.text, colors.fill) >= 4.5, [name, id, state, 'text contrast'].join(' '));
        if (state === 'focus') {
          assert.notEqual(colors.outlineStyle, 'none');
          assert(contrast(colors.outline, colors.surface) >= 3, [name, id, 'focus contrast'].join(' '));
        }
      }
    }
  }
  await page.reload();
};
