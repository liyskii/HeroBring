'use strict';
const test = require('node:test');
const assert = require('node:assert');
const elo = require('../src/lib/elo');

test('equal ratings: expected 0.5, provisional K=40 gives +/-20', () => {
  assert.strictEqual(elo.expected(1000, 1000), 0.5);
  const p = elo.preview(1000, 1000, 0);
  assert.deepStrictEqual([p.win, p.draw, p.loss], [20, 0, -20]);
});

test('established player (10+ games) uses K=20', () => {
  assert.strictEqual(elo.kFactor(9), 40);
  assert.strictEqual(elo.kFactor(10), 20);
  const p = elo.preview(1000, 1000, 25);
  assert.deepStrictEqual([p.win, p.loss], [10, -10]);
});

test('beating a much stronger player gains more than beating a weaker one', () => {
  const up = elo.preview(1000, 1400, 20).win;
  const down = elo.preview(1400, 1000, 20).win;
  assert.ok(up > down);
  assert.strictEqual(elo.expected(1400, 1000), 0.9091);
  assert.strictEqual(up, 18);
  assert.strictEqual(down, 2);
});

test('rating never drops below 100', () => {
  assert.strictEqual(elo.next(110, 40, 0, 0.5), 100);
});
