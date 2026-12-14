// Only answer a request from our own worker in its temporary tab.
chrome.runtime.onMessage.addListener(({url}, sender, respond) => {
  if (sender.id !== chrome.runtime.id || location.href !== url) return;
  // Trigger lazy chart rendering in our temporary background tab only.
  const chart = [...document.querySelectorAll('h2,h3,[role="heading"]')]
    .find(el => /Tokens per day|Usage events/i.test(el.textContent));
  if (chart) chart.scrollIntoView({block:'center', behavior:'instant'});
  const meter = document.querySelector('[aria-label="Weekly included usage"][aria-valuenow]');
  const value = meter?.getAttribute('aria-valuenow');
  // The chart can expose its precise count only to assistive technology.
  const summaries = [];
  for (const el of document.querySelectorAll('[aria-label],[aria-description],[title],[role="status"],.sr-only,summary,figcaption')) {
    for (const value of [el.ariaLabel, el.getAttribute('aria-label'), el.getAttribute('title'),
        el.getAttribute('aria-description'), el.textContent]) {
      if (value && value.length < 500 && /tokens/i.test(value)) summaries.push(value);
    }
  }
  const chartText = [];
  const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  while (walker.nextNode()) {
    const node = walker.currentNode;
    if (node.parentElement.closest('script,style,template,noscript')) continue;
    if (node.textContent.trim() === 'Usage events') break;
    chartText.push(node.textContent.trim());
  }
  const page = [document.body.innerText, ...summaries, chartText.join(' '),
                chartText.join('')].join(' ');
  const report = parseReport(page, value ? Number(value) : undefined);
  if (report && new URL(url).searchParams.get('filterValues') === 'cursor') {
    const buttons = [...document.querySelectorAll('button,[role="button"]')];
    const labels = buttons.map(el => el.getAttribute('aria-label') || el.innerText || '');
    const range = labels.find(s => /^Date range/i.test(s)) || '';
    const filter = labels.find(s => /^Filter usage(,| Filtered)/i.test(s)) || '';
    const accounts = buttons.filter(el =>
      el.matches('[aria-haspopup="menu"],[aria-haspopup="true"]') &&
      el.closest('aside,nav,[role="navigation"],[data-sidebar]'));
    report.plan = cursorPlan(accounts.map(el => el.innerText || ''));
    report.month = cursorMonth(range, filter, new Date());
  }
  respond(report || {missing: !/Weekly included usage/i.test(page) ? 'weekly label' :
    !/Resets.*UTC/i.test(page.replace(/\\s+/g,' ')) ? 'reset date' : 'usage summary'});
});

// Require the chart's own date and product controls, not the events table below it.
function cursorMonth(range, filter, now) {
  if (!/^(?:Filter usage,?\s*Filtered by Product,?\s*1:\s*)?Cursor$/i.test(filter.trim())) return null;
  const key = now.toISOString().slice(0,7);
  const month = now.toLocaleString('en-US', {month:'short',timeZone:'UTC'});
  const day = now.getUTCDate();
  const label = range.replace(/^Date range[: ]*/i,'').replace(/[–—]/g,'-').replace(/\s+/g,' ').trim();
  const end = day === 1 ? '(?: *- *(?:'+month+' )?1)?' : ' *- *(?:'+month+' )?'+day;
  return new RegExp('^'+month+' 1'+end+', '+key.slice(0,4)+'$','i').test(label) ? key : null;
}

// Only return a known tier from the account control, never its account name.
function cursorPlan(controls) {
  const tiers = new Set();
  for (const text of controls) {
    const lines = text.trim().split(/\n+/).map(s => s.trim());
    if (lines.length < 2 || /^(upgrade|try|switch|subscribe)\b/i.test(lines[0])) continue;
    const tier = lines.at(-1);
    if (/^(Free|Hobby|Pro\+?|Super|Ultra|Teams|Business|Enterprise)$/.test(tier)) tiers.add(tier);
  }
  return tiers.size === 1 ? [...tiers][0] : null;
}
