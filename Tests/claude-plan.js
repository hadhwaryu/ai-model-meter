const assert = require('node:assert/strict');
const {claudePlan} = require('../Dashboard/claude.js');
assert.equal(claudePlan('Your usage\nPro'), 'Pro');
assert.equal(claudePlan('Your usage Max 5x'), 'Max 5x');
assert.equal(claudePlan('Upgrade to Pro'), null);
assert.equal(claudePlan('Your usage\nUnknown'), null);
