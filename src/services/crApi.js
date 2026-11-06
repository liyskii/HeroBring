'use strict';
// Clash Royale API importer. Every call is logged in ApiSyncRuns.
//   cards     GET /cards                    -> Cards (+ first CardVersion)
//   player    GET /players/{tag}            -> PlayerCards (levels)
//   battlelog GET /players/{tag}/battlelog  -> Matches (only battles between two registered players)
const crypto = require('crypto');
const config = require('../config');
const db = require('../db');

class ApiError extends Error {
  constructor(status, message) {
    super(message);
    this.httpStatus = status;
  }
}

function encodeTag(tag) {
  return encodeURIComponent(tag.startsWith('#') ? tag : '#' + tag);
}

async function call(path) {
  if (!config.crApi.token) throw new ApiError(null, 'CR_API_TOKEN is not set in .env');
  const res = await fetch(config.crApi.base + path, {
    headers: { Authorization: `Bearer ${config.crApi.token}`, Accept: 'application/json' },
  });
  const body = await res.json().catch(() => ({}));
  if (!res.ok) {
    // 403 accessDenied.invalidIp is the usual one: the key is bound to an IP
    throw new ApiError(res.status, body.reason ? `${body.reason}: ${body.message || ''}`.trim() : `HTTP ${res.status}`);
  }
  return { status: res.status, body };
}

async function startRun(type, targetUserId, requestedBy) {
  const r = await db.query(
    'INSERT INTO ApiSyncRuns (sync_type, target_user_id, requested_by) VALUES (?, ?, ?)',
    [type, targetUserId, requestedBy],
  );
  return r.insertId;
}

async function finishRun(syncId, { status, httpStatus, seen = 0, imported = 0, error = null }) {
  await db.query(
    `UPDATE ApiSyncRuns SET status = ?, http_status = ?, items_seen = ?, items_imported = ?,
            error_message = ?, finished_at = UTC_TIMESTAMP() WHERE sync_id = ?`,
    [status, httpStatus, seen, imported, error ? String(error).slice(0, 500) : null, syncId],
  );
}

async function logged(type, targetUserId, requestedBy, work) {
  const syncId = await startRun(type, targetUserId, requestedBy);
  try {
    const result = await work(syncId);
    await finishRun(syncId, { status: 'success', httpStatus: 200, ...result });
    return { syncId, ...result };
  } catch (err) {
    await finishRun(syncId, { status: 'failed', httpStatus: err.httpStatus || null, error: err.message });
    throw err;
  }
}

function cardType(apiId) {
  if (apiId >= 28000000) return 'spell';
  if (apiId >= 27000000) return 'building';
  return 'troop';
}

/** Import the card list. New cards get version 1 in the given patch. */
async function syncCards(requestedBy) {
  return logged('cards', null, requestedBy, async () => {
    const { body } = await call('/cards');
    const items = body.items || [];
    let imported = 0;
    await db.tx(async (conn) => {
      let patch = await conn.one('SELECT patch_id FROM BalancePatches ORDER BY published_at DESC LIMIT 1');
      if (!patch) {
        const admin = await conn.one(`SELECT user_id FROM Users WHERE role = 'admin' ORDER BY user_id LIMIT 1`);
        if (!admin) throw new Error('Create an admin user first');
        const r = await conn.q(
          `INSERT INTO BalancePatches (name, published_at, published_by, notes)
           VALUES ('API import', UTC_TIMESTAMP(), ?, 'Created by the card importer')`,
          [admin.user_id],
        );
        patch = { patch_id: r.insertId };
      }
      for (const it of items) {
        const rarity = String(it.rarity || '').toLowerCase();
        const res = await conn.q(
          `INSERT INTO Cards (api_card_id, name, rarity, card_type, max_evolution_level, icon_url)
           VALUES (?, ?, ?, ?, ?, ?)
           ON DUPLICATE KEY UPDATE api_card_id = VALUES(api_card_id), rarity = VALUES(rarity),
                                   max_evolution_level = VALUES(max_evolution_level), icon_url = VALUES(icon_url)`,
          [it.id, it.name, rarity, cardType(it.id), it.maxEvolutionLevel || null,
            it.iconUrls ? it.iconUrls.medium : null],
        );
        const card = await conn.one('SELECT card_id FROM Cards WHERE api_card_id = ?', [it.id]);
        const hasVersion = await conn.one('SELECT 1 AS ok FROM CardVersions WHERE card_id = ? LIMIT 1', [card.card_id]);
        if (!hasVersion) {
          await conn.q(
            'INSERT INTO CardVersions (card_id, patch_id, version_no, resource_cost) VALUES (?, ?, 1, ?)',
            [card.card_id, patch.patch_id, it.elixirCost || null],
          );
        }
        if (res.affectedRows > 0) imported++;
      }
    });
    return { seen: items.length, imported };
  });
}

