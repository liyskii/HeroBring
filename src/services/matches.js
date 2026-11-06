'use strict';
const crypto = require('crypto');
const db = require('../db');
const { ValidationError } = require('./auth');

function newKey() {
  return crypto.randomUUID();
}

function toUtcDate(value) {
  if (!value) return db.now();
  // <input type="datetime-local"> has no zone; the browser sends local time,
  // the form also posts the client offset in minutes (tz) when available.
  const d = new Date(value);
  if (Number.isNaN(d.getTime())) throw new ValidationError('Invalid date');
  return d;
}

function crowns(v) {
  const n = Number(v);
  if (!Number.isInteger(n) || n < 0 || n > 3) throw new ValidationError('Crowns must be 0–3');
  return n;
}

/**
 * Copy a deck (or a tournament deck-lock) into MatchCards for one player,
 * using the current card version and the player's level (capped).
 */
async function snapshotDeck(conn, matchId, userId, cardIds, levelCap) {
  if (!cardIds || cardIds.length === 0) return;
  if (cardIds.length !== 8) throw new ValidationError('A deck snapshot needs 8 cards');
  const rows = await conn.q(
    `SELECT v.card_id, v.card_version_id, COALESCE(pc.level, r.display_start_level) AS level,
            COALESCE(pc.evolution_level, 0) AS evo
       FROM v_card_current v
       JOIN Rarities r ON r.rarity = v.rarity
       LEFT JOIN PlayerCards pc ON pc.card_id = v.card_id AND pc.user_id = ?
      WHERE v.card_id IN (?)`,
    [userId, cardIds],
  );
  if (rows.length !== 8) throw new ValidationError('Every card needs a published version');
  const byCard = new Map(rows.map((r) => [r.card_id, r]));
  const values = cardIds.map((cardId, i) => {
    const r = byCard.get(cardId);
    const level = levelCap ? Math.min(r.level, levelCap) : r.level;
    return [matchId, userId, i + 1, r.card_version_id, level, r.evo];
  });
  await conn.q(
    'INSERT INTO MatchCards (match_id, user_id, slot, card_version_id, level_at_match, evolution_level) VALUES ?',
    [values],
  );
}

async function deckCards(conn, deckId, userId) {
  const deck = await conn.one('SELECT status FROM Decks WHERE deck_id = ? AND user_id = ?', [deckId, userId]);
  if (!deck) throw new ValidationError('Deck not found');
  if (deck.status !== 'valid') throw new ValidationError('Only a valid (locked) deck can be attached to a match');
  const rows = await conn.q('SELECT card_id FROM DeckCards WHERE deck_id = ? ORDER BY slot', [deckId]);
  return rows.map((r) => r.card_id);
}

