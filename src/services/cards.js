'use strict';
const db = require('../db');
const { ValidationError } = require('./auth');

async function catalog({ rarity, type } = {}) {
  const where = [`v.status = 'active'`];
  const params = [];
  if (rarity) { where.push('v.rarity = ?'); params.push(rarity); }
  if (type) { where.push('v.card_type = ?'); params.push(type); }
  return db.query(
    `SELECT v.*, r.sort_order,
            COALESCE(w.appearances, 0) AS appearances, w.win_rate
       FROM v_card_current v
       JOIN Rarities r ON r.rarity = v.rarity
       LEFT JOIN (SELECT card_id, SUM(appearances) AS appearances,
                         ROUND(SUM(wins) / SUM(appearances), 3) AS win_rate
                    FROM v_card_version_winrate GROUP BY card_id) w ON w.card_id = v.card_id
      WHERE ${where.join(' AND ')}
      ORDER BY r.sort_order, v.resource_cost IS NULL, v.resource_cost, v.name`,
    params,
  );
}

async function collection(userId) {
  return db.query(
    `SELECT v.card_id, v.name, v.rarity, v.card_type, v.resource_cost, r.display_start_level,
            r.display_start_level + r.api_max_level - 1 AS max_level,
            pc.level, pc.user_id IS NOT NULL AS owned
       FROM v_card_current v
       JOIN Rarities r ON r.rarity = v.rarity
       LEFT JOIN PlayerCards pc ON pc.card_id = v.card_id AND pc.user_id = ?
      WHERE v.status = 'active'
      ORDER BY r.sort_order, v.resource_cost IS NULL, v.resource_cost, v.name`,
    [userId],
  );
}

/** body: { owned: [card_id...], level_<id>: n } */
async function saveCollection(userId, body) {
  const owned = [].concat(body.owned || []).map(Number).filter(Boolean);
  return db.tx(async (conn) => {
    const ranges = await conn.q(
      `SELECT c.card_id, r.display_start_level AS lo, r.display_start_level + r.api_max_level - 1 AS hi
         FROM Cards c JOIN Rarities r ON r.rarity = c.rarity`,
    );
    const range = new Map(ranges.map((x) => [x.card_id, x]));
    for (const cardId of owned) {
      const rg = range.get(cardId);
      if (!rg) continue;
      const level = Math.max(rg.lo, Math.min(rg.hi, Number(body['level_' + cardId]) || rg.lo));
      // levels never go down (trigger); GREATEST keeps the higher value
      await conn.q(
        `INSERT INTO PlayerCards (user_id, card_id, level) VALUES (?, ?, ?)
         ON DUPLICATE KEY UPDATE level = GREATEST(level, VALUES(level))`,
        [userId, cardId, level],
      );
    }
    return owned.length;
  });
}

async function decks(userId) {
  const rows = await db.query(
    `SELECT d.deck_id, d.name, d.status, d.updated_at,
            COUNT(dc.card_id) AS cards, ROUND(AVG(v.resource_cost), 1) AS avg_elixir,
            GROUP_CONCAT(v.name ORDER BY dc.slot SEPARATOR ', ') AS card_names
       FROM Decks d
       LEFT JOIN DeckCards dc ON dc.deck_id = d.deck_id
       LEFT JOIN v_card_current v ON v.card_id = dc.card_id
      WHERE d.user_id = ?
      GROUP BY d.deck_id, d.name, d.status, d.updated_at
      ORDER BY d.status DESC, d.updated_at DESC`,
    [userId],
  );
  return rows;
}

async function deck(deckId, userId) {
  const d = await db.one('SELECT * FROM Decks WHERE deck_id = ? AND user_id = ?', [deckId, userId]);
  if (!d) return null;
  d.cards = await db.query('SELECT card_id FROM DeckCards WHERE deck_id = ? ORDER BY slot', [deckId]);
  return d;
}

/**
 * Save a deck: replaces its cards (as draft), then tries to mark it valid
 * when lock=true. The database triggers enforce the rules; their messages
 * are shown to the user.
 */
async function saveDeck(userId, { deckId, name, cardIds, lock }) {
  name = String(name || '').trim();
  if (!name) throw new ValidationError('Name the deck');
  const ids = [...new Set([].concat(cardIds || []).map(Number).filter(Boolean))];
  if (ids.length > 8) throw new ValidationError('A deck has at most 8 cards');
  return db.tx(async (conn) => {
    let id = deckId ? Number(deckId) : null;
    if (id) {
      const d = await conn.one('SELECT deck_id FROM Decks WHERE deck_id = ? AND user_id = ? FOR UPDATE', [id, userId]);
      if (!d) throw new ValidationError('Deck not found');
      await conn.q(`UPDATE Decks SET name = ?, status = 'draft' WHERE deck_id = ?`, [name, id]);
      await conn.q('DELETE FROM DeckCards WHERE deck_id = ?', [id]);
    } else {
      try {
        id = (await conn.q('INSERT INTO Decks (user_id, name) VALUES (?, ?)', [userId, name])).insertId;
      } catch (err) {
        if (err.code === 'ER_DUP_ENTRY') throw new ValidationError('You already have a deck with that name');
        throw err;
      }
    }
    if (ids.length) {
      await conn.q('INSERT INTO DeckCards (deck_id, card_id, slot) VALUES ?', [ids.map((c, i) => [id, c, i + 1])]);
    }
    if (lock) await conn.q(`UPDATE Decks SET status = 'valid' WHERE deck_id = ?`, [id]);
    return id;
  });
}

async function deleteDeck(userId, deckId) {
  await db.query('DELETE FROM Decks WHERE deck_id = ? AND user_id = ?', [deckId, userId]);
}

async function validDecks(userId) {
  return db.query(`SELECT deck_id, name FROM Decks WHERE user_id = ? AND status = 'valid' ORDER BY name`, [userId]);
}

async function analytics() {
  const [cards, pairs] = await Promise.all([
    db.query(`SELECT * FROM v_card_version_winrate WHERE appearances >= 3 ORDER BY win_rate DESC, appearances DESC LIMIT 30`),
    db.query(`SELECT *, ROUND(wins / appearances, 3) AS win_rate FROM v_card_pairs
               WHERE appearances >= 3 ORDER BY appearances DESC, wins DESC LIMIT 20`),
  ]);
  return { cards, pairs };
}

module.exports = { catalog, collection, saveCollection, decks, deck, saveDeck, deleteDeck, validDecks, analytics };
