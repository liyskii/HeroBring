'use strict';
const test = require('node:test');
const assert = require('node:assert');
const b = require('../src/lib/bracket');

test('seed order keeps 1 and 2 apart until the final', () => {
  assert.deepStrictEqual(b.seedOrder(8), [1, 8, 4, 5, 2, 7, 3, 6]);
  assert.deepStrictEqual(b.seedOrder(4), [1, 4, 2, 3]);
});

test('single elimination with 6 players gives byes to seeds 1 and 2', () => {
  const players = [11, 12, 13, 14, 15, 16];
  const { rounds, series } = b.singleElimination(players);
  assert.strictEqual(rounds, 3);
  const r1 = series.filter((s) => s.round === 1);
  assert.strictEqual(r1.length, 4);
  const byes = r1.filter((s) => s.p2 === null).map((s) => s.p1);
  assert.deepStrictEqual(byes.sort(), [11, 12]);
  assert.ok(r1.every((s) => s.p1 !== null), 'no series without any player');
  const final = series.find((s) => s.round === 3);
  assert.strictEqual(final.nextRound, null);
});

test('elimination places', () => {
  assert.strictEqual(b.eliminationPlace(3, 3), 2);
  assert.strictEqual(b.eliminationPlace(2, 3), 3);
  assert.strictEqual(b.eliminationPlace(1, 3), 5);
});

test('round robin: everyone meets everyone exactly once', () => {
  for (const n of [2, 3, 4, 5, 8]) {
    const players = Array.from({ length: n }, (_, i) => i + 1);
    const rounds = b.roundRobin(players);
    const seen = new Set();
    for (const round of rounds) {
      const inRound = new Set();
      for (const [x, y] of round) {
        assert.ok(!inRound.has(x) && !inRound.has(y), 'player twice in a round');
        inRound.add(x); inRound.add(y);
        const k = Math.min(x, y) + '-' + Math.max(x, y);
        assert.ok(!seen.has(k), 'pair repeated');
        seen.add(k);
      }
    }
    assert.strictEqual(seen.size, (n * (n - 1)) / 2);
  }
});

test('swiss pairing avoids rematches and gives the bye to the lowest player without one', () => {
  const standings = [
    { id: 1, points: 1, seed: 1, hadBye: false },
    { id: 2, points: 1, seed: 2, hadBye: false },
    { id: 3, points: 0, seed: 3, hadBye: false },
    { id: 4, points: 0, seed: 4, hadBye: false },
    { id: 5, points: 1, seed: 5, hadBye: true },
  ];
  const played = new Set(['1-3', '2-4']);
  const { pairs, bye } = b.swissPairing(standings, played);
  assert.strictEqual(bye, 4);
  for (const [x, y] of pairs) {
    assert.ok(!played.has(Math.min(x, y) + '-' + Math.max(x, y)));
  }
  assert.strictEqual(pairs.length, 2);
});

test('swiss first round: top half vs bottom half', () => {
  assert.deepStrictEqual(b.swissFirstRound([1, 2, 3, 4]).pairs, [[1, 3], [2, 4]]);
  assert.strictEqual(b.swissFirstRound([1, 2, 3]).bye, 3);
});
