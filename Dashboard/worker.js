const host = 'local.ai_usage.grok';
const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
async function enabled(name) {
  const reply = await chrome.runtime.sendNativeMessage(host, {query:'providers'});
  if (!Array.isArray(reply?.providers)) throw Error('Invalid provider settings');
  return reply.providers.includes(name);
}
// Only clean up tabs created by this worker that the user never selected.
const backgroundTabs = new Set();
chrome.tabs.onActivated.addListener(({tabId}) => backgroundTabs.delete(tabId));
async function read(product) {
  const url = product === 'claude' ? 'https://claude.ai/new#settings/usage' : 'https://grok.com/dashboard/usage?filter=product&filterValues=' + product;
  const tab = await chrome.tabs.create({url, active:false});
  if (!tab.active) backgroundTabs.add(tab.id);
  try {
    let previous, missing = 'sign-in or page';
    for (let i = 0; i < 20; i++) {
      await wait(1000);
      const current = await chrome.tabs.get(tab.id);
      if (current.active || !backgroundTabs.has(tab.id)) {
        backgroundTabs.delete(tab.id);
        throw Error('Tab in use');
      }
      if (current.status !== 'complete') continue;
      const data = await chrome.tabs.sendMessage(tab.id, {url}).catch(() => null);
      if (data?.missing) missing = data.missing;
      if (data && !data.missing && JSON.stringify(data) === JSON.stringify(previous)) return data;
      previous = data;
    }
    return {missing};
  } finally {
    const current = await chrome.tabs.get(tab.id).catch(() => null);
    if (backgroundTabs.delete(tab.id) && current && !current.active)
      await chrome.tabs.remove(tab.id);
  }
}
let grokStatus = 'Grok pending', claudeStatus = 'Claude pending';
async function showStatus() {
  await chrome.action.setTitle({title:'Refresh AI Model Meter · ' + grokStatus + ' · ' + claudeStatus});
}
let busy = false;
async function refresh() {
  if (busy) return;
  busy = true;
  try {
    if (!await enabled('Cursor')) {
      grokStatus = 'Grok disabled';
      await chrome.action.setBadgeText({text:''});
      await showStatus();
      return;
    }
    const [a,b] = await Promise.allSettled([read('cursor'), read('grok-build')]);
    const x = a.value, y = b.value;
    // The desktop report owns the displayed quota. Never mix in a different window.
    const matching = y && !y.missing && x?.reset === y.reset && x?.used === y.used;
    const sample = x && !x.missing
      ? {used:x.used, reset:x.reset, cursor:x.tokens, build:matching ? y.tokens : null,
         month:x.month ?? null, plan:x.plan ?? null} : {};
    const result = await chrome.runtime.sendNativeMessage(host, sample);
    await chrome.action.setBadgeText({text: result.ok ? '' : '!'});
    const status = result.ok ? 'Updated ' + new Date().toLocaleTimeString() :
      (x?.missing ? 'Grok Build desktop: ' + x.missing : x ? 'Report rejected' : 'Desktop unavailable');
    grokStatus = 'Grok: ' + status + (result.ok ? '' : ' · Retrying every 5 minutes');
    await showStatus();
  } catch (error) {
    const status = /not found/i.test(error.message) ? 'Host not registered' :
      /forbidden/i.test(error.message) ? 'Host permission denied' : 'Local helper disconnected';
    grokStatus = 'Grok: ' + status + ' · Retrying every 5 minutes';
    await showStatus();
    await chrome.action.setBadgeText({text:'!'});
  } finally { busy = false; }
}
let checkingClaude = false;
async function refreshClaude() {
  if (checkingClaude) return;
  checkingClaude = true;
  try {
    if (!await enabled('Claude')) {
      claudeStatus = 'Claude disabled';
      await showStatus();
      return;
    }
    const report = await read('claude').catch(() => null);
    const result = await chrome.runtime.sendNativeMessage(host, {
      claude: report && !report.missing ? {five_hour:report.five_hour, seven_day:report.seven_day} : {},
      plan: report?.plan ?? null
    });
    claudeStatus = 'Claude: ' + (result.ok ? new Date().toLocaleTimeString() :
      report?.missing || 'check sign-in');
    await showStatus();
  } catch {
    claudeStatus = 'Claude: helper unavailable';
    await showStatus();
  } finally {
    checkingClaude = false;
  }
}

function start() {
  chrome.alarms.create('claude', {periodInMinutes:5});
  chrome.alarms.create('usage', {periodInMinutes:5});
  return Promise.all([refreshClaude(), refresh()]);
}
chrome.runtime.onInstalled.addListener(start);
chrome.runtime.onStartup.addListener(start);
chrome.action.onClicked.addListener(start);
chrome.alarms.onAlarm.addListener(alarm => { if (alarm.name === 'usage') refresh();
  if (alarm.name === 'claude') refreshClaude(); });
