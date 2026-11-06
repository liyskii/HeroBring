'use strict';
const express = require('express');
const db = require('../db');
const auth = require('../services/auth');
const players = require('../services/players');
const matches = require('../services/matches');
const tournaments = require('../services/tournaments');
const communities = require('../services/communities');
const cards = require('../services/cards');
const crApi = require('../services/crApi');
const config = require('../config');

const router = express.Router();
const { requireUser, requireAdmin } = auth;

/** async GET handler */
const page = (fn) => (req, res, next) => Promise.resolve(fn(req, res, next)).catch(next);

/**
 * async POST handler: on success redirect to the returned URL; on a
 * validation / database-rule error flash the message and go back.
 */
const act = (fn) => async (req, res, next) => {
  try {
    const to = await fn(req, res);
    if (!res.headersSent) res.redirect(303, to || req.get('Referer') || '/');
  } catch (err) {
    if (err.expose || db.isRuleError(err)) {
      res.flash('error', err.message);
      return res.redirect(303, req.get('Referer') || '/');
    }
    next(err);
  }
};

function safeNext(url) {
  return typeof url === 'string' && url.startsWith('/') && !url.startsWith('//') ? url : '/';
}

/** "2026-11-06T18:30" typed in the browser + its UTC offset (minutes) -> Date */
function fromLocal(value, tzOffset) {
  if (!value) return null;
  const m = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})/.exec(value);
  if (!m) return new Date(value);
  const utc = Date.UTC(+m[1], +m[2] - 1, +m[3], +m[4], +m[5]);
  return new Date(utc + (Number(tzOffset) || 0) * 60 * 1000);
}

// ---------------------------------------------------------------------------
// Home
// ---------------------------------------------------------------------------
router.get('/', page(async (req, res) => {
  const [top, recent, live, open, comms] = await Promise.all([
    players.leaderboard({ limit: 10 }),
    matches.list({ limit: 12 }),
    tournaments.list({ status: 'in_progress' }),
    tournaments.list({ status: 'registration' }),
    communities.list(),
  ]);
  res.render('home', { title: null, top, recent, live, open, comms: comms.slice(0, 5) });
}));

// ---------------------------------------------------------------------------
// Auth
// ---------------------------------------------------------------------------
router.get('/login', (req, res) => {
  if (req.user) return res.redirect('/');
  res.render('login', { title: 'Sign in', next: safeNext(req.query.next), form: {} });
});

router.post('/login', page(async (req, res) => {
  try {
    const token = await auth.login(req.body.login, req.body.password);
    auth.setSessionCookie(res, token);
    res.redirect(303, safeNext(req.body.next));
  } catch (err) {
    if (!err.expose) throw err;
    res.status(400).render('login', { title: 'Sign in', next: safeNext(req.body.next), error: err.message, form: { login: req.body.login } });
  }
}));

router.get('/register', (req, res) => {
  if (req.user) return res.redirect('/');
  res.render('register', { title: 'Create account', form: {} });
});

router.post('/register', page(async (req, res) => {
  try {
    const id = await auth.register({
      username: req.body.username, email: req.body.email, password: req.body.password,
      gameTag: req.body.game_tag, city: req.body.city,
    });
    auth.setSessionCookie(res, await auth.createSession(id));
    res.flash('ok', 'Account created. Your rating starts at 1000.');
    res.redirect(303, '/communities');
  } catch (err) {
    if (!err.expose) throw err;
    res.status(400).render('register', { title: 'Create account', error: err.message, form: req.body });
  }
}));

router.post('/logout', page(async (req, res) => {
  await auth.destroySession(req.cookies[auth.COOKIE]);
  res.clearCookie(auth.COOKIE);
  res.redirect(303, '/');
}));

// ---------------------------------------------------------------------------
// Ratings & players
// ---------------------------------------------------------------------------
router.get('/leaderboard', page(async (req, res) => {
  const comms = await communities.list();
  const community = req.query.community ? comms.find((c) => c.slug === req.query.community) : null;
  const rows = await players.leaderboard({ communityId: community ? community.community_id : null, city: req.query.city || null, limit: 500 });
  const cities = await db.query('SELECT DISTINCT city FROM Users WHERE city IS NOT NULL ORDER BY city');
  res.render('leaderboard', { title: 'Rating list', rows, comms, community, cities, city: req.query.city || '' });
}));

