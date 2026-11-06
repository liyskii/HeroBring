'use strict';
// Demo data. Goes through the same services as the website, so every rating
// is produced by sp_rate_match and every bracket by the tournament engine.
//   npm run db:reset   (schema + this seed)
// Logins: admin / admin12345, every player / password123
const bcrypt = require('bcryptjs');
const db = require('../src/db');
const matches = require('../src/services/matches');
const tournaments = require('../src/services/tournaments');
const cardsSvc = require('../src/services/cards');

// Deterministic random numbers so every reset gives the same data
let state = 20261106;
function rand() {
  state = (state * 1664525 + 1013904223) % 4294967296;
  return state / 4294967296;
}
const pick = (arr) => arr[Math.floor(rand() * arr.length)];
function shuffle(arr) {
  const a = arr.slice();
  for (let i = a.length - 1; i > 0; i--) {
    const j = Math.floor(rand() * (i + 1));
    [a[i], a[j]] = [a[j], a[i]];
  }
  return a;
}

// [api id, name, rarity, elixir]. IDs follow the official API numbering
// (26 troop, 27 building, 28 spell); `npm run sync cards` corrects them
// against the live API.
const CARDS = [
  [26000000, 'Knight', 'common', 3], [26000001, 'Archers', 'common', 3], [26000002, 'Goblins', 'common', 2],
  [26000003, 'Giant', 'rare', 5], [26000004, 'P.E.K.K.A', 'epic', 7], [26000005, 'Minions', 'common', 3],
  [26000006, 'Balloon', 'epic', 5], [26000007, 'Witch', 'epic', 5], [26000008, 'Barbarians', 'common', 5],
  [26000009, 'Golem', 'epic', 8], [26000010, 'Skeletons', 'common', 1], [26000011, 'Valkyrie', 'rare', 4],
  [26000012, 'Skeleton Army', 'epic', 3], [26000013, 'Bomber', 'common', 2], [26000014, 'Musketeer', 'rare', 4],
  [26000015, 'Baby Dragon', 'epic', 4], [26000016, 'Prince', 'epic', 5], [26000017, 'Wizard', 'rare', 5],
  [26000018, 'Mini P.E.K.K.A', 'rare', 4], [26000019, 'Spear Goblins', 'common', 2],
  [26000021, 'Hog Rider', 'rare', 4], [26000022, 'Minion Horde', 'common', 5],
  [26000023, 'Ice Wizard', 'legendary', 3], [26000024, 'Royal Giant', 'common', 6], [26000025, 'Guards', 'epic', 3],
  [26000026, 'Princess', 'legendary', 3], [26000027, 'Dark Prince', 'epic', 4],
  [26000028, 'Three Musketeers', 'rare', 9], [26000029, 'Lava Hound', 'legendary', 7],
  [26000030, 'Ice Spirit', 'common', 1], [26000032, 'Miner', 'legendary', 3], [26000033, 'Sparky', 'legendary', 6],
  [26000034, 'Bowler', 'epic', 5], [26000035, 'Lumberjack', 'legendary', 4], [26000036, 'Battle Ram', 'rare', 4],
  [26000037, 'Inferno Dragon', 'legendary', 4], [26000038, 'Ice Golem', 'rare', 2], [26000039, 'Mega Minion', 'rare', 3],
  [26000040, 'Dart Goblin', 'rare', 3], [26000041, 'Goblin Gang', 'common', 3],
  [26000042, 'Electro Wizard', 'legendary', 4], [26000043, 'Elite Barbarians', 'common', 6],
  [26000044, 'Hunter', 'epic', 4], [26000045, 'Executioner', 'epic', 5], [26000046, 'Bandit', 'legendary', 3],
  [26000048, 'Night Witch', 'legendary', 4], [26000049, 'Bats', 'common', 2], [26000050, 'Royal Ghost', 'legendary', 3],
  [26000055, 'Mega Knight', 'legendary', 7], [26000056, 'Skeleton Barrel', 'common', 3],
  [26000058, 'Wall Breakers', 'epic', 2], [26000059, 'Royal Hogs', 'rare', 5], [26000060, 'Goblin Giant', 'epic', 6],
  [26000063, 'Electro Dragon', 'epic', 5], [26000064, 'Firecracker', 'common', 3],
  [26000065, 'Mighty Miner', 'champion', 4], [26000069, 'Skeleton King', 'champion', 4],
  [26000072, 'Archer Queen', 'champion', 5], [26000074, 'Golden Knight', 'champion', 4], [26000077, 'Monk', 'champion', 5],
  [27000000, 'Cannon', 'common', 3], [27000002, 'Mortar', 'common', 4], [27000003, 'Inferno Tower', 'rare', 5],
  [27000004, 'Bomb Tower', 'rare', 4], [27000006, 'Tesla', 'common', 4], [27000008, 'X-Bow', 'epic', 6],
  [27000009, 'Tombstone', 'rare', 3], [27000012, 'Goblin Cage', 'rare', 4],
  [28000000, 'Fireball', 'rare', 4], [28000001, 'Arrows', 'common', 3], [28000003, 'Rocket', 'rare', 6],
  [28000004, 'Goblin Barrel', 'epic', 3], [28000005, 'Freeze', 'epic', 4], [28000006, 'Mirror', 'epic', null],
  [28000007, 'Lightning', 'epic', 6], [28000008, 'Zap', 'common', 2], [28000009, 'Poison', 'epic', 4],
  [28000010, 'Graveyard', 'legendary', 5], [28000011, 'The Log', 'legendary', 2], [28000012, 'Tornado', 'epic', 3],
  [28000014, 'Earthquake', 'rare', 3], [28000015, 'Barbarian Barrel', 'epic', 2], [28000017, 'Giant Snowball', 'common', 2],
];