/** Report a casual game. The reporter is position 1. Returns match_id. */
async function reportCasual({ reporterId, opponentId, outcome, myCrowns, oppCrowns, communityId, playedAt, deckId, submissionKey }) {
  opponentId = Number(opponentId);
  if (!opponentId || opponentId === reporterId) throw new ValidationError('Choose an opponent');
  if (!['win', 'loss', 'draw'].includes(outcome)) throw new ValidationError('Choose the result');
  const c1 = crowns(myCrowns);
  const c2 = crowns(oppCrowns);
  if (outcome === 'draw' && c1 !== c2) throw new ValidationError('A draw needs equal crowns');
  if (outcome === 'win' && c1 < c2) throw new ValidationError('You cannot win with fewer crowns');
  if (outcome === 'loss' && c1 > c2) throw new ValidationError('You cannot lose with more crowns');
  const when = toUtcDate(playedAt);
  if (when.getTime() > db.now().getTime() + 5 * 60 * 1000) throw new ValidationError('The game cannot be in the future');
  const key = /^[0-9a-f-]{36}$/i.test(submissionKey || '') ? submissionKey : newKey();

  const existing = await db.one('SELECT match_id FROM Matches WHERE submission_key = ?', [key]);
  if (existing) return existing.match_id; // retried form post

  return db.tx(async (conn) => {
    const opp = await conn.one('SELECT user_id FROM Users WHERE user_id = ? AND is_active', [opponentId]);
    if (!opp) throw new ValidationError('Opponent not found');
    let community = null;
    if (communityId) {
      community = Number(communityId);
      const members = await conn.one(
        `SELECT COUNT(*) AS n FROM CommunityMembers
          WHERE community_id = ? AND user_id IN (?, ?) AND status = 'active'`,
        [community, reporterId, opponentId],
      );
      if (members.n !== 2) throw new ValidationError('Both players must be members of the community');
    }
    const winnerPos = outcome === 'win' ? 1 : outcome === 'loss' ? 2 : null;
    const res = await conn.q(
      `INSERT INTO Matches (submission_key, source, community_id, played_at, recorded_at, winner_position, reported_by)
       VALUES (?, 'manual', ?, ?, GREATEST(?, UTC_TIMESTAMP()), ?, ?)`,
      [key, community, when, when, winnerPos, reporterId],
    );
    const matchId = res.insertId;
    await conn.q('INSERT INTO MatchPlayers (match_id, position, user_id, crowns) VALUES (?, 1, ?, ?), (?, 2, ?, ?)',
      [matchId, reporterId, c1, matchId, opponentId, c2]);
    if (deckId) {
      const cards = await deckCards(conn, Number(deckId), reporterId);
      await snapshotDeck(conn, matchId, reporterId, cards, null);
    }
    return matchId;
  });
}

async function confirm(matchId, userId) {
  const tournaments = require('./tournaments');
  return db.tx(async (conn) => {
    const m = await conn.one('SELECT series_id FROM Matches WHERE match_id = ?', [matchId]);
    if (!m) throw new ValidationError('Match not found');
    await conn.q('CALL sp_rate_match(?, ?)', [matchId, userId]);
    if (m.series_id) await tournaments.afterGame(conn, m.series_id);
  });
}

async function dispute(matchId, userId, reason) {
  reason = String(reason || '').trim().slice(0, 255);
  if (!reason) throw new ValidationError('Say what is wrong with the result');
  const res = await db.query(
    `UPDATE Matches m
        JOIN MatchPlayers mp ON mp.match_id = m.match_id AND mp.user_id = ?
        SET m.status = 'disputed', m.disputed_by = ?, m.dispute_reason = ?
      WHERE m.match_id = ? AND m.status = 'pending' AND NOT (m.reported_by <=> ?)`,
    [userId, userId, reason, matchId, userId],
  );
  if (res.affectedRows !== 1) throw new ValidationError('Only the opponent can dispute a pending result');
}

async function voidMatch(matchId, userId, reason) {
  reason = String(reason || '').trim().slice(0, 255);
  return db.tx(async (conn) => {
    await conn.q('CALL sp_void_reverse(?, ?, ?)', [matchId, userId, reason || null]);
  });
}

const MATCH_LIST_SQL = `
  SELECT m.match_id, m.played_at, m.status, m.winner_position, m.series_id, m.game_no,
         m.reported_by, m.dispute_reason, m.void_reason, m.source,
         p1.user_id AS p1_id, u1.username AS p1_name, p1.crowns AS p1_crowns,
         p2.user_id AS p2_id, u2.username AS p2_name, p2.crowns AS p2_crowns,
         r1.delta AS p1_delta, r2.delta AS p2_delta,
         r1.rating_after AS p1_after, r2.rating_after AS p2_after,
         COALESCE(c.slug, tc.slug) AS community_slug, COALESCE(c.name, tc.name) AS community_name,
         t.tournament_id, t.name AS tournament_name, ts.round_number
    FROM Matches m
    JOIN MatchPlayers p1 ON p1.match_id = m.match_id AND p1.position = 1
    JOIN MatchPlayers p2 ON p2.match_id = m.match_id AND p2.position = 2
    JOIN Users u1 ON u1.user_id = p1.user_id
    JOIN Users u2 ON u2.user_id = p2.user_id
    LEFT JOIN RatingEvents r1 ON r1.match_id = m.match_id AND r1.user_id = p1.user_id AND r1.kind = 'match'
    LEFT JOIN RatingEvents r2 ON r2.match_id = m.match_id AND r2.user_id = p2.user_id AND r2.kind = 'match'
    LEFT JOIN Communities c ON c.community_id = m.community_id
    LEFT JOIN TournamentSeries ts ON ts.series_id = m.series_id
    LEFT JOIN Tournaments t ON t.tournament_id = ts.tournament_id
    LEFT JOIN Communities tc ON tc.community_id = t.community_id`;

