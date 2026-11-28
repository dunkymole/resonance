'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require('playwright');
const { guidanceRecordings } = require('../App/core');
const entries = require('../App/sound-credits.json');
const root = path.resolve(__dirname, '..');
const read = file => fs.readFileSync(path.join(root, file), 'utf8');

function nativeOptions(binding) {
  const source = read('App/Resonance.swift');
  const picker = source.match(new RegExp('Picker\\([^\\n]*selection:\\s*\\$' + binding + '\\)\\s*\\{([^}]+)\\}'));
  assert(picker, 'Missing native sound picker for ' + binding);
  return Array.from(picker[1].matchAll(/Text\("([^"]+)"\)\.tag\("([^"]+)"\)/g),
    ([, label, id]) => ({id, label}));
}

function compareOptions(choices, kind) {
  const pairs = values => [...new Set(values.map(({id, label}) => JSON.stringify([id, label])))].sort();
  const credited = entries.flatMap(entry => entry.uses).filter(use => use.kind === kind);
  assert.deepEqual(pairs(credited), pairs(choices.filter(choice => choice.id !== 'off')),
    kind + ' credit IDs and labels must match the selectable options');
  if (kind === 'guidance') {
    for (const {id} of choices) {
      const assets = entries.filter(entry => entry.uses.some(use => use.kind === kind && use.id === id))
        .map(entry => entry.asset);
      assert.deepEqual(assets.sort(), [...guidanceRecordings(id)].sort(), 'Credit every recording in ' + id);
    }
  }
}

async function main() {
  const assets = fs.readdirSync(path.join(root, 'App/Sounds'))
    .filter(name => name.endsWith('.pcm')).map(name => path.basename(name, '.pcm')).sort();
  assert.deepEqual(entries.map(entry => entry.asset).sort(), assets, 'Credit each bundled recording once');
  const completion = entries.filter(entry => entry.uses.some(use => use.kind === 'completion'));
  assert.equal(completion.length, 1, 'Credit the practice completion sound');
  // The optional chime bypasses the breathing-cycle renderer in both apps.
  assert.equal(read('web/end-cue.js').match(/ambience\('([^']+)'\)/)?.[1], completion[0].asset);
  assert.equal(read('App/Session.swift').match(/if completionChime[^{]+?core\.recording\("([^"]+)"\)/)?.[1],
    completion[0].asset);
  for (const entry of entries) {
    assert(entry.uses.length, 'Remove unused recording ' + entry.asset);
    for (const use of entry.uses) {
      assert(['guidance','background','completion'].includes(use.kind), 'Unknown credit kind ' + use.kind);
      if (use.kind === 'background') assert.equal(use.id, entry.asset);
    }
  }
  compareOptions(nativeOptions('tone'), 'guidance');
  compareOptions(nativeOptions('background'), 'background');

  const browser = await chromium.launch();
  try {
    const page = await browser.newPage({serviceWorkers:'block'});
    const mime = {'.html':'text/html', '.js':'text/javascript', '.css':'text/css', '.json':'application/json'};
    await page.route('https://resonance.test/**', route => {
      const url = new URL(route.request().url());
      const name = url.pathname === '/' ? '/index.html' : url.pathname;
      const file = path.resolve(root, '.' + name);
      if (!file.startsWith(root + path.sep) || !fs.existsSync(file)) return route.fulfill({status:404});
      return route.fulfill({path:file, contentType:mime[path.extname(file)] || 'application/octet-stream'});
    });
    await page.goto('https://resonance.test/');
    const endUse = completion[0].uses.find(use => use.kind === 'completion');
    const endCheckbox = page.locator('label input[type=checkbox]').and(page.locator('#' + endUse.id));
    assert.equal(await endCheckbox.count(), 1, 'Completion credit must identify the optional chime control');
    for (const [selector, kind] of [['#tone','guidance'], ['#bed','background']]) {
      const choices = await page.locator(selector + ' option').evaluateAll(options =>
        options.map(option => ({id:option.value, label:option.label})));
      compareOptions(choices, kind);
    }
    const disclosure = page.locator('#soundCredits');
    const summary = disclosure.locator('summary');
    assert.equal(await summary.textContent(), 'Audio credits');
    assert.equal(await disclosure.evaluate(element => element.open), false);
    await summary.focus();
    await page.keyboard.press('Enter');
    await disclosure.locator('dt').first().waitFor({state:'visible'});
    const text = await disclosure.innerText();
    const hrefs = await disclosure.locator('a').evaluateAll(links => links.map(link => link.href));
    for (const entry of entries) {
      for (const use of entry.uses) assert(text.includes(use.label), 'Missing visible credit for ' + use.label);
      for (const url of [entry.sourceUrl, entry.licenseUrl, ...entry.via.map(source => source.url)])
        assert(hrefs.includes(new URL(url).href), 'Missing attribution link ' + url);
    }
    await page.keyboard.press('Enter');
    assert.equal(await disclosure.evaluate(element => element.open), false);
  } finally {
    await browser.close();
  }
}

main().catch(error => {console.error(error); process.exitCode = 1;});
