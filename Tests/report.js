const assert = require('node:assert/strict');
const parse = require('../Dashboard/report.js');
const sample = 'Weekly included usage 4 % used Bugbot 3% Resets Dec 20, 2026 (UTC) Additional usage Total 10,123 tokens Included 10,123 tokens Credit usage $0';
assert.deepEqual(parse(sample), {used:4, reset:'Dec 20, 2026', tokens:10123});
assert.equal(parse(sample.replaceAll('10,123','0')).tokens,0);
for (const bad of ['', 'Log in',sample.replace('4 %','104 %'), sample.replace('Total','Missing'),sample.replace('UTC','local')]) assert.equal(parse(bad),null);
for (const invalid of ['-22', '+5', '1000', '100.5', '12.3.4', '1,200']) {
  assert.equal(parse(sample.replace('4 %', invalid + '%')), null);
}
