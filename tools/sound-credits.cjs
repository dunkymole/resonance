'use strict';

const fs = require('node:fs');
const path = require('node:path');
const credits = require('../App/sound-credits.json');
const target = path.join(__dirname, '..', 'SOUND-CREDITS.md');
const roles = { guidance: 'guidance', background: 'background', completion: 'completion' };
const link = (label, url) => `[${label}](${url})`;

const lines = [
  '# Sound credits',
  '',
  '<!-- Generated from App/sound-credits.json by node tools/sound-credits.cjs. -->',
  '',
  'Resonance bundles mono 12 kHz excerpts. Each recording retains its original licence.',
  ''
];
for (const item of credits) {
  lines.push(
    '## ' + item.uses.map(use => use.label).join(' / '),
    '',
    `${link(item.title, item.sourceUrl)} by ${item.author}. ${link(item.license, item.licenseUrl)}.`,
    '',
    'Used for ' + item.uses.map(use => `${use.label} (${roles[use.kind]})`).join(' and ') + '. ' + item.adaptation,
    ''
  );
  if (item.via.length) {
    lines.push('Source edition: ' + item.via.map(source => link(source.title, source.url)).join(', ') + '.', '');
  }
}
const rendered = lines.join('\n');
if (process.argv.includes('--check')) {
  if (fs.readFileSync(target, 'utf8').replace(/\r\n/g, '\n') !== rendered) {
    console.error('SOUND-CREDITS.md is out of date. Run node tools/sound-credits.cjs.');
    process.exitCode = 1;
  }
} else {
  fs.writeFileSync(target, rendered);
}
