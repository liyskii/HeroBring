'use strict';
// JSON API (same services as the website). Auth: the session cookie.
const express = require('express');
const db = require('../db');
const auth = require('../services/auth');
const players = require('../services/players');
const matches = require('../services/matches');
const tournaments = require('../services/tournaments');
const elo = require('../lib/elo');

const router = express.Router();
const h = (fn) => (req, res, next) => Promise.resolve(fn(req, res, next)).catch(next);

router.get('/leaderboard', h(async (req, res) => {
  res.json(await players.leaderboard({ limit: Math.min(500, Number(req.query.limit) || 100) }));
}));

router.get('/players/:username', h(async (req, res) => {
  const p = await players.profile(req.params.username);
  if (!p) return res.status(404).json({ error: 'Not found' });
  res.json(p);
}));

router.get('/matches', h(async (req, res) => {
  res.json(await matches.list({ limit: Math.min(200, Number(req.query.limit) || 50) }));
}));

router.get('/matches/:id(\\d+)', h(async (req, res) => {
  const m = await matches.get(Number(req.params.id));
  if (!m) return res.status(404).json({ error: 'Not found' });
  res.json(m);
}));

router.post('/matches', auth.requireUser, h(async (req, res) => {
  const id = await matches.reportCasual({
    reporterId: req.user.user_id,
    opponentId: req.body.opponent_id,
    outcome: req.body.outcome,
    myCrowns: req.body.my_crowns,
    oppCrowns: req.body.opp_crowns,
    communityId: req.body.community_id || null,
    playedAt: req.body.played_at || null,
    deckId: req.body.deck_id || null,
    submissionKey: req.body.key,
  });
  res.status(201).json({ match_id: id, status: 'pending' });
}));

router.post('/matches/:id(\\d+)/confirm', auth.requireUser, h(async (req, res) => {
  await matches.confirm(Number(req.params.id), req.user.user_id);
  res.json(await matches.get(Number(req.params.id)));
}));

router.get('/tournaments', h(async (req, res) => {
  res.json(await tournaments.list());
}));

router.get('/tournaments/:id(\\d+)', h(async (req, res) => {
  const t = await tournaments.get(Number(req.params.id));
  if (!t) return res.status(404).json({ error: 'Not found' });
  res.json(t);
}));

/** What would a result against this opponent do to my rating? */
router.get('/elo/preview', auth.requireUser, h(async (req, res) => {
  const opp = await db.one('SELECT current_rating FROM Users WHERE user_id = ?', [Number(req.query.opponent)]);
  if (!opp) return res.status(404).json({ error: 'Not found' });
  const games = await players.ratedGames(req.user.user_id);
  res.json({ rating: req.user.current_rating, opponent: opp.current_rating,
    ...elo.preview(req.user.current_rating, opp.current_rating, games) });
}));

module.exports = router;
