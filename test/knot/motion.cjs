// Run with KNOT_FORCES set to an absolute KNOT library_forces.js path.
'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const init = require('../../tools/knot_motion.cjs');
const input = {
  version: 1,
  solver: process.env.KNOT_FORCES,
  aspect: 1.45,
  bounds: [-120, -100, 400, 300],
  points: [0, 0, -120, 300, 400, -100],
  links: [0, 1, 0, 2, 0, 2],
};

test('uses real KNOT forces and holds the first point out of all replies', () => {
  const run = init(input);
  const first = run().slice();
  assert.equal(first.length, input.points.length + 1);
  assert.equal(first[0], 1);
  assert.ok(first.every(Number.isInteger));
  assert.notDeepEqual(first.slice(3), input.points.slice(2));
  assert.deepEqual(first.slice(3), init(input)().slice(3));
  let last;
  for (let step = 2; step <= 55; step++) {
    last = run();
    assert.equal(last[0], step);
    assert.ok(last.every(Number.isInteger));
  }
  assert.equal(last[2], 0);
  assert.throws(run);
});

test('rejects invalid geometry and oversized work', () => {
  for (const change of [
    { bounds: [1, 1, 0, 0] }, { bounds: [1, 2] },
    { version: 2 }, { aspect: 0 }, { solver: 'library_forces.js' }, { links: [0, 3] },
    { points: [0, 2, 3] }, { points: [0, 0, 1, Infinity] }, { links: [0, 1.1] },
    { links: [0, 1, 2] }, { links: [0, -1] }, { points: new Array(8194).fill(0) },
    { links: new Array(80002).fill(0) },
  ]) assert.throws(() => init({ ...input, ...change }));
});

test('a full 4096-node step remains finite with coincident starting points', () => {
  const frame = init({ ...input, points: new Array(8192).fill(0) })();
  assert.equal(frame.length, 8193);
  assert.ok(frame.every(Number.isInteger));
});

test('one response per request, silent failures and clean EOF', () => {
  const start = (packet) => spawnSync(
    process.execPath, [require.resolve('../../tools/knot_motion.cjs')],
    { input: packet, encoding: 'utf8', timeout: 5000 }
  );
  for (const n of [1, 3, 55]) {
    const result = start(JSON.stringify(input) + '\n' + 'next\n'.repeat(n - 1));
    assert.ifError(result.error);
    assert.equal(result.status, 0);
    assert.equal(result.stderr, '');
    const rows = result.stdout.trim().split('\n').map(s => JSON.parse(s));
    assert.equal(rows.length, n);
    assert.equal(rows[n - 1][0], n);
  }
  const bad = start('not a request\n');
  assert.equal(bad.status, 1);
  assert.equal(bad.stdout + bad.stderr, '');
});