router.get('/players/:username', page(async (req, res, next) => {
  const p = await players.profile(req.params.username);
  if (!p) return next();
  const games = await matches.list({ userId: p.user_id, limit: 30 });
  res.render('player', { title: p.username, p, games });
}));

router.get('/h2h', page(async (req, res) => {
  const list = await players.options(0);
  let result = null;
  if (req.query.a && req.query.b && req.query.a !== req.query.b) {
    result = await players.headToHead(req.query.a, req.query.b);
    if (result) {
      result.list = await matches.list({ userId: result.a.user_id, opponentId: result.b.user_id, limit: 100 });
    }
  }
  res.render('h2h', { title: 'Head to head', list, result, a: req.query.a || '', b: req.query.b || '' });
}));

// ---------------------------------------------------------------------------
// Matches
// ---------------------------------------------------------------------------
router.get('/matches', page(async (req, res) => {
  const mine = req.query.mine === '1' && req.user;
  const pageNo = Math.max(1, Number(req.query.page) || 1);
  const rows = await matches.list({ userId: mine ? req.user.user_id : null, limit: 51, offset: (pageNo - 1) * 50 });
  res.render('matches', { title: 'Results', rows: rows.slice(0, 50), more: rows.length > 50, pageNo, mine });
}));

router.get('/matches/new', requireUser, page(async (req, res) => {
  const [opponents, comms, decks, games] = await Promise.all([
    players.options(req.user.user_id),
    communities.forUser(req.user.user_id),
    cards.validDecks(req.user.user_id),
    players.ratedGames(req.user.user_id),
  ]);
  res.render('match-new', {
    title: 'Report a game', opponents, comms, decks, key: matches.newKey(), myGames: games,
    preselect: req.query.opponent || '',
  });
}));

router.post('/matches', requireUser, act(async (req, res) => {
  const id = await matches.reportCasual({
    reporterId: req.user.user_id,
    opponentId: req.body.opponent_id,
    outcome: req.body.outcome,
    myCrowns: req.body.my_crowns,
    oppCrowns: req.body.opp_crowns,
    communityId: req.body.community_id || null,
    playedAt: req.body.played_at ? fromLocal(req.body.played_at, req.body.tz) : null,
    deckId: req.body.deck_id || null,
    submissionKey: req.body.key,
  });
  res.flash('ok', 'Game reported. It counts for rating once your opponent confirms it.');
  return `/matches/${id}`;
}));

router.get('/matches/:id(\\d+)', page(async (req, res, next) => {
  const m = await matches.get(Number(req.params.id));
  if (!m) return next();
  let canResolve = false;
  if (req.user) {
    const me = req.user.user_id;
    const isPlayer = [m.p1_id, m.p2_id].includes(me);
    const organizer = await db.one('SELECT fn_is_match_organizer(?, ?) AS ok', [m.match_id, me]);
    canResolve = req.user.role === 'admin' || (organizer.ok && !isPlayer);
  }
  res.render('match', { title: `${m.p1_name} vs ${m.p2_name}`, m, canResolve });
}));

router.post('/matches/:id(\\d+)/confirm', requireUser, act(async (req, res) => {
  await matches.confirm(Number(req.params.id), req.user.user_id);
  res.flash('ok', 'Result confirmed and rated.');
}));

router.post('/matches/:id(\\d+)/dispute', requireUser, act(async (req, res) => {
  await matches.dispute(Number(req.params.id), req.user.user_id, req.body.reason);
  res.flash('ok', 'Marked as disputed. An organizer will resolve it.');
}));

router.post('/matches/:id(\\d+)/void', requireUser, act(async (req, res) => {
  await matches.voidMatch(Number(req.params.id), req.user.user_id, req.body.reason);
  res.flash('ok', 'The game was voided. Any rating change was reversed.');
}));

router.get('/inbox', requireUser, page(async (req, res) => {
  const [incoming, outgoing, disputes] = await Promise.all([
    matches.inbox(req.user.user_id),
    matches.outbox(req.user.user_id),
    matches.disputesFor(req.user),
  ]);
  res.render('inbox', { title: 'To confirm', incoming, outgoing, disputes });
}));

