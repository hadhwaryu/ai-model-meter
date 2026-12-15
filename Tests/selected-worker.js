const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

let providers = ['Codex'], report = null, activate = false;
const opened = [], closed = [], listeners = new Set(), reports = [];
const event = {addListener() {}};
const chrome = {
  tabs: {
    onActivated: {
      addListener: f => listeners.add(f),
      removeListener: f => listeners.delete(f)
    },
    async create({url}) { return {id: opened.push(url)}; },
    async get(id) { return {id, status:'complete', active:false}; },
    async sendMessage(id) {
      if (activate) for (const f of listeners) f({tabId:id});
      if (!report) throw Error('No receiver');
      return report;
    },
    async remove(id) { closed.push(id); }
  },
  runtime: {
    onStartup:event, onInstalled:event,
    async sendNativeMessage(host, data) {
      if (data.query === 'providers') return {providers};
      reports.push(data);
      return {ok:!!report};
    }
  },
  action: {onClicked:event, async setBadgeText() {}, async setTitle() {}},
  alarms: {onAlarm:event, create() {}, async clear() { assert.fail('disabled polling'); }}
};
const worker = vm.createContext({chrome, setTimeout: callback => callback()});
vm.runInContext(fs.readFileSync(__dirname + '/../Dashboard/worker.js','utf8'), worker);

(async () => {
  await worker.start();
  assert.equal(opened.length, 0);
  assert.equal(reports.length, 0);
  providers = ['Cursor'];
  await worker.start();
  assert.equal(opened.length, 2);
  assert.deepEqual(closed.sort(), [1,2]);
  report = {used:1, reset:'tomorrow', tokens:5};
  await worker.refresh();
  assert.equal(reports.at(-1).cursor, 5);
  assert.equal(closed.length, 4);
  providers = ['Claude'];
  activate = true;
  await worker.start();
  assert.equal(opened.length, 5);
  assert.match(opened.at(-1), /claude\.ai/);
  assert.equal(closed.length, 4);
  assert.equal(listeners.size, 1);
})();
