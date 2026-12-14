const host = 'local.ai_usage.grok';
const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
async function read(product) {
  const url = product === 'claude' ? 'https://claude.ai/new#settings/usage' : 'https://grok.com/dashboard/usage?filter=product&filterValues=' + product;
  const tab = await chrome.tabs.create({url, active:false});
  try {
    let previous, missing = 'sign-in or page';
    for (let i = 0; i < 20; i++) {
      await wait(1000);
      const current = await chrome.tabs.get(tab.id);
      if (current.active) throw Error('Tab in use');
      if (current.status !== 'complete') continue;
      const data = await chrome.tabs.sendMessage(tab.id, {url}).catch(() => null);
      if (data?.missing) missing = data.missing;
      if (data && !data.missing && JSON.stringify(data) === JSON.stringify(previous)) return data;
      previous = data;
    }
    return {missing};
  } finally {
    const current = await chrome.tabs.get(tab.id).catch(() => null);
    if (current && !current.active && await chrome.tabs.sendMessage(tab.id, {url}).then(() => true, () => false))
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
    const [a,b] = await Promise.allSettled([read('cursor'), read('grok-build')]);
    const x = a.value, y = b.value;
    const sample = x && y && !x.missing && !y.missing && x.reset === y.reset && x.used === y.used
      ? {used:x.used, reset:x.reset, cursor:x.tokens, build:y.tokens, month:x.month ?? null, plan:x.plan ?? null} : {};
    const result = await chrome.runtime.sendNativeMessage(host, sample);
    await chrome.action.setBadgeText({text: result.ok ? '' : '!'});
    const status = result.ok ? 'Updated ' + new Date().toLocaleTimeString() :
      (x?.missing ? 'Grok Build desktop: ' + x.missing : y?.missing ? 'Grok Build terminal: ' + y.missing : 'Reports inconsistent');
    grokStatus = 'Grok: ' + status;
    await showStatus();
    if (!result.ok) await chrome.alarms.clear('usage');
  } catch (error) {
    const status = /not found/i.test(error.message) ? 'Host not registered' :
      /forbidden/i.test(error.message) ? 'Host permission denied' : 'Local helper disconnected';
    grokStatus = 'Grok: ' + status;
    await showStatus();
    await chrome.action.setBadgeText({text:'!'});
  } finally { busy = false; }
}
let checkingClaude = false;
async function refreshClaude() {
  if (checkingClaude) return;
  checkingClaude = true;
  try {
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
  refreshClaude();

  chrome.alarms.create('usage', {periodInMinutes:5});
  return refresh();
}
chrome.runtime.onInstalled.addListener(start);
chrome.runtime.onStartup.addListener(start);
chrome.action.onClicked.addListener(start);
chrome.alarms.onAlarm.addListener(alarm => { if (alarm.name === 'usage') refresh();
  if (alarm.name === 'claude') refreshClaude(); });
