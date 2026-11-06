'use strict';
const db = require('../db');
const bracket = require('../lib/bracket');
const { ValidationError } = require('./auth');
const matches = require('./matches');

const FORMATS = {
  single_elimination: 'Single elimination',
  round_robin: 'Round robin',
  swiss: 'Swiss',
};

// ---------------------------------------------------------------------------
// Permissions
// ---------------------------------------------------------------------------

async function isOrganizer(q, tournamentId, user) {
  if (!user) return false;
  if (user.role === 'admin') return true;
  const row = await q.one(
    `SELECT 1 AS ok FROM Tournaments t
       JOIN CommunityMembers cm ON cm.community_id = t.community_id
      WHERE t.tournament_id = ? AND cm.user_id = ? AND cm.status = 'active'
        AND cm.member_role IN ('owner','organizer')`,
    [tournamentId, user.user_id],
  );
  return Boolean(row);
}

async function assertOrganizer(q, tournamentId, user) {
  if (!(await isOrganizer(q, tournamentId, user))) {
    throw new ValidationError('Only organizers of this community can do that');
  }
}

// ---------------------------------------------------------------------------
// Create / register
// ---------------------------------------------------------------------------

async function create(user, input) {
  const communityId = Number(input.community_id);
  const name = String(input.name || '').trim();
  if (!name) throw new ValidationError('Name the tournament');
  if (!FORMATS[input.format]) throw new ValidationError('Choose a format');
  const bestOf = Number(input.best_of || 3);
  const maxPlayers = Number(input.max_players || 16);
  const startsAt = new Date(input.starts_at);
  const deadline = input.registration_deadline ? new Date(input.registration_deadline) : startsAt;
  if (Number.isNaN(startsAt.getTime())) throw new ValidationError('Set the start time');
  if (Number.isNaN(deadline.getTime()) || deadline > startsAt) {
    throw new ValidationError('Registration must close before the start');
  }
  const swissRounds = input.format === 'swiss'
    ? Number(input.swiss_rounds || bracket.swissRoundCount(maxPlayers)) : null;
  const levelCap = input.level_cap ? Number(input.level_cap) : null;

  const member = await db.one(
    `SELECT member_role FROM CommunityMembers WHERE community_id = ? AND user_id = ? AND status = 'active'`,
    [communityId, user.user_id],
  );
  if (user.role !== 'admin' && (!member || member.member_role === 'member')) {
    throw new ValidationError('Only owners and organizers of the community can create tournaments');
  }
  try {
    const res = await db.query(
      `INSERT INTO Tournaments (community_id, created_by, venue_id, name, description, format, best_of,
                                max_players, swiss_rounds, level_cap, deck_lock, registration_deadline, starts_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      [communityId, user.user_id, input.venue_id ? Number(input.venue_id) : null, name,
        input.description ? String(input.description).trim() : null, input.format, bestOf, maxPlayers,
        swissRounds, levelCap, input.deck_lock ? 1 : 0, deadline, startsAt],
    );
    return res.insertId;
  } catch (err) {
    if (err.code === 'ER_DUP_ENTRY') throw new ValidationError('This community already has a tournament with that name');
    if (err.code === 'ER_CHECK_CONSTRAINT_VIOLATED') throw new ValidationError('Check the settings: ' + err.message);
    throw err;
  }
}

async function register(tournamentId, user, deckId) {
  return db.tx(async (conn) => {
    const t = await conn.one('SELECT * FROM Tournaments WHERE tournament_id = ? FOR UPDATE', [tournamentId]);
    if (!t) throw new ValidationError('Tournament not found');
    if (t.status !== 'registration') throw new ValidationError('Registration is closed');
    if (new Date(t.registration_deadline) < db.now()) throw new ValidationError('The registration deadline has passed');
    const count = await conn.one(
      `SELECT COUNT(*) AS n FROM TournamentParticipants WHERE tournament_id = ? AND status = 'registered'`,
      [tournamentId],
    );
    if (count.n >= t.max_players) throw new ValidationError('The tournament is full');

    const comm = await conn.one('SELECT visibility FROM Communities WHERE community_id = ?', [t.community_id]);
    const membership = await conn.one(
      'SELECT status FROM CommunityMembers WHERE community_id = ? AND user_id = ?',
      [t.community_id, user.user_id],
    );
    if (!membership || membership.status !== 'active') {
      if (membership && membership.status === 'banned') throw new ValidationError('You are banned from this community');
      if (comm.visibility !== 'public') throw new ValidationError('This community is invite-only');
      await conn.q(
        `INSERT INTO CommunityMembers (community_id, user_id) VALUES (?, ?)
         ON DUPLICATE KEY UPDATE status = 'active'`,
        [t.community_id, user.user_id],
      );
    }

    let cards = [];
    if (t.deck_lock) {
      if (!deckId) throw new ValidationError('This tournament locks decks: choose one of your valid decks');
      const deck = await conn.one('SELECT status FROM Decks WHERE deck_id = ? AND user_id = ?', [deckId, user.user_id]);
      if (!deck || deck.status !== 'valid') throw new ValidationError('Choose a valid deck');
      cards = await conn.q('SELECT card_id, slot FROM DeckCards WHERE deck_id = ? ORDER BY slot', [deckId]);
    }
    const existing = await conn.one(
      'SELECT status FROM TournamentParticipants WHERE tournament_id = ? AND user_id = ?',
      [tournamentId, user.user_id],
    );
    if (existing && existing.status === 'registered') throw new ValidationError('You are already registered');
    if (existing) {
      await conn.q(
        `UPDATE TournamentParticipants SET status = 'registered', registered_at = UTC_TIMESTAMP()
          WHERE tournament_id = ? AND user_id = ?`,
        [tournamentId, user.user_id],
      );
      await conn.q('DELETE FROM TournamentDeckCards WHERE tournament_id = ? AND user_id = ?', [tournamentId, user.user_id]);
    } else {
      await conn.q('INSERT INTO TournamentParticipants (tournament_id, user_id) VALUES (?, ?)', [tournamentId, user.user_id]);
    }
    if (cards.length) {
      await conn.q(
        'INSERT INTO TournamentDeckCards (tournament_id, user_id, slot, card_id) VALUES ?',
        [cards.map((c) => [tournamentId, user.user_id, c.slot, c.card_id])],
      );
    }
  });
}

async function withdraw(tournamentId, user) {
  const res = await db.query(
    `UPDATE TournamentParticipants tp JOIN Tournaments t ON t.tournament_id = tp.tournament_id
        SET tp.status = 'dropped'
      WHERE tp.tournament_id = ? AND tp.user_id = ? AND t.status = 'registration'`,
    [tournamentId, user.user_id],
  );
  if (res.affectedRows !== 1) throw new ValidationError('You can only withdraw before the tournament starts');
}

async function cancel(tournamentId, user) {
  return db.tx(async (conn) => {
    await assertOrganizer(conn, tournamentId, user);
    const res = await conn.q(
      `UPDATE Tournaments SET status = 'cancelled' WHERE tournament_id = ? AND status = 'registration'`,
      [tournamentId],
    );
    if (res.affectedRows !== 1) throw new ValidationError('Only a tournament that has not started can be cancelled');
  });
}

// ---------------------------------------------------------------------------
// Start: seed by Elo and generate the bracket
// ---------------------------------------------------------------------------

async function insertRound(conn, tournamentId, round, status) {
  await conn.q(
    `INSERT INTO TournamentRounds (tournament_id, round_number, status, started_at)
     VALUES (?, ?, ?, IF(? = 'in_progress', UTC_TIMESTAMP(), NULL))`,
    [tournamentId, round, status, status],
  );
}

async function insertSeries(conn, tournamentId, round, pos, p1, p2, next) {
  const bye = (p1 && !p2) || (!p1 && p2);
  const status = p1 && p2 ? 'ready' : 'pending';
  const res = await conn.q(
    `INSERT INTO TournamentSeries (tournament_id, round_number, bracket_pos, player1_id, player2_id,
                                   status, next_series_id, next_slot)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
    [tournamentId, round, pos, p1, p2, status, next ? next.id : null, next ? next.slot : null],
  );
  return { id: res.insertId, bye };
}

async function start(tournamentId, user) {
  return db.tx(async (conn) => {
    await assertOrganizer(conn, tournamentId, user);
    const t = await conn.one('SELECT * FROM Tournaments WHERE tournament_id = ? FOR UPDATE', [tournamentId]);
    if (t.status !== 'registration') throw new ValidationError('The tournament has already started');

    // Seed by current Elo; ties: earlier registration first
    const players = await conn.q(
      `SELECT tp.user_id, u.current_rating
         FROM TournamentParticipants tp JOIN Users u ON u.user_id = tp.user_id
        WHERE tp.tournament_id = ? AND tp.status = 'registered'
        ORDER BY u.current_rating DESC, tp.registered_at, tp.user_id
        FOR UPDATE`,
      [tournamentId],
    );
    if (players.length < 2) throw new ValidationError('At least two players are needed');
    for (let i = 0; i < players.length; i++) {
      await conn.q(
        'UPDATE TournamentParticipants SET seed = ?, seed_rating = ? WHERE tournament_id = ? AND user_id = ?',
        [i + 1, players[i].current_rating, tournamentId, players[i].user_id],
      );
    }
    const ids = players.map((p) => p.user_id);
    await conn.q(
      `UPDATE Tournaments SET status = 'in_progress', started_at = UTC_TIMESTAMP() WHERE tournament_id = ?`,
      [tournamentId],
    );

    if (t.format === 'single_elimination') {
      const plan = bracket.singleElimination(ids);
      for (let r = 1; r <= plan.rounds; r++) await insertRound(conn, tournamentId, r, r === 1 ? 'in_progress' : 'pending');
      // insert from the final backwards so next_series_id exists
      const idOf = new Map();
      const byes = [];
      for (const s of plan.series.slice().reverse()) {
        const next = s.nextRound ? { id: idOf.get(`${s.nextRound}:${s.nextPos}`), slot: s.nextSlot } : null;
        const row = await insertSeries(conn, tournamentId, s.round, s.pos, s.p1, s.p2, next);
        idOf.set(`${s.round}:${s.pos}`, row.id);
        if (row.bye) byes.push(row.id);
      }
      for (const seriesId of byes) {
        const s = await conn.one('SELECT player1_id, player2_id FROM TournamentSeries WHERE series_id = ?', [seriesId]);
        await completeSeries(conn, seriesId, s.player1_id || s.player2_id);
      }
    } else if (t.format === 'round_robin') {
      const rounds = bracket.roundRobin(ids);
      for (let r = 0; r < rounds.length; r++) {
        await insertRound(conn, tournamentId, r + 1, 'in_progress');
        let pos = 1;
        for (const [a, b] of rounds[r]) await insertSeries(conn, tournamentId, r + 1, pos++, a, b, null);
      }
    } else {
      const { pairs, bye } = bracket.swissFirstRound(ids);
      await createSwissRound(conn, tournamentId, 1, pairs, bye);
    }
    await checkRound(conn, tournamentId);
  });
}

async function createSwissRound(conn, tournamentId, round, pairs, bye) {
  await insertRound(conn, tournamentId, round, 'in_progress');
  let pos = 1;
  for (const [a, b] of pairs) await insertSeries(conn, tournamentId, round, pos++, a, b, null);
  if (bye) {
    const row = await insertSeries(conn, tournamentId, round, pos, bye, null, null);
    await completeSeries(conn, row.id, bye);
  }
}

// ---------------------------------------------------------------------------
// Results: games -> series -> rounds -> tournament
// ---------------------------------------------------------------------------

/** Set the winner of a series and move them to the next series, if any. */
async function completeSeries(conn, seriesId, winnerId) {
  const s = await conn.one('SELECT * FROM TournamentSeries WHERE series_id = ? FOR UPDATE', [seriesId]);
  await conn.q(
    `UPDATE TournamentSeries SET winner_id = ?, status = 'completed', completed_at = UTC_TIMESTAMP()
      WHERE series_id = ?`,
    [winnerId, seriesId],
  );
  if (s.next_series_id) {
    const col = s.next_slot === 1 ? 'player1_id' : 'player2_id';
    await conn.q(`UPDATE TournamentSeries SET ${col} = ? WHERE series_id = ?`, [winnerId, s.next_series_id]);
    const next = await conn.one('SELECT * FROM TournamentSeries WHERE series_id = ? FOR UPDATE', [s.next_series_id]);
    if (next.player1_id && next.player2_id) {
      await conn.q(`UPDATE TournamentSeries SET status = 'ready' WHERE series_id = ?`, [next.series_id]);
    }
  }
}

/** Called in the same transaction right after a tournament game is confirmed. */
async function afterGame(conn, seriesId) {
  const s = await conn.one(
    `SELECT ts.*, t.best_of FROM TournamentSeries ts JOIN Tournaments t ON t.tournament_id = ts.tournament_id
      WHERE ts.series_id = ? FOR UPDATE`,
    [seriesId],
  );
  if (s.status === 'completed') return;
  const score = await conn.one('SELECT p1_games, p2_games FROM v_series_score WHERE series_id = ?', [seriesId]);
  const need = Math.ceil(s.best_of / 2);
  let winner = null;
  if (score.p1_games >= need) winner = s.player1_id;
  else if (score.p2_games >= need) winner = s.player2_id;
  if (!winner) return;
  await completeSeries(conn, seriesId, winner);
  await checkRound(conn, s.tournament_id);
}

/** Close finished rounds; open/generate the next one; finish the tournament. */
async function checkRound(conn, tournamentId) {
  const t = await conn.one('SELECT * FROM Tournaments WHERE tournament_id = ? FOR UPDATE', [tournamentId]);
  const rounds = await conn.q(
    `SELECT r.round_number, r.status,
            COUNT(ts.series_id) AS total, COALESCE(SUM(ts.status = 'completed'), 0) AS done
       FROM TournamentRounds r
       LEFT JOIN TournamentSeries ts ON ts.tournament_id = r.tournament_id AND ts.round_number = r.round_number
      WHERE r.tournament_id = ?
      GROUP BY r.round_number, r.status
      ORDER BY r.round_number`,
    [tournamentId],
  );
  for (const r of rounds) {
    if (r.status !== 'completed' && r.total > 0 && Number(r.done) === r.total) {
      await conn.q(
        `UPDATE TournamentRounds SET status = 'completed', completed_at = UTC_TIMESTAMP()
          WHERE tournament_id = ? AND round_number = ?`,
        [tournamentId, r.round_number],
      );
      r.status = 'completed';
      const nextRound = rounds.find((x) => x.round_number === r.round_number + 1);
      if (nextRound && nextRound.status === 'pending') {
        await conn.q(
          `UPDATE TournamentRounds SET status = 'in_progress', started_at = UTC_TIMESTAMP()
            WHERE tournament_id = ? AND round_number = ?`,
          [tournamentId, nextRound.round_number],
        );
        nextRound.status = 'in_progress';
      }
    }
  }
  const allDone = rounds.every((r) => r.status === 'completed');
  if (!allDone) return;

  const last = rounds[rounds.length - 1].round_number;
  if (t.format === 'swiss' && last < t.swiss_rounds) {
    await nextSwissRound(conn, tournamentId, last + 1);
    return;
  }
  await finish(conn, t);
}

async function playedPairs(conn, tournamentId) {
  const rows = await conn.q(
    `SELECT player1_id, player2_id FROM TournamentSeries
      WHERE tournament_id = ? AND player1_id IS NOT NULL AND player2_id IS NOT NULL`,
    [tournamentId],
  );
  return new Set(rows.map((r) => (r.player1_id < r.player2_id
    ? `${r.player1_id}-${r.player2_id}` : `${r.player2_id}-${r.player1_id}`)));
}

async function nextSwissRound(conn, tournamentId, round) {
  const rows = await standingsRows(conn, tournamentId);
  const active = rows.filter((r) => r.status === 'registered');
  if (active.length < 2) {
    const t = await conn.one('SELECT * FROM Tournaments WHERE tournament_id = ?', [tournamentId]);
    return finish(conn, t);
  }
  const { pairs, bye } = bracket.swissPairing(
    active.map((r) => ({ id: r.user_id, points: Number(r.series_won), seed: r.seed, hadBye: Number(r.byes) > 0 })),
    await playedPairs(conn, tournamentId),
  );
  await createSwissRound(conn, tournamentId, round, pairs, bye);
  await checkRound(conn, tournamentId);
}

/** Standings with Buchholz (sum of opponents' series wins) for Swiss / RR. */
async function standingsRows(q, tournamentId) {
  const run = q.q ? (sql, p) => q.q(sql, p) : (sql, p) => db.query(sql, p);
  const rows = await run('SELECT * FROM v_tournament_standings WHERE tournament_id = ?', [tournamentId]);
  const series = await run(
    `SELECT player1_id, player2_id FROM TournamentSeries WHERE tournament_id = ? AND status = 'completed'`,
    [tournamentId],
  );
  const points = new Map(rows.map((r) => [r.user_id, Number(r.series_won)]));
  for (const r of rows) {
    let b = 0;
    for (const s of series) {
      if (s.player1_id === r.user_id && s.player2_id) b += points.get(s.player2_id) || 0;
      if (s.player2_id === r.user_id && s.player1_id) b += points.get(s.player1_id) || 0;
    }
    r.buchholz = b;
    r.game_diff = Number(r.games_won) - Number(r.games_lost);
  }
  rows.sort((a, b) => (a.final_place || 999) - (b.final_place || 999)
    || Number(b.series_won) - Number(a.series_won)
    || b.buchholz - a.buchholz
    || b.game_diff - a.game_diff
    || (a.seed || 999) - (b.seed || 999));
  return rows;
}

async function finish(conn, t) {
  if (t.format === 'single_elimination') {
    const rounds = await conn.one('SELECT MAX(round_number) AS r FROM TournamentRounds WHERE tournament_id = ?', [t.tournament_id]);
    const series = await conn.q(
      `SELECT round_number, player1_id, player2_id, winner_id FROM TournamentSeries
        WHERE tournament_id = ? AND status = 'completed'`,
      [t.tournament_id],
    );
    for (const s of series) {
      const loser = s.winner_id === s.player1_id ? s.player2_id : s.player1_id;
      if (loser) {
        await conn.q('UPDATE TournamentParticipants SET final_place = ? WHERE tournament_id = ? AND user_id = ?',
          [bracket.eliminationPlace(s.round_number, rounds.r), t.tournament_id, loser]);
      }
      if (s.round_number === rounds.r) {
        await conn.q('UPDATE TournamentParticipants SET final_place = 1 WHERE tournament_id = ? AND user_id = ?',
          [t.tournament_id, s.winner_id]);
      }
    }
  } else {
    const rows = await standingsRows(conn, t.tournament_id);
    let place = 1;
    for (const r of rows.filter((x) => x.status === 'registered')) {
      await conn.q('UPDATE TournamentParticipants SET final_place = ? WHERE tournament_id = ? AND user_id = ?',
        [place++, t.tournament_id, r.user_id]);
    }
  }
  await conn.q(
    `UPDATE Tournaments SET status = 'completed', ended_at = GREATEST(UTC_TIMESTAMP(), started_at)
      WHERE tournament_id = ?`,
    [t.tournament_id],
  );
}

/**
 * Report one game of a series. An organizer's report is confirmed at once;
 * a player's report waits for the opponent (or an organizer).
 */
async function reportGame(seriesId, user, { winnerId, crowns1, crowns2, submissionKey }) {
  const c1 = matches.crowns(crowns1);
  const c2 = matches.crowns(crowns2);
  const existing = submissionKey
    ? await db.one('SELECT match_id FROM Matches WHERE submission_key = ?', [submissionKey]) : null;
  if (existing) return existing.match_id;

  return db.tx(async (conn) => {
    const s = await conn.one(
      `SELECT ts.*, t.level_cap, t.deck_lock, t.status AS t_status
         FROM TournamentSeries ts JOIN Tournaments t ON t.tournament_id = ts.tournament_id
        WHERE ts.series_id = ? FOR UPDATE`,
      [seriesId],
    );
    if (!s) throw new ValidationError('Series not found');
    if (s.t_status !== 'in_progress') throw new ValidationError('The tournament is not running');
    if (s.status !== 'ready') throw new ValidationError('This series is not open for games');
    const organizer = await isOrganizer(conn, s.tournament_id, user);
    const isPlayer = [s.player1_id, s.player2_id].includes(user.user_id);
    if (!organizer && !isPlayer) throw new ValidationError('Only the players or an organizer can report');
    winnerId = Number(winnerId);
    if (![s.player1_id, s.player2_id].includes(winnerId)) throw new ValidationError('Choose the winner');
    const winnerPos = winnerId === s.player1_id ? 1 : 2;
    if ((winnerPos === 1 && c1 < c2) || (winnerPos === 2 && c2 < c1)) {
      throw new ValidationError('The winner cannot have fewer crowns');
    }
    const gameNo = (await conn.one('SELECT COALESCE(MAX(game_no), 0) + 1 AS n FROM Matches WHERE series_id = ?', [seriesId])).n;
    const res = await conn.q(
      `INSERT INTO Matches (submission_key, series_id, game_no, played_at, winner_position, reported_by)
       VALUES (?, ?, ?, UTC_TIMESTAMP(), ?, ?)`,
      [submissionKey && /^[0-9a-f-]{36}$/i.test(submissionKey) ? submissionKey : matches.newKey(),
        seriesId, gameNo, winnerPos, user.user_id],
    );
    const matchId = res.insertId;
    await conn.q('INSERT INTO MatchPlayers (match_id, position, user_id, crowns) VALUES (?, 1, ?, ?), (?, 2, ?, ?)',
      [matchId, s.player1_id, c1, matchId, s.player2_id, c2]);

    if (s.deck_lock) {
      for (const pid of [s.player1_id, s.player2_id]) {
        const cards = await conn.q(
          'SELECT card_id FROM TournamentDeckCards WHERE tournament_id = ? AND user_id = ? ORDER BY slot',
          [s.tournament_id, pid],
        );
        if (cards.length === 8) {
          await matches.snapshotDeck(conn, matchId, pid, cards.map((c) => c.card_id), s.level_cap);
        }
      }
    }
    // organizer who is not playing: confirmed immediately
    if (organizer && !isPlayer) {
      await conn.q('CALL sp_rate_match(?, ?)', [matchId, user.user_id]);
      await afterGame(conn, seriesId);
    }
    return matchId;
  });
}

/** Organizer awards a series without games (no-show / withdrawal). Not rated. */
async function walkover(seriesId, user, winnerId) {
  return db.tx(async (conn) => {
    const s = await conn.one('SELECT * FROM TournamentSeries WHERE series_id = ? FOR UPDATE', [seriesId]);
    if (!s) throw new ValidationError('Series not found');
    await assertOrganizer(conn, s.tournament_id, user);
    if (s.status !== 'ready') throw new ValidationError('Only an open series can be awarded');
    const open = await conn.one(
      `SELECT COUNT(*) AS n FROM Matches WHERE series_id = ? AND status IN ('pending','disputed')`, [seriesId]);
    if (open.n > 0) throw new ValidationError('Resolve the open game of this series first');
    winnerId = Number(winnerId);
    if (![s.player1_id, s.player2_id].includes(winnerId)) throw new ValidationError('Choose the winner');
    await completeSeries(conn, seriesId, winnerId);
    await checkRound(conn, s.tournament_id);
  });
}

// ---------------------------------------------------------------------------
// Read models
// ---------------------------------------------------------------------------

async function list({ status, communityId } = {}) {
  const where = [];
  const params = [];
  if (status) { where.push('t.status IN (?)'); params.push(Array.isArray(status) ? status : [status]); }
  if (communityId) { where.push('t.community_id = ?'); params.push(communityId); }
  return db.query(
    `SELECT t.tournament_id, t.name, t.format, t.best_of, t.status, t.starts_at, t.max_players, t.ended_at,
            c.name AS community_name, c.slug AS community_slug, v.name AS venue_name, v.city AS venue_city,
            (SELECT COUNT(*) FROM TournamentParticipants tp
              WHERE tp.tournament_id = t.tournament_id AND tp.status <> 'dropped') AS players,
            (SELECT u.username FROM TournamentParticipants tp JOIN Users u ON u.user_id = tp.user_id
              WHERE tp.tournament_id = t.tournament_id AND tp.final_place = 1 LIMIT 1) AS champion
       FROM Tournaments t
       JOIN Communities c ON c.community_id = t.community_id
       LEFT JOIN Venues v ON v.venue_id = t.venue_id
      ${where.length ? 'WHERE ' + where.join(' AND ') : ''}
      ORDER BY FIELD(t.status, 'in_progress', 'registration', 'completed', 'cancelled'), t.starts_at DESC`,
    params,
  );
}

async function get(tournamentId) {
  const t = await db.one(
    `SELECT t.*, c.name AS community_name, c.slug AS community_slug, v.name AS venue_name,
            v.address AS venue_address, v.city AS venue_city, u.username AS creator
       FROM Tournaments t
       JOIN Communities c ON c.community_id = t.community_id
       JOIN Users u ON u.user_id = t.created_by
       LEFT JOIN Venues v ON v.venue_id = t.venue_id
      WHERE t.tournament_id = ?`,
    [tournamentId],
  );
  if (!t) return null;
  t.participants = await db.query(
    `SELECT tp.user_id, u.username, u.current_rating, tp.seed, tp.seed_rating, tp.status, tp.final_place
       FROM TournamentParticipants tp JOIN Users u ON u.user_id = tp.user_id
      WHERE tp.tournament_id = ? AND tp.status <> 'dropped'
      ORDER BY COALESCE(tp.final_place, 999), COALESCE(tp.seed, 999), u.current_rating DESC`,
    [tournamentId],
  );
  t.rounds = await db.query(
    'SELECT * FROM TournamentRounds WHERE tournament_id = ? ORDER BY round_number', [tournamentId]);
  t.series = await db.query(
    `SELECT ss.*, u1.username AS p1_name, u2.username AS p2_name,
            tp1.seed AS p1_seed, tp2.seed AS p2_seed
       FROM v_series_score ss
       LEFT JOIN Users u1 ON u1.user_id = ss.player1_id
       LEFT JOIN Users u2 ON u2.user_id = ss.player2_id
       LEFT JOIN TournamentParticipants tp1 ON tp1.tournament_id = ss.tournament_id AND tp1.user_id = ss.player1_id
       LEFT JOIN TournamentParticipants tp2 ON tp2.tournament_id = ss.tournament_id AND tp2.user_id = ss.player2_id
      WHERE ss.tournament_id = ?
      ORDER BY ss.round_number, ss.bracket_pos`,
    [tournamentId],
  );
  t.standings = t.format === 'single_elimination' ? null : await standingsRows(db, tournamentId);
  return t;
}

async function getSeries(seriesId) {
  const s = await db.one(
    `SELECT ss.*, u1.username AS p1_name, u2.username AS p2_name, u1.current_rating AS p1_rating,
            u2.current_rating AS p2_rating, t.name AS tournament_name, t.best_of, t.format, t.status AS t_status,
            t.deck_lock, t.level_cap
       FROM v_series_score ss
       JOIN Tournaments t ON t.tournament_id = ss.tournament_id
       LEFT JOIN Users u1 ON u1.user_id = ss.player1_id
       LEFT JOIN Users u2 ON u2.user_id = ss.player2_id
      WHERE ss.series_id = ?`,
    [seriesId],
  );
  if (!s) return null;
  s.games = await db.query(
    `SELECT m.match_id, m.game_no, m.status, m.winner_position, m.played_at, m.reported_by,
            p1.crowns AS c1, p2.crowns AS c2, m.dispute_reason, m.void_reason
       FROM Matches m
       JOIN MatchPlayers p1 ON p1.match_id = m.match_id AND p1.position = 1
       JOIN MatchPlayers p2 ON p2.match_id = m.match_id AND p2.position = 2
      WHERE m.series_id = ? ORDER BY m.game_no`,
    [seriesId],
  );
  return s;
}

module.exports = {
  FORMATS, isOrganizer, create, register, withdraw, cancel, start, afterGame, reportGame, walkover,
  list, get, getSeries, standingsRows,
};
