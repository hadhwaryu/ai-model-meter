const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const scene = {chrome:{runtime:{onMessage:{addListener(){}}}}};
vm.runInNewContext(fs.readFileSync('Dashboard/reader.js','utf8'), scene);
const read = (range, filter='Filter usage, Filtered by Product, 1: Cursor', date='2026-12-14') =>
  scene.cursorMonth(range,filter,new Date(date+'T22:00:00Z'));
assert.equal(read('Date range Dec 1 – 14, 2026'),'2026-12');
assert.equal(read('Date range Dec 1 – Dec 14, 2026'),'2026-12');
assert.equal(read('Jan 1, 2027','Cursor','2027-01-01'),'2027-01');
for (const invalid of ['Nov 1 – 14, 2026','Dec 2 – 14, 2026','Dec 1 – 13, 2026','Nov 15 – Dec 14, 2026','Dec 1 – 14, 2025',''])
  assert.equal(read(invalid),null);
assert.equal(read('Dec 1 – 14, 2026','Grok Build'),null);
assert.equal(read('Dec 1 – 14, 2026','Cursor, Grok Build'),null);
console.log('Calendar and product checks passed');
assert.equal(scene.cursorPlan(['My settings', 'Account\nSuper']), 'Super');
assert.equal(scene.cursorPlan(['Upgrade to Super','Super','Account\nUnknown']), null);
assert.equal(scene.cursorPlan(['Upgrade to\nUltra', 'Account\nSuper']), 'Super');
assert.equal(scene.cursorPlan(['Upgrade to\nUltra', 'Account\nUnknown']), null);
assert.equal(scene.cursorPlan(['Account\nPro', 'Workspace\nTeams']), null);
