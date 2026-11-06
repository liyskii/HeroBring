'use strict';
// Clash Royale API import from the command line.
//   npm run sync cards
//   npm run sync player <username>
//   npm run sync battlelog <username>
const db = require('../src/db');
const crApi = require('../src/services/crApi');

async function main() {
  const [type, username] = process.argv.slice(2);
  let r;
  if (type === 'cards') {
    r = await crApi.syncCards(null);
  } else if (type === 'player' || type === 'battlelog') {
    const u = await db.one('SELECT user_id FROM Users WHERE username = ?', [username]);
    if (!u) throw new Error(`No user "${username}"`);
    r = type === 'player' ? await crApi.syncPlayer(u.user_id, null) : await crApi.syncBattlelog(u.user_id, null);
  } else {
    console.log('Usage: npm run sync cards | player <username> | battlelog <username>');
    return;
  }
  console.log(`Sync #${r.syncId}: imported ${r.imported} of ${r.seen}`);
}

main()
  .catch((err) => { console.error(err.message); process.exitCode = 1; })
  .finally(() => db.pool.end());
