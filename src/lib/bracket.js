'use strict';
// Pure pairing algorithms. They return plain data; services/tournaments.js
// writes it to TournamentRounds / TournamentSeries inside a transaction.

/**
 * Standard bracket order for a power-of-two size, so seeds 1 and 2 can only
 * meet in the final: size 8 -> [1, 8, 4, 5, 2, 7, 3, 6].
 */
function seedOrder(size) {
  if (size < 2 || (size & (size - 1)) !== 0) throw new Error('size must be a power of two >= 2');
  let order = [1, 2];
  while (order.length < size) {
    const n = order.length * 2;
    order = order.flatMap((s) => [s, n + 1 - s]);
  }
  return order;
}

/**
 * Single elimination with byes for the top seeds.
 * @param {number[]} players user ids ordered by seed (index 0 = seed 1)
 * @returns {{rounds:number, series:Array<{round, pos, p1, p2, nextRound, nextPos, nextSlot}>}}
 */
function singleElimination(players) {
  if (players.length < 2) throw new Error('need at least 2 players');
  let size = 2;
  while (size < players.length) size *= 2;
  const rounds = Math.log2(size);
  const order = seedOrder(size);
  const series = [];
  for (let r = 1; r <= rounds; r++) {
    const count = size / 2 ** r;
    for (let pos = 1; pos <= count; pos++) {
      let p1 = null;
      let p2 = null;
      if (r === 1) {
        const s1 = order[2 * (pos - 1)];
        const s2 = order[2 * (pos - 1) + 1];
        p1 = players[s1 - 1] ?? null;
        p2 = players[s2 - 1] ?? null;
      }
      series.push({
        round: r,
        pos,
        p1,
        p2,
        nextRound: r < rounds ? r + 1 : null,
        nextPos: r < rounds ? Math.ceil(pos / 2) : null,
        nextSlot: r < rounds ? (pos % 2 === 1 ? 1 : 2) : null,
      });
    }
  }
  return { rounds, series };
}

/** Place of the loser of a series in round r of an R-round elimination. */
function eliminationPlace(round, rounds) {
  return 2 ** (rounds - round) + 1;
}

/**
 * Round robin by the circle method. Everyone plays everyone once.
 * Odd count: one player sits out each round (no series is created for it).
 * @returns {Array<Array<[number, number]>>} rounds of pairs
 */
function roundRobin(players) {
  if (players.length < 2) throw new Error('need at least 2 players');
  const list = players.slice();
  if (list.length % 2 === 1) list.push(null);
  const n = list.length;
  const rounds = [];
  for (let r = 0; r < n - 1; r++) {
    const pairs = [];
    for (let i = 0; i < n / 2; i++) {
      const a = list[i];
      const b = list[n - 1 - i];
      if (a !== null && b !== null) {
        // alternate sides so nobody is always "player 1"
        pairs.push(r % 2 === 0 ? [a, b] : [b, a]);
      }
    }
    rounds.push(pairs);
    // rotate everyone except the first
    list.splice(1, 0, list.pop());
  }
  return rounds;
}

/** Recommended number of Swiss rounds. */
function swissRoundCount(n) {
  return Math.max(1, Math.ceil(Math.log2(n)));
}

/**
 * Pair one Swiss round.
 * @param {Array<{id:number, points:number, seed:number, hadBye:boolean}>} standings
 * @param {Set<string>} played keys "a-b" (a < b) of pairs that already met
 * @returns {{pairs: Array<[number, number]>, bye: number|null}}
 */
function swissPairing(standings, played) {
  const key = (a, b) => (a < b ? `${a}-${b}` : `${b}-${a}`);
  const sorted = standings.slice().sort((a, b) => b.points - a.points || a.seed - b.seed);

  let bye = null;
  if (sorted.length % 2 === 1) {
    // lowest-ranked player who has not had a bye yet
    for (let i = sorted.length - 1; i >= 0; i--) {
      if (!sorted[i].hadBye) { bye = sorted[i].id; break; }
    }
    if (bye === null) bye = sorted[sorted.length - 1].id;
  }
  const pool = sorted.filter((p) => p.id !== bye).map((p) => p.id);

  // Depth-first search: pair the top player with the closest opponent they
  // have not met; backtrack if the rest cannot be paired. Falls back to
  // allowing a rematch only if no rematch-free pairing exists.
  function solve(rest, allowRematch) {
    if (rest.length === 0) return [];
    const [first, ...others] = rest;
    for (let i = 0; i < others.length; i++) {
      const opp = others[i];
      if (!allowRematch && played.has(key(first, opp))) continue;
      const remaining = others.slice(0, i).concat(others.slice(i + 1));
      const sub = solve(remaining, allowRematch);
      if (sub) return [[first, opp], ...sub];
    }
    return null;
  }

  const pairs = solve(pool, false) || solve(pool, true);
  return { pairs, bye };
}

/** First Swiss round: top half against bottom half (1 v n/2+1, ...). */
function swissFirstRound(players) {
  const list = players.slice();
  let bye = null;
  if (list.length % 2 === 1) bye = list.pop();
  const half = list.length / 2;
  const pairs = [];
  for (let i = 0; i < half; i++) pairs.push([list[i], list[i + half]]);
  return { pairs, bye };
}

module.exports = {
  seedOrder,
  singleElimination,
  eliminationPlace,
  roundRobin,
  swissRoundCount,
  swissPairing,
  swissFirstRound,
};