// ---------------------------------------------------------------------------
// Tournaments
// ---------------------------------------------------------------------------
router.get('/tournaments', page(async (req, res) => {
  const rows = await tournaments.list();
  res.render('tournaments', { title: 'Tournaments', rows });
}));

router.get('/tournaments/new', requireUser, page(async (req, res) => {
  const comms = (await communities.forUser(req.user.user_id))
    .filter((c) => req.user.role === 'admin' || c.member_role !== 'member');
  const selected = comms.find((c) => c.slug === req.query.community) || comms[0];
  const venues = selected ? await communities.venues(selected.community_id) : [];
  res.render('tournament-new', { title: 'New tournament', comms, selected, venues });
}));

router.post('/tournaments', requireUser, act(async (req) => {
  const body = { ...req.body };
  body.starts_at = fromLocal(req.body.starts_at, req.body.tz);
  body.registration_deadline = req.body.registration_deadline ? fromLocal(req.body.registration_deadline, req.body.tz) : null;
  const id = await tournaments.create(req.user, body);
  return `/tournaments/${id}`;
}));

router.get('/tournaments/:id(\\d+)', page(async (req, res, next) => {
  const t = await tournaments.get(Number(req.params.id));
  if (!t) return next();
  const organizer = await tournaments.isOrganizer(db, t.tournament_id, req.user);
  const entry = req.user ? t.participants.find((p) => p.user_id === req.user.user_id) : null;
  const decks = req.user && t.deck_lock ? await cards.validDecks(req.user.user_id) : [];
  const lockedDeck = entry && t.deck_lock ? await db.query(
    `SELECT c.name FROM TournamentDeckCards tdc JOIN Cards c ON c.card_id = tdc.card_id
      WHERE tdc.tournament_id = ? AND tdc.user_id = ? ORDER BY tdc.slot`, [t.tournament_id, req.user.user_id]) : [];
  const games = await matches.list({ tournamentId: t.tournament_id, status: ['confirmed', 'pending', 'disputed'], limit: 300 });
  res.render('tournament', { title: t.name, t, organizer, entry, decks, lockedDeck, games });
}));

router.post('/tournaments/:id(\\d+)/register', requireUser, act(async (req, res) => {
  await tournaments.register(Number(req.params.id), req.user, req.body.deck_id ? Number(req.body.deck_id) : null);
  res.flash('ok', 'You are registered.');
}));

router.post('/tournaments/:id(\\d+)/withdraw', requireUser, act(async (req, res) => {
  await tournaments.withdraw(Number(req.params.id), req.user);
  res.flash('ok', 'You withdrew from the tournament.');
}));

router.post('/tournaments/:id(\\d+)/start', requireUser, act(async (req, res) => {
  await tournaments.start(Number(req.params.id), req.user);
  res.flash('ok', 'Seeded by rating. The first round is open.');
}));

router.post('/tournaments/:id(\\d+)/cancel', requireUser, act(async (req, res) => {
  await tournaments.cancel(Number(req.params.id), req.user);
  res.flash('ok', 'Tournament cancelled.');
}));

router.get('/series/:id(\\d+)', page(async (req, res, next) => {
  const s = await tournaments.getSeries(Number(req.params.id));
  if (!s) return next();
  const organizer = await tournaments.isOrganizer(db, s.tournament_id, req.user);
  const isPlayer = req.user && [s.player1_id, s.player2_id].includes(req.user.user_id);
  res.render('series', { title: `${s.p1_name || 'TBD'} vs ${s.p2_name || 'TBD'}`, s, organizer, isPlayer, key: matches.newKey() });
}));

router.post('/series/:id(\\d+)/games', requireUser, act(async (req, res) => {
  await tournaments.reportGame(Number(req.params.id), req.user, {
    winnerId: req.body.winner_id, crowns1: req.body.crowns1, crowns2: req.body.crowns2, submissionKey: req.body.key,
  });
  res.flash('ok', 'Game recorded.');
}));

router.post('/series/:id(\\d+)/walkover', requireUser, act(async (req, res) => {
  await tournaments.walkover(Number(req.params.id), req.user, req.body.winner_id);
  res.flash('ok', 'Series awarded.');
}));

