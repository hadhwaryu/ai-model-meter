const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const event = () => ({addListener(fn) { this.fire = fn; }});
const alarms = new Map();
const reports = [];
let desktop, terminal, badge, offline, takeOver, nextID = 0;
const tabs = new Map();
const chrome = {
  alarms: {onAlarm:event(), create:(key, value) => alarms.set(key, value),
    clear:key => alarms.delete(key)},
  action: {onClicked:event(), setTitle() {}, setBadgeText({text}) { badge = text; }},
  runtime: {onInstalled:event(), onStartup:event(), async sendNativeMessage(host, sample) {
    if (sample.query === 'providers') return {providers:['Claude','Cursor']};
    if (!sample.claude) reports.push(sample);
    return {ok: sample.used !== undefined};
  }},
  tabs: {
    onActivated:event(),
    async create({url}) { tabs.set(++nextID, url); return {id:nextID}; },
    async get() { return {status:'complete', active:false}; },
    async remove(id) { tabs.delete(id); },
    async sendMessage(id) {
      const url = tabs.get(id);
      if (takeOver && url.endsWith('cursor')) {
        this.onActivated.fire({tabId:id});
        takeOver = false;
      }
      if (offline) throw Error('No content script');
      if (url.includes('claude.ai')) return {five_hour:{}, seven_day:{}};
      return (url.endsWith('cursor') ? desktop : terminal) || {missing:'usage summary'};
    }
  }
};
vm.runInNewContext(fs.readFileSync(require.resolve('../Dashboard/worker.js'), 'utf8'),
  {chrome, setTimeout:fn => fn()});
async function tick() {
  assert.equal(alarms.get('usage')?.periodInMinutes, 5);
  chrome.alarms.onAlarm.fire({name:'usage'});
  await new Promise(resolve => setImmediate(resolve));
}
(async () => {
  await chrome.runtime.onStartup.fire();
  assert.equal(badge, '!');
  await tick();
  desktop = {used:12, reset:'Dec 20, 2026', tokens:50};
  terminal = {...desktop, tokens:10};
  await tick();
  assert.equal(reports.at(-1).cursor, 50);
  assert.equal(reports.at(-1).build, 10);
  assert.equal(badge, '');
  terminal = undefined;
  await tick();
  assert.equal(reports.at(-1).cursor, 50);
  assert.equal(reports.at(-1).build, null);
  assert.equal(reports.at(-1).used, 12);
  assert.equal(badge, '');
  terminal = {...desktop, used:15};
  await tick();
  assert.equal(reports.at(-1).build, null);
  assert.equal(reports.at(-1).used, 12);
  offline = true;
  await tick();
  await tick();
  assert.equal(tabs.size, 0, 'Failed polls must close their background tabs');
  takeOver = true;
  await tick();
  assert.equal(tabs.size, 1, 'Keep a tab the user selected, even after switching away');
  offline = false;
  await tick();
  assert.equal(badge, '');
  assert.equal(tabs.size, 1);
})().catch(error => { console.error(error); process.exitCode = 1; });