async function list({ userId, opponentId, communityId, tournamentId, status = 'confirmed', limit = 50, offset = 0 } = {}) {
  const where = [];
  const params = [];
  if (status) { where.push('m.status IN (?)'); params.push([].concat(status)); }
  if (userId) { where.push('(p1.user_id = ? OR p2.user_id = ?)'); params.push(userId, userId); }
  if (opponentId) { where.push('(p1.user_id = ? OR p2.user_id = ?)'); params.push(opponentId, opponentId); }
  if (tournamentId) { where.push('t.tournament_id = ?'); params.push(tournamentId); }
  if (communityId) { where.push('COALESCE(m.community_id, t.community_id) = ?'); params.push(communityId); }
  params.push(Number(limit), Number(offset));
  return db.query(
    `${MATCH_LIST_SQL} ${where.length ? 'WHERE ' + where.join(' AND ') : ''}
     ORDER BY m.played_at DESC, m.match_id DESC LIMIT ? OFFSET ?`,
    params,
  );
}

async function get(matchId) {
  const m = await db.one(`${MATCH_LIST_SQL} WHERE m.match_id = ?`, [matchId]);
  if (!m) return null;
  m.cards = await db.query(
    `SELECT mc.user_id, mc.slot, c.name, c.rarity, cv.resource_cost, mc.level_at_match, cv.version_no
       FROM MatchCards mc
       JOIN CardVersions cv ON cv.card_version_id = mc.card_version_id
       JOIN Cards c ON c.card_id = cv.card_id
      WHERE mc.match_id = ? ORDER BY mc.user_id, mc.slot`,
    [matchId],
  );
  return m;
}

/** Matches the user must act on: confirm the opponent's report. */
async function inbox(userId) {
  return db.query(
    `${MATCH_LIST_SQL}
      WHERE m.status = 'pending' AND (p1.user_id = ? OR p2.user_id = ?) AND NOT (m.reported_by <=> ?)
      ORDER BY m.played_at`,
    [userId, userId, userId],
  );
}

/** Own reports still waiting for the opponent. */
async function outbox(userId) {
  return db.query(`${MATCH_LIST_SQL} WHERE m.status = 'pending' AND m.reported_by = ? ORDER BY m.played_at`, [userId]);
}

/** Disputed games an organizer/admin can resolve. */
async function disputesFor(user) {
  if (user.role === 'admin') {
    return db.query(`${MATCH_LIST_SQL} WHERE m.status = 'disputed' ORDER BY m.played_at`);
  }
  return db.query(
    `${MATCH_LIST_SQL}
      JOIN CommunityMembers cm ON cm.community_id = COALESCE(m.community_id, t.community_id)
       AND cm.user_id = ? AND cm.status = 'active' AND cm.member_role IN ('owner','organizer')
     WHERE m.status = 'disputed' AND ? NOT IN (p1.user_id, p2.user_id)
     ORDER BY m.played_at`,
    [user.user_id, user.user_id],
  );
}

module.exports = { newKey, reportCasual, confirm, dispute, voidMatch, list, get, inbox, outbox, disputesFor, snapshotDeck, crowns };