// ---------------------------------------------------------------------------
// Communities
// ---------------------------------------------------------------------------
router.get('/communities', page(async (req, res) => {
  const rows = await communities.list();
  const mine = req.user ? await communities.forUser(req.user.user_id) : [];
  res.render('communities', { title: 'Communities', rows, mine: new Set(mine.map((c) => c.community_id)) });
}));

router.get('/communities/new', requireUser, (req, res) => {
  res.render('community-new', { title: 'New community' });
});

router.post('/communities', requireUser, act(async (req) => {
  const slug = await communities.create(req.user, req.body);
  return `/c/${slug}`;
}));

router.get('/c/:slug', page(async (req, res, next) => {
  const c = await communities.bySlug(req.params.slug);
  if (!c) return next();
  const [ladder, ts, recent, membership, venues] = await Promise.all([
    players.leaderboard({ communityId: c.community_id, limit: 200 }),
    tournaments.list({ communityId: c.community_id }),
    matches.list({ communityId: c.community_id, limit: 15 }),
    communities.membership(c.community_id, req.user && req.user.user_id),
    communities.venues(c.community_id),
  ]);
  const canManage = req.user && (req.user.role === 'admin'
    || (membership && membership.status === 'active' && membership.member_role !== 'member'));
  res.render('community', { title: c.name, c, ladder, ts, recent, membership, canManage, venues });
}));

router.post('/c/:slug/join', requireUser, act(async (req, res) => {
  const c = await communities.bySlug(req.params.slug);
  await communities.join(c.community_id, req.user);
  res.flash('ok', `You joined ${c.name}.`);
}));

router.post('/c/:slug/leave', requireUser, act(async (req, res) => {
  const c = await communities.bySlug(req.params.slug);
  await communities.leave(c.community_id, req.user);
  res.flash('ok', `You left ${c.name}.`);
}));

router.post('/c/:slug/members', requireUser, act(async (req, res) => {
  const c = await communities.bySlug(req.params.slug);
  await communities.setMember(c.community_id, req.user, req.body.username, req.body.role || 'member');
  res.flash('ok', 'Member updated.');
}));

router.post('/c/:slug/venues', requireUser, act(async (req, res) => {
  const c = await communities.bySlug(req.params.slug);
  const m = await communities.membership(c.community_id, req.user.user_id);
  if (req.user.role !== 'admin' && !(m && m.status === 'active' && m.member_role !== 'member')) {
    throw new auth.ValidationError('Only owners and organizers add venues');
  }
  const name = String(req.body.name || '').trim();
  if (!name) throw new auth.ValidationError('Name the venue');
  try {
    await db.query('INSERT INTO Venues (community_id, name, address, city) VALUES (?, ?, ?, ?)',
      [c.community_id, name, req.body.address || null, req.body.city || c.city || 'Unknown']);
  } catch (err) {
    if (err.code === 'ER_DUP_ENTRY') throw new auth.ValidationError('This venue already exists');
    throw err;
  }
  res.flash('ok', 'Venue added.');
}));

// ---------------------------------------------------------------------------
// Cards, collection, decks, analytics
// ---------------------------------------------------------------------------
router.get('/cards', page(async (req, res) => {
  const rows = await cards.catalog({ rarity: req.query.rarity || null, type: req.query.type || null });
  const rarities = await db.query('SELECT rarity FROM Rarities ORDER BY sort_order');
  res.render('cards', { title: 'Cards', rows, rarities, q: req.query });
}));

router.get('/collection', requireUser, page(async (req, res) => {
  const rows = await cards.collection(req.user.user_id);
  res.render('collection', { title: 'My collection', rows });
}));

router.post('/collection', requireUser, act(async (req, res) => {
  const n = await cards.saveCollection(req.user.user_id, req.body);
  res.flash('ok', `Saved ${n} cards. Levels can only go up.`);
  return '/collection';
}));

router.get('/decks', requireUser, page(async (req, res) => {
  const rows = await cards.decks(req.user.user_id);
  res.render('decks', { title: 'My decks', rows });
}));

