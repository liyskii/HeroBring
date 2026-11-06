'use strict';
// JavaScript mirror of fn_elo_expected / fn_elo_k / fn_elo_next in schema.sql.
// The database is the source of truth; this is used for previews ("a win
// gives +12") and is unit-tested against the same numbers.

const START = 1000;
const FLOOR = 100;
const CEIL = 4000;
const PROVISIONAL_GAMES = 10;

function expected(ra, rb) {
  // DECIMAL(5,4) in SQL
  return Math.round((1 / (1 + Math.pow(10, (rb - ra) / 400))) * 10000) / 10000;
}

function kFactor(ratedGames) {
  return ratedGames < PROVISIONAL_GAMES ? 40 : 20;
}

function next(r, k, score, exp) {
  // SQL ROUND() on DECIMAL rounds half away from zero
  const raw = r + k * (score - exp);
  const rounded = raw < 0 ? -Math.round(-raw) : Math.round(raw);
  return Math.max(FLOOR, Math.min(CEIL, rounded));
}

/** Rating change for player A against B for each possible result. */
function preview(ra, rb, gamesA) {
  const e = expected(ra, rb);
  const k = kFactor(gamesA);
  return {
    expected: e,
    k,
    win: next(ra, k, 1, e) - ra,
    draw: next(ra, k, 0.5, e) - ra,
    loss: next(ra, k, 0, e) - ra,
  };
}

module.exports = { START, FLOOR, CEIL, PROVISIONAL_GAMES, expected, kFactor, next, preview };