// Well-known archetypes, used for the demo decks
const ARCHETYPES = {
  'Hog 2.6': ['Hog Rider', 'Musketeer', 'Ice Golem', 'Ice Spirit', 'Skeletons', 'Cannon', 'Fireball', 'The Log'],
  'Log Bait': ['Goblin Barrel', 'Princess', 'Goblin Gang', 'Knight', 'Inferno Tower', 'Rocket', 'The Log', 'Ice Spirit'],
  'Golem Beatdown': ['Golem', 'Night Witch', 'Baby Dragon', 'Mega Minion', 'Lumberjack', 'Tornado', 'Zap', 'Barbarian Barrel'],
  'X-Bow Cycle': ['X-Bow', 'Tesla', 'Archers', 'Knight', 'Ice Spirit', 'Skeletons', 'Fireball', 'The Log'],
  'Lava Loon': ['Lava Hound', 'Balloon', 'Mega Minion', 'Minions', 'Tombstone', 'Fireball', 'Zap', 'Guards'],
  'Royal Giant': ['Royal Giant', 'Fisherman', 'Hunter', 'Electro Spirit', 'Mother Witch', 'Fireball', 'The Log', 'Skeletons'],
  'Graveyard Freeze': ['Graveyard', 'Freeze', 'Baby Dragon', 'Ice Wizard', 'Tombstone', 'Valkyrie', 'Poison', 'Barbarian Barrel'],
  'Miner Poison': ['Miner', 'Poison', 'Bats', 'Valkyrie', 'Inferno Tower', 'Spear Goblins', 'The Log', 'Skeletons'],
  'Mega Knight': ['Mega Knight', 'Bandit', 'Royal Ghost', 'Ram Rider', 'Zap', 'Bats', 'Skeleton Barrel', 'Fireball'],
  'Golden Knight Bridge': ['Golden Knight', 'Royal Ghost', 'Bandit', 'Battle Ram', 'Magic Archer', 'Electro Wizard', 'Zap', 'Poison'],
  'Pekka Bridge Spam': ['P.E.K.K.A', 'Battle Ram', 'Bandit', 'Royal Ghost', 'Electro Wizard', 'Magic Archer', 'Zap', 'Poison'],
  'Archer Queen Cycle': ['Archer Queen', 'Hog Rider', 'Ice Spirit', 'Skeletons', 'Cannon', 'Musketeer', 'Fireball', 'The Log'],
};

