function resetTime(label, now, weekly) {
  const match = label.match(/resets\s+(?:(sun|mon|tue|wed|thu|fri|sat)[a-z]*,?\s+)?(?:at\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)\b/i);
  if (!match || weekly !== !!match[1] || +match[2] < 1 || +match[2] > 12 || +(match[3] || 0) > 59) return;
  const date = new Date(now);
  date.setHours(+match[2] % 12 + (match[4].toLowerCase() === 'pm' ? 12 : 0), +(match[3] || 0), 0, 0);
  if (weekly) {
    const day = ['sun','mon','tue','wed','thu','fri','sat'].indexOf(match[1].toLowerCase());
    date.setDate(date.getDate() + (day - now.getDay() + 7) % 7);
  }
  if (date <= now) date.setDate(date.getDate() + (weekly ? 7 : 1));
  if (date - now <= (weekly ? 169 : 5) * 3600000) return date.getTime()/1000;
}

function parseClaude(text, now = new Date()) {
  const page = text.replace(/\s+/g,' ');
  const session = page.split(/\bCurrent session\b/i)[1]?.split(/Weekly limits|This week|All models/i)[0];
  const week = page.split(/\b(?:This week|All models)\b/i)[1]?.split(/Usage we|Extra usage|Usage credits|Sonnet|Limit resets|Opus/i)[0];
  const result = {};
  for (const [key, block] of [['five_hour',session],['seven_day',week]]) {
    const match = block?.slice(0,160).match(/(?:^|\s)(\d{1,3}(?:\.\d+)?)\s*%/i);
    if (!match || +match[1] > 100) return null;
    const reading = {used_percentage: Math.ceil(+match[1])};
    const reset = resetTime(block,now,key === 'seven_day');
    if (reset) reading.resets_at = reset;
    result[key] = reading;
  }
  return result;
}

function claudePlan(header) {
  return header.trim().match(/^Your usage\s+(Free|Pro|Max(?: 5x| 20x)?|Team|Enterprise)$/)?.[1] ?? null;
}

if (typeof module !== 'undefined') module.exports = Object.assign(parseClaude, {claudePlan});
else chrome.runtime.onMessage.addListener(({url}, sender, respond) => {
  if (sender.id !== chrome.runtime.id || url !== 'https://claude.ai/new#settings/usage' ||
      location.href !== url) return;
  const heading = [...document.querySelectorAll('h1,h2,h3,h4,[role="heading"]')]
    .find(el => el.innerText.trim() === 'Your usage');
  const plan = claudePlan(heading?.parentElement?.innerText || '');
  const send = limits => respond({...limits, plan});
  const limits = {};
  for (const [key, label] of [['five_hour','Current session'], ['seven_day','This week']]) {
    const meter = document.querySelector('[aria-label="' + label + '"][aria-valuenow],meter[aria-label="' + label + '"],progress[aria-label="' + label + '"]');
    if (!meter) break;
    const fraction = (meter.getAttribute('aria-valuetext') || '').match(/^(\d+(?:\.\d+)?)\s*%/);
    const raw = meter.getAttribute('aria-valuenow') ?? meter.getAttribute('value');
    const max = Number(meter.getAttribute('aria-valuemax') ?? meter.getAttribute('max') ?? 100);
    if (raw && !/^\d+(?:\.\d+)?$/.test(raw.trim())) break;
    const used = fraction ? +fraction[1] : raw?.trim() ? Number(raw)*100/max : NaN;
    if (!Number.isFinite(used) || used < 0 || used > 100) break;
    const reading = {used_percentage: Math.ceil(used)};
    for (let node = meter.parentElement; node && node !== document.body; node = node.parentElement) {
      if (node.querySelector('nav,aside,[contenteditable="true"]') || node.innerText.length > 450) break;
      const reset = resetTime(node.innerText, new Date(), key === 'seven_day');
      if (reset) { reading.resets_at = reset; break; }
    }
    limits[key] = reading;
  }
  if (limits.five_hour && limits.seven_day) return send(limits);
  const anchor = [...document.querySelectorAll('h2,h3,[role="heading"]')]
    .find(el => el.innerText.trim() === 'Your usage');
  for (let section = anchor?.parentElement; section && section !== document.body; section = section.parentElement) {
    if (section.querySelector('nav,aside,[contenteditable="true"]')) break;
    const report = parseClaude(section.innerText);
    if (report) return send(report);
  }
  respond({missing: limits.five_hour ? 'weekly meter' : 'session meter'});
});
