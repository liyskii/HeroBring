'use strict';
// Drops and recreates the herobring database from database/schema.sql.
const fs = require('fs');
const path = require('path');
const mysql = require('mysql2/promise');
const config = require('../src/config');
const { splitSql } = require('../src/lib/sqlRunner');

async function main() {
  const file = path.join(__dirname, '..', 'database', 'schema.sql');
  let sql = fs.readFileSync(file, 'utf8');
  if (config.db.database !== 'herobring') {
    sql = sql.replace(/\bherobring\b(?=;|\s+CHARACTER)/g, config.db.database);
  }
  const statements = splitSql(sql);
  const { database, ...server } = config.db;
  const conn = await mysql.createConnection({ ...server });
  try {
    for (const stmt of statements) {
      try {
        await conn.query(stmt);
      } catch (err) {
        console.error('Failed statement:\n' + stmt.slice(0, 400));
        throw err;
      }
    }
    console.log(`Schema loaded: ${statements.length} statements -> database "${database}"`);
  } finally {
    await conn.end();
  }
}

main().catch((err) => {
  console.error(err.message);
  process.exit(1);
});