// username, city, hidden skill (drives simulated results), game tag
const PLAYERS = [
  ['yerassyl', 'Incheon', 1290, '#2PP8QL'], ['nikita_pak', 'Incheon', 1240, '#8QJ2YRL'],
  ['andrey.li', 'Incheon', 1180, '#9CUV0LG'], ['vlad_li', 'Incheon', 1320, '#L0G2PQ9'],
  ['minjun', 'Incheon', 1150, null], ['seoyeon', 'Seoul', 1260, null], ['daniyar', 'Incheon', 1100, null],
  ['aruzhan', 'Seoul', 1210, null], ['jiho', 'Incheon', 1050, null], ['timur_k', 'Incheon', 1170, null],
  ['hana', 'Seoul', 1130, null], ['dias', 'Incheon', 1000, null],
];

const DAY = 86400 * 1000;

async function main() {
  const t0 = Date.now();
  const start = new Date(Date.now() - 75 * DAY);
  db.setClock(start);

  // ---- users ---------------------------------------------------------------
  const pw = await bcrypt.hash('password123', 10);
  const adminPw = await bcrypt.hash('admin12345', 10);
  const admin = (await db.query(
    `INSERT INTO Users (username, email, password_hash, role, city) VALUES ('admin', 'admin@herobring.local', ?, 'admin', 'Incheon')`,
    [adminPw],
  )).insertId;
  const users = [];
  for (const [name, city, skill, tag] of PLAYERS) {
    const id = (await db.query(
      'INSERT INTO Users (username, email, password_hash, city, game_tag) VALUES (?, ?, ?, ?, ?)',
      [name, `${name.replace(/[^a-z0-9]/gi, '')}@example.com`, pw, city, tag],
    )).insertId;
    users.push({ id, name, skill, user_id: id, role: 'player' });
  }

  // ---- catalog ---------------------------------------------------------------
  const patch1 = (await db.query(
    `INSERT INTO BalancePatches (name, published_at, published_by, notes) VALUES ('Season baseline', UTC_TIMESTAMP(), ?, 'Initial catalog')`,
    [admin],
  )).insertId;
  const cardId = new Map();
  for (const [api, name, rarity, cost] of CARDS) {
    const type = api >= 28000000 ? 'spell' : api >= 27000000 ? 'building' : 'troop';
    const id = (await db.query(
      'INSERT INTO Cards (api_card_id, name, rarity, card_type) VALUES (?, ?, ?, ?)', [api, name, rarity, type],
    )).insertId;
    cardId.set(name, id);
    await db.query('INSERT INTO CardVersions (card_id, patch_id, version_no, resource_cost) VALUES (?, ?, 1, ?)',
      [id, patch1, cost]);
  }
  const allCards = [...cardId.values()];

  // ---- communities & venues -------------------------------------------------
  const club = (await db.query(
    `INSERT INTO Communities (slug, name, city, description, created_by)
     VALUES ('inha-clash-club', 'Inha Clash Club', 'Incheon',
             'Weekly Friday meetups at the student center. Bring a charged phone.', ?)`, [users[3].id],
  )).insertId;
  const dorm = (await db.query(
    `INSERT INTO Communities (slug, name, city, description, visibility, created_by)
     VALUES ('dorm-5-royale', 'Dorm 5 Royale', 'Incheon', 'Late-night games on the 3rd floor lounge.', 'invite_only', ?)`,
    [users[0].id],
  )).insertId;
  const seoul = (await db.query(
    `INSERT INTO Communities (slug, name, city, description, created_by)
     VALUES ('hongdae-arena', 'Hongdae Arena', 'Seoul', 'Saturday cafe sessions near Hongik Univ. station.', ?)`,
    [users[5].id],
  )).insertId;
  const venue1 = (await db.query(
    `INSERT INTO Venues (community_id, name, address, city) VALUES (?, 'Student Center, room 204', '100 Inha-ro', 'Incheon')`, [club],
  )).insertId;
  await db.query(`INSERT INTO Venues (community_id, name, address, city) VALUES (?, 'Dorm 5 lounge', 'Inha Univ. Dormitory 5', 'Incheon')`, [dorm]);
  await db.query(`INSERT INTO Venues (community_id, name, address, city) VALUES (?, 'Cafe Layered', 'Wausan-ro 29', 'Seoul')`, [seoul]);

  const roster = {
    [club]: { owner: 3, organizers: [1], members: [0, 2, 4, 6, 7, 8, 9, 11] },
    [dorm]: { owner: 0, organizers: [], members: [2, 4, 6, 8, 9] },
    [seoul]: { owner: 5, organizers: [], members: [7, 10, 1] },
  };
  for (const [cid, r] of Object.entries(roster)) {
    await db.query(`INSERT INTO CommunityMembers (community_id, user_id, member_role) VALUES (?, ?, 'owner')`, [cid, users[r.owner].id]);
    for (const i of r.organizers) await db.query(`INSERT INTO CommunityMembers (community_id, user_id, member_role) VALUES (?, ?, 'organizer')`, [cid, users[i].id]);
    for (const i of r.members) await db.query('INSERT INTO CommunityMembers (community_id, user_id) VALUES (?, ?)', [cid, users[i].id]);
  }
  const communityOf = (a, b) => {
    const shared = Object.entries(roster).filter(([, r]) => {
      const all = [r.owner, ...r.organizers, ...r.members];
      return all.includes(a) && all.includes(b);
    });
    return shared.length ? Number(pick(shared)[0]) : null;
  };

  // ---- collections & decks --------------------------------------------------
  const deckOf = new Map();
  const names = Object.keys(ARCHETYPES);
  for (const u of users) {
    const archetypes = shuffle(names).slice(0, 2);
    const wanted = new Set();
    for (const a of archetypes) for (const c of ARCHETYPES[a]) if (cardId.has(c)) wanted.add(cardId.get(c));
    for (const c of shuffle(allCards).slice(0, 45)) wanted.add(c);
    const body = { owned: [...wanted] };
    for (const c of wanted) body['level_' + c] = 11 + Math.floor(rand() * 5);
    await cardsSvc.saveCollection(u.id, body);
    const decks = [];
    for (const a of archetypes) {
      const ids = ARCHETYPES[a].map((c) => cardId.get(c)).filter(Boolean);
      // fill cards missing from the seed catalog with random owned non-champions
      const pool = shuffle([...wanted]);
      while (ids.length < 8) {
        const c = pool.pop();
        const isChamp = (await db.one('SELECT rarity FROM Cards WHERE card_id = ?', [c])).rarity === 'champion';
        if (!ids.includes(c) && !isChamp) ids.push(c);
      }
      decks.push(await cardsSvc.saveDeck(u.id, { name: a, cardIds: ids, lock: true }));
    }
    deckOf.set(u.id, decks);
  }
  // one draft deck to show the editor state
  await cardsSvc.saveDeck(users[0].id, { name: 'Testing ideas', cardIds: [cardId.get('Miner'), cardId.get('Wall Breakers'), cardId.get('Zap')] });

  // ---- balance patch with new versions (analytics by version) ---------------
  db.setClock(new Date(start.getTime() + 35 * DAY));
  const patch2 = (await db.query(
    `INSERT INTO BalancePatches (name, published_at, published_by, notes)
     VALUES ('October balance update', UTC_TIMESTAMP(), ?, 'Hog Rider HP -3%, Golem cost unchanged, Mega Knight damage -4%')`,
    [admin],
  )).insertId;
  for (const [name, cost] of [['Hog Rider', 4], ['Mega Knight', 7], ['Firecracker', 3], ['X-Bow', 6]]) {
    await db.query('INSERT INTO CardVersions (card_id, patch_id, version_no, resource_cost) VALUES (?, ?, 2, ?)',
      [cardId.get(name), patch2, cost]);
  }
  db.setClock(start);

  // ---- casual games over ~10 weeks ------------------------------------------
  function simulate(a, b) {
    const p = 1 / (1 + Math.pow(10, (b.skill - a.skill) / 300));
    const r = rand();
    if (r < 0.04) {
      const c = Math.floor(rand() * 2);
      return { outcome: 'draw', c1: c, c2: c };
    }
    const aWins = rand() < p;
    const w = 1 + Math.floor(rand() * 3);
    const l = Math.floor(rand() * w);
    return aWins ? { outcome: 'win', c1: w, c2: l } : { outcome: 'loss', c1: l, c2: w };
  }

  let casual = 0;
  for (let day = 0; day < 70; day += 1 + Math.floor(rand() * 3)) {
    const sessionStart = new Date(start.getTime() + day * DAY + (18 + Math.floor(rand() * 4)) * 3600 * 1000);
    const games = 3 + Math.floor(rand() * 5);
    for (let g = 0; g < games; g++) {
      const ai = Math.floor(rand() * users.length);
      let bi = Math.floor(rand() * users.length);
      if (bi === ai) bi = (bi + 1) % users.length;
      const a = users[ai];
      const b = users[bi];
      const r = simulate(a, b);
      const playedAt = new Date(sessionStart.getTime() + g * 9 * 60 * 1000);
      db.setClock(new Date(playedAt.getTime() + 5 * 60 * 1000));
      const id = await matches.reportCasual({
        reporterId: a.id, opponentId: b.id, outcome: r.outcome, myCrowns: r.c1, oppCrowns: r.c2,
        communityId: communityOf(ai, bi), playedAt, deckId: rand() < 0.7 ? pick(deckOf.get(a.id)) : null,
      });
      db.setClock(new Date(playedAt.getTime() + 20 * 60 * 1000));
      await matches.confirm(id, b.id);
      casual++;
    }
  }

  // ---- tournament 1: completed single elimination, 8 players, Bo3 -----------
  const org = { user_id: users[3].id, role: 'player' }; // vlad_li owns the club
  async function playTournament(tid, startedAt, playersIdx, { organizer, gameGapMin = 12 }) {
    db.setClock(startedAt);
    await tournaments.start(tid, organizer);
    let clock = startedAt.getTime();
    for (;;) {
      const open = await db.query(
        `SELECT series_id, player1_id, player2_id FROM TournamentSeries
          WHERE tournament_id = ? AND status = 'ready' ORDER BY round_number, bracket_pos LIMIT 1`, [tid]);
      if (!open.length) break;
      const s = open[0];
      const a = users.find((u) => u.id === s.player1_id);
      const b = users.find((u) => u.id === s.player2_id);
      clock += gameGapMin * 60 * 1000;
      db.setClock(new Date(clock));
      let r;
      do { r = simulate(a, b); } while (r.outcome === 'draw');
      await tournaments.reportGame(s.series_id, organizer, {
        winnerId: r.outcome === 'win' ? a.id : b.id, crowns1: r.c1, crowns2: r.c2,
      });
    }
  }

  db.setClock(new Date(start.getTime() + 20 * DAY));
  const cup = await tournaments.create(org, {
    community_id: club, name: 'Autumn Cup', format: 'single_elimination', best_of: 3, max_players: 8,
    venue_id: venue1, description: 'Season opener. Bo3, single elimination, seeded by rating.',
    registration_deadline: new Date(start.getTime() + 27 * DAY), starts_at: new Date(start.getTime() + 28 * DAY),
  });
  for (const i of [0, 1, 2, 4, 6, 7, 9, 11]) {
    db.setClock(new Date(start.getTime() + (21 + i * 0.3) * DAY));
    await tournaments.register(cup, users[i], null);
  }
  await playTournament(cup, new Date(start.getTime() + 28 * DAY + 18 * 3600 * 1000), null, { organizer: org });

  // ---- tournament 2: completed swiss, 7 players (with byes), Bo1 -------------
  db.setClock(new Date(start.getTime() + 40 * DAY));
  const swiss = await tournaments.create(org, {
    community_id: club, name: 'Friday Swiss #3', format: 'swiss', best_of: 1, max_players: 16, swiss_rounds: 3,
    registration_deadline: new Date(start.getTime() + 48 * DAY), starts_at: new Date(start.getTime() + 49 * DAY),
    venue_id: venue1,
  });
  for (const i of [0, 1, 2, 4, 7, 8, 11]) await tournaments.register(swiss, users[i], null);
  await playTournament(swiss, new Date(start.getTime() + 49 * DAY + 19 * 3600 * 1000), null, { organizer: org, gameGapMin: 8 });

  // ---- tournament 3: round robin in progress (Dorm 5) -------------------------
  const dormOrg = { user_id: users[0].id, role: 'player' };
  db.setClock(new Date(start.getTime() + 66 * DAY));
  const rr = await tournaments.create(dormOrg, {
    community_id: dorm, name: 'Lounge League', format: 'round_robin', best_of: 3, max_players: 6,
    description: 'Everyone plays everyone. Report your own games; the opponent confirms.',
    registration_deadline: new Date(start.getTime() + 70 * DAY), starts_at: new Date(start.getTime() + 71 * DAY),
  });
  for (const i of [2, 4, 6, 8, 9]) await tournaments.register(rr, users[i], null);
  db.setClock(new Date(start.getTime() + 71 * DAY));
  await tournaments.start(rr, dormOrg);
  // a few games reported by players and confirmed by opponents
  const rrSeries = await db.query(
    `SELECT series_id, player1_id, player2_id FROM TournamentSeries WHERE tournament_id = ? AND status = 'ready'
      ORDER BY round_number, bracket_pos LIMIT 4`, [rr]);
  let clock = start.getTime() + 71 * DAY + 20 * 3600 * 1000;
  for (const s of rrSeries.slice(0, 3)) {
    for (;;) {
      const cur = await db.one('SELECT status FROM TournamentSeries WHERE series_id = ?', [s.series_id]);
      if (cur.status !== 'ready') break;
      const a = users.find((u) => u.id === s.player1_id);
      const b = users.find((u) => u.id === s.player2_id);
      let r;
      do { r = simulate(a, b); } while (r.outcome === 'draw');
      clock += 10 * 60 * 1000;
      db.setClock(new Date(clock));
      const mid = await tournaments.reportGame(s.series_id, a, {
        winnerId: r.outcome === 'win' ? a.id : b.id, crowns1: r.c1, crowns2: r.c2,
      });
      db.setClock(new Date(clock + 60 * 1000));
      await matches.confirm(mid, b.id);
    }
  }
  // one game waiting for confirmation
  const waiting = rrSeries[3];
  db.setClock(new Date(clock + 15 * 60 * 1000));
  await tournaments.reportGame(waiting.series_id, users.find((u) => u.id === waiting.player1_id), {
    winnerId: waiting.player1_id, crowns1: 2, crowns2: 1,
  });

  // ---- tournament 4: open registration, deck lock ---------------------------
  db.setClock(new Date(Date.now() - 2 * DAY));
  const open = await tournaments.create(org, {
    community_id: club, name: 'Winter Open', format: 'single_elimination', best_of: 3, max_players: 16,
    deck_lock: true, level_cap: 14, venue_id: venue1,
    description: 'Deck lock: register with the deck you will play. Card levels capped at 14.',
    registration_deadline: new Date(Date.now() + 9 * DAY), starts_at: new Date(Date.now() + 10 * DAY),
  });
  for (const i of [1, 0, 6, 9]) {
    await tournaments.register(open, users[i], deckOf.get(users[i].id)[0]);
  }

  // ---- open items for the demo: pending + disputed casual games -------------
  db.setClock(new Date(Date.now() - 3 * 3600 * 1000));
  await matches.reportCasual({
    reporterId: users[1].id, opponentId: users[0].id, outcome: 'win', myCrowns: 3, oppCrowns: 1,
    communityId: club, playedAt: db.now(),
  });
  const disputed = await matches.reportCasual({
    reporterId: users[7].id, opponentId: users[5].id, outcome: 'win', myCrowns: 1, oppCrowns: 0,
    communityId: seoul, playedAt: db.now(),
  });
  await matches.dispute(disputed, users[5].id, 'I won this one 2-1, wrong result entered');

  db.setClock(null);

  // ---- integrity checks -----------------------------------------------------
  const bad = await db.query('SELECT * FROM v_rating_consistency');
  const breaks = await db.query('SELECT * FROM v_rating_chain_breaks');
  const counts = await db.one(
    `SELECT (SELECT COUNT(*) FROM Matches) AS matches, (SELECT COUNT(*) FROM RatingEvents) AS rating_events,
            (SELECT COUNT(*) FROM MatchCards) AS match_cards, (SELECT COUNT(*) FROM Tournaments) AS tournaments`);
  console.log(`Seeded in ${((Date.now() - t0) / 1000).toFixed(1)}s:`, counts, `(${casual} casual games)`);
  if (bad.length || breaks.length) {
    console.error('Rating integrity check FAILED', bad, breaks);
    process.exitCode = 1;
  } else {
    console.log('Rating integrity checks passed (v_rating_consistency, v_rating_chain_breaks are empty).');
  }
  console.log('Logins: admin / admin12345, players (e.g. yerassyl) / password123');
}

main()
  .catch((err) => {
    console.error(err);
    process.exitCode = 1;
  })
  .finally(() => db.pool.end());