router.get('/decks/new', requireUser, page(async (req, res) => {
  const owned = (await cards.collection(req.user.user_id)).filter((c) => c.owned);
  res.render('deck', { title: 'New deck', deck: { name: '', cards: [] }, owned });
}));

router.get('/decks/:id(\\d+)', requireUser, page(async (req, res, next) => {
  const deck = await cards.deck(Number(req.params.id), req.user.user_id);
  if (!deck) return next();
  const owned = (await cards.collection(req.user.user_id)).filter((c) => c.owned);
  res.render('deck', { title: deck.name, deck, owned });
}));

router.post('/decks', requireUser, act(async (req, res) => {
  const id = await cards.saveDeck(req.user.user_id, {
    deckId: req.body.deck_id || null, name: req.body.name, cardIds: req.body.cards, lock: req.body.lock === '1',
  });
  res.flash('ok', req.body.lock === '1' ? 'Deck is valid and locked.' : 'Draft saved.');
  return `/decks/${id}`;
}));

router.post('/decks/:id(\\d+)/delete', requireUser, act(async (req, res) => {
  await cards.deleteDeck(req.user.user_id, Number(req.params.id));
  res.flash('ok', 'Deck deleted.');
  return '/decks';
}));

router.get('/analytics', page(async (req, res) => {
  const data = await cards.analytics();
  const usage = await db.query(
    `SELECT c.name, COUNT(*) AS n FROM MatchCards mc
       JOIN CardVersions cv ON cv.card_version_id = mc.card_version_id
       JOIN Cards c ON c.card_id = cv.card_id
       JOIN Matches m ON m.match_id = mc.match_id AND m.status = 'confirmed'
      GROUP BY c.name ORDER BY n DESC LIMIT 15`);
  const decks = await db.one(
    `SELECT COUNT(DISTINCT CONCAT(match_id, '-', user_id)) AS n FROM MatchCards`);
  res.render('analytics', { title: 'Card analytics', ...data, usage, deckCount: decks.n });
}));

// ---------------------------------------------------------------------------
// Admin
// ---------------------------------------------------------------------------
router.get('/admin', requireUser, requireAdmin, page(async (req, res) => {
  const [consistency, chain, runs, counts] = await Promise.all([
    db.query('SELECT * FROM v_rating_consistency'),
    db.query('SELECT * FROM v_rating_chain_breaks'),
    db.query(`SELECT s.*, u.username AS target FROM ApiSyncRuns s LEFT JOIN Users u ON u.user_id = s.target_user_id
               ORDER BY s.sync_id DESC LIMIT 20`),
    db.one(`SELECT (SELECT COUNT(*) FROM Users) AS users, (SELECT COUNT(*) FROM Matches) AS matches,
                   (SELECT COUNT(*) FROM Matches WHERE status = 'confirmed') AS confirmed,
                   (SELECT COUNT(*) FROM RatingEvents) AS events, (SELECT COUNT(*) FROM Tournaments) AS tournaments,
                   (SELECT COUNT(*) FROM Cards) AS cards`),
  ]);
  const tagged = await db.query('SELECT user_id, username, game_tag FROM Users WHERE game_tag IS NOT NULL ORDER BY username');
  res.render('admin', { title: 'Admin', consistency, chain, runs, counts, tagged, apiConfigured: Boolean(config.crApi.token) });
}));

router.post('/admin/sync/:type', requireUser, requireAdmin, act(async (req, res) => {
  try {
    let r;
    if (req.params.type === 'cards') r = await crApi.syncCards(req.user.user_id);
    else if (req.params.type === 'player') r = await crApi.syncPlayer(Number(req.body.user_id), req.user.user_id);
    else if (req.params.type === 'battlelog') r = await crApi.syncBattlelog(Number(req.body.user_id), req.user.user_id);
    else throw new auth.ValidationError('Unknown sync type');
    res.flash('ok', `Sync #${r.syncId}: ${r.imported} of ${r.seen} imported.`);
  } catch (err) {
    if (err instanceof crApi.ApiError || err.httpStatus !== undefined) {
      res.flash('error', `API call failed: ${err.message}`);
    } else if (!err.expose && !db.isRuleError(err)) {
      res.flash('error', err.message);
    } else {
      throw err;
    }
  }
  return '/admin';
}));

module.exports = router;