/** Import a player's card levels. */
async function syncPlayer(userId, requestedBy) {
  const u = await db.one('SELECT game_tag FROM Users WHERE user_id = ?', [userId]);
  if (!u || !u.game_tag) throw new Error('This player has no game tag');
  return logged('player', userId, requestedBy, async (syncId) => {
    const { body } = await call('/players/' + encodeTag(u.game_tag));
    const cards = body.cards || [];
    let imported = 0;
    await db.tx(async (conn) => {
      for (const c of cards) {
        const card = await conn.one(
          `SELECT c.card_id, r.display_start_level FROM Cards c JOIN Rarities r ON r.rarity = c.rarity
            WHERE c.api_card_id = ?`, [c.id]);
        if (!card) continue;
        const level = Math.min(16, c.level + card.display_start_level - 1);
        await conn.q(
          `INSERT INTO PlayerCards (user_id, card_id, level, evolution_level, last_sync_id) VALUES (?, ?, ?, ?, ?)
           ON DUPLICATE KEY UPDATE level = GREATEST(level, VALUES(level)),
                                   evolution_level = GREATEST(evolution_level, VALUES(evolution_level)),
                                   last_sync_id = VALUES(last_sync_id)`,
          [userId, card.card_id, level, c.evolutionLevel || 0, syncId],
        );
        imported++;
      }
    });
    return { seen: cards.length, imported };
  });
}

/** battleTime "20261106T153000.000Z" -> Date */
function parseBattleTime(s) {
  const m = /^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})/.exec(s);
  return m ? new Date(Date.UTC(+m[1], +m[2] - 1, +m[3], +m[4], +m[5], +m[6])) : null;
}

function battleKey(time, tagA, tagB) {
  const [a, b] = [tagA, tagB].sort();
  return crypto.createHash('sha256').update(`${time}|${a}|${b}`).digest('hex');
}

/**
 * Import 1v1 battles from a player's battlelog where the opponent is also a
 * registered user. Imported battles are confirmed (rated) automatically.
 * The battlelog keeps only ~25 battles: import on the day of the meetup.
 */
async function syncBattlelog(userId, requestedBy) {
  const u = await db.one('SELECT user_id, game_tag FROM Users WHERE user_id = ?', [userId]);
  if (!u || !u.game_tag) throw new Error('This player has no game tag');
  return logged('battlelog', userId, requestedBy, async (syncId) => {
    const { body } = await call('/players/' + encodeTag(u.game_tag) + '/battlelog');
    const battles = Array.isArray(body) ? body : [];
    let imported = 0;
    for (const b of battles) {
      if (!b.team || !b.opponent || b.team.length !== 1 || b.opponent.length !== 1) continue;
      const me = b.team[0];
      const op = b.opponent[0];
      const opp = await db.one('SELECT user_id FROM Users WHERE game_tag = ? AND is_active', [op.tag]);
      if (!opp) continue;
      const key = battleKey(b.battleTime, me.tag, op.tag);
      const exists = await db.one('SELECT 1 AS ok FROM Matches WHERE external_battle_key = ?', [key]);
      if (exists) continue;
      const when = parseBattleTime(b.battleTime);
      const winnerPos = me.crowns > op.crowns ? 1 : op.crowns > me.crowns ? 2 : null;
      try {
        await db.tx(async (conn) => {
          if (b.gameMode && b.gameMode.id) {
            await conn.q('INSERT IGNORE INTO GameModes (game_mode_id, name) VALUES (?, ?)', [b.gameMode.id, b.gameMode.name]);
          }
          const r = await conn.q(
            `INSERT INTO Matches (submission_key, source, sync_id, external_battle_key, game_mode_id,
                                  played_at, winner_position)
             VALUES (UUID(), 'api', ?, ?, ?, ?, ?)`,
            [syncId, key, b.gameMode ? b.gameMode.id : null, when, winnerPos],
          );
          const matchId = r.insertId;
          await conn.q('INSERT INTO MatchPlayers (match_id, position, user_id, crowns) VALUES (?, 1, ?, ?), (?, 2, ?, ?)',
            [matchId, u.user_id, Math.min(3, me.crowns), matchId, opp.user_id, Math.min(3, op.crowns)]);
          for (const [pid, side] of [[u.user_id, me], [opp.user_id, op]]) {
            const cards = side.cards || [];
            if (cards.length !== 8) continue;
            const rows = [];
            for (let i = 0; i < 8; i++) {
              const c = cards[i];
              const v = await conn.one(
                `SELECT v.card_version_id, r.display_start_level FROM v_card_current v
                   JOIN Rarities r ON r.rarity = v.rarity WHERE v.api_card_id = ?`, [c.id]);
              if (!v) { rows.length = 0; break; }
              rows.push([matchId, pid, i + 1, v.card_version_id,
                Math.min(16, c.level + v.display_start_level - 1), c.evolutionLevel || 0]);
            }
            if (rows.length === 8) {
              await conn.q(
                'INSERT INTO MatchCards (match_id, user_id, slot, card_version_id, level_at_match, evolution_level) VALUES ?',
                [rows],
              );
            }
          }
          await conn.q('CALL sp_rate_match(?, NULL)', [matchId]);
        });
        imported++;
      } catch (err) {
        if (err.code !== 'ER_DUP_ENTRY') throw err; // imported concurrently from the other side
      }
    }
    return { seen: battles.length, imported };
  });
}

module.exports = { syncCards, syncPlayer, syncBattlelog, battleKey, parseBattleTime, ApiError };
