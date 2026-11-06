'use strict';
// Runs against the database from .env after `npm run db:reset`.
// Skipped automatically when MySQL is not reachable.
const test = require('node:test');
const assert = require('node:assert');
const db = require('../src/db');

test('database rules', async (t) => {
  try {
    await db.query('SELECT 1 FROM Users LIMIT 1');
  } catch (err) {
    t.skip('database not available: ' + err.message);
    return;
  }

  await t.test('rating ledger is consistent', async () => {
    assert.deepStrictEqual(await db.query('SELECT * FROM v_rating_consistency'), []);
    assert.deepStrictEqual(await db.query('SELECT * FROM v_rating_chain_breaks'), []);
  });

  await t.test('matches cannot be deleted, rating events cannot be edited', async () => {
    await assert.rejects(db.query('DELETE FROM Matches WHERE match_id = 1'), /never deleted/);
    await assert.rejects(db.query('UPDATE RatingEvents SET rating_after = 2000 WHERE rating_event_id = 1'), /immutable/);
  });

  await t.test('a reporter cannot confirm their own game', async () => {
    const m = await db.one(`SELECT match_id, reported_by FROM Matches WHERE status = 'pending' AND series_id IS NULL LIMIT 1`);
    await assert.rejects(db.query('CALL sp_confirm_match(?, ?)', [m.match_id, m.reported_by]), /opponent, an organizer or an admin/);
  });

  await t.test('a valid deck needs exactly 8 cards', async () => {
    const d = await db.one(`SELECT deck_id FROM Decks WHERE status = 'draft' LIMIT 1`);
    await assert.rejects(db.query(`UPDATE Decks SET status = 'valid' WHERE deck_id = ?`, [d.deck_id]), /exactly 8 cards/);
  });

  await t.test('void reverses the Elo change exactly', async () => {
    const m = await db.one(`SELECT match_id FROM Matches WHERE status = 'confirmed' AND series_id IS NULL ORDER BY match_id DESC LIMIT 1`);
    const admin = await db.one(`SELECT user_id FROM Users WHERE role = 'admin' LIMIT 1`);
    const before = await db.query(
      'SELECT u.user_id, u.current_rating, re.delta FROM MatchPlayers mp JOIN Users u ON u.user_id = mp.user_id JOIN RatingEvents re ON re.match_id = mp.match_id AND re.user_id = mp.user_id AND re.kind = \'match\' WHERE mp.match_id = ?',
      [m.match_id]);
    await db.query('CALL sp_void_match(?, ?, ?)', [m.match_id, admin.user_id, 'integration test']);
    for (const b of before) {
      const u = await db.one('SELECT current_rating FROM Users WHERE user_id = ?', [b.user_id]);
      assert.strictEqual(u.current_rating, b.current_rating - b.delta);
    }
    assert.deepStrictEqual(await db.query('SELECT * FROM v_rating_consistency'), []);
  });

  await db.pool.end();
});
