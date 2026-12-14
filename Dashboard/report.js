function parseReport(text, meter) {
  const page = text.replace(/[\u200b-\u200f\ufeff]/g, '')
    .replace(/(\d)\s*,\s*(?=\d{3}\b)/g, '$1,').replace(/\s+/g, ' ');
  const section = page.split(/Weekly included usage/i).slice(1).join(' ').split(/Additional usage/i)[0];
  const percent = section.match(/(?:^|\s)(\d{1,3}(?:\.\d+)?)\s*%\s*used/i);
  const reset = section.match(/Resets\s*([A-Z][a-z]{2} \d{1,2}, \d{4})\s*\(UTC\)/i);
  // Grok can render a compact visual count followed by the exact accessible one.
  const total = page.match(/\bTotal\s*[\d,.]+\s*[KMBT]?\s*tokens\s*(\d{1,3}(?:[ ,]\d{3})+|\d+)\s*tokens\s*Included/i)
    || page.match(/\bTotal[\s:·-]*(?:tokens[\s:·-]*)?(\d{1,3}(?:[ ,]\d{3})+|\d+)\s*(?:tokens|Included)/i)
    || page.match(/\bTotal tokens[\s:·-]*(\d{1,3}(?:[ ,]\d{3})+|\d+)(?=\s+Included|$)/i);
  const used = meter ?? (percent ? Number(percent[1]) : NaN);
  if (!reset || !total || !Number.isFinite(used) || used < 0 || used > 100) return null;
  const tokens = Number(total[1].replace(/[ ,]/g, ''));
  return Number.isSafeInteger(tokens) ? {used:Math.round(used), reset:reset[1], tokens} : null;
}
if (typeof module !== 'undefined') module.exports = parseReport;
