'use strict';
const mysql = require('mysql2/promise');
const config = require('./config');

const pool = mysql.createPool({
  ...config.db,
  connectionLimit: 10,
  timezone: 'Z',          // DATETIME values are UTC
  dateStrings: false,
  decimalNumbers: true,
  supportBigNumbers: true,
});

// Every connection works in UTC, like the Clash Royale API.
pool.on('connection', (conn) => {
  conn.query("SET time_zone = '+00:00'");
});

// Seed scripts can move the database clock back in time (SET TIMESTAMP),
// so generated history has realistic dates. The web server never does this.
let fakeNow = null;
function setClock(date) { fakeNow = date ? new Date(date) : null; }
function now() { return fakeNow ? new Date(fakeNow) : new Date(); }
async function applyClock(conn) {
  if (fakeNow) await conn.query('SET TIMESTAMP = ?', [fakeNow.getTime() / 1000]);
}

async function query(sql, params) {
  if (fakeNow) {
    const conn = await pool.getConnection();
    try {
      await applyClock(conn);
      const [rows] = await conn.query(sql, params);
      return rows;
    } finally {
      await conn.query('SET TIMESTAMP = DEFAULT');
      conn.release();
    }
  }
  const [rows] = await pool.query(sql, params);
  return rows;
}

async function one(sql, params) {
  const rows = await query(sql, params);
  return rows[0] || null;
}

/**
 * Run fn(conn) inside one transaction. Commits on success, rolls back on any
 * error and rethrows it. fn receives a connection with q()/one() helpers.
 */
async function tx(fn) {
  const conn = await pool.getConnection();
  const wrapped = {
    raw: conn,
    async q(sql, params) {
      const [rows] = await conn.query(sql, params);
      return rows;
    },
    async one(sql, params) {
      const [rows] = await conn.query(sql, params);
      return rows[0] || null;
    },
  };
  try {
    await applyClock(conn);
    await conn.beginTransaction();
    const result = await fn(wrapped);
    await conn.commit();
    return result;
  } catch (err) {
    try { await conn.rollback(); } catch (_) { /* connection may be gone */ }
    throw err;
  } finally {
    if (fakeNow) await conn.query('SET TIMESTAMP = DEFAULT').catch(() => {});
    conn.release();
  }
}

/** Error raised by a SIGNAL in a trigger/procedure -> user-facing message. */
function isRuleError(err) {
  return err && (err.sqlState === '45000' || err.code === 'ER_SIGNAL_EXCEPTION');
}

module.exports = { pool, query, one, tx, isRuleError, setClock, now };
