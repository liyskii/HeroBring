<?php
/*
 * Generates realistic sample data by playing through the real application
 * logic (deck rules, transactions, Elo, Swiss pairings) along a timeline.
 * Usage:  php tools/generate_seed.php   (database must be created from schema.sql)
 * Then export the data with export_seed.sh.
 */
require __DIR__ . '/../src/lib/game.php';
mt_srand(2026);
$NOW = strtotime(val('SELECT NOW()'));   // database clock, used for every generated date

$day = fn(int $daysAgo, int $hour = 18) => date('Y-m-d H:i:s', min($NOW - 3600,
    strtotime(date('Y-m-d', $NOW - $daysAgo * 86400)) + $hour * 3600 + mt_rand(0, 3599)));

/* ---------- players ---------- */
q("INSERT INTO players (username, email, password_hash, role, rating, created_at) VALUES (?, ?, ?, 'admin', 1000, ?)",
  ['admin', 'admin@herobring.gg', password_hash('admin123', PASSWORD_DEFAULT), $day(60)]);
$admin = (int) db()->lastInsertId();
$names = ['alice', 'bob', 'chen', 'dana', 'erik', 'fatima', 'goro', 'hana', 'ivan', 'jisoo'];
$P = [];
foreach ($names as $i => $n) {
    q('INSERT INTO players (username, email, password_hash, created_at) VALUES (?, ?, ?, ?)',
      [$n, "$n@inha.edu", password_hash('pass123', PASSWORD_DEFAULT), $day(58 - $i)]);
    $P[$n] = (int) db()->lastInsertId();
}

/* ---------- heroes ---------- */
$heroes = [
    ['Ignis the Pyrelord', 'Fire', 'Fire troops gain +1 attack on the first turn.'],
    ['Ember Queen Sola', 'Fire', 'Spells cost 1 less mana when your health is below half.'],
    ['Tidecaller Maren', 'Water', 'Draw an extra card every third turn.'],
    ['Frost Admiral Kael', 'Water', 'Enemy troops that attack are slowed for one turn.'],
    ['Grovewarden Thorn', 'Earth', 'Earth troops enter with +2 health.'],
    ['Stoneheart Brak', 'Earth', 'Artifacts cannot be destroyed by enemy spells.'],
    ['Nyx the Veiled', 'Shadow', 'The first troop played each game is hidden for one turn.'],
    ['Lord Malgrave', 'Shadow', 'When a troop dies, gain 1 mana next turn.'],
];
$H = [];
foreach ($heroes as $hr) { q('INSERT INTO heroes (name, faction, passive_ability) VALUES (?, ?, ?)', $hr); $H[$hr[1]][] = (int) db()->lastInsertId(); }

/* ---------- cards: name, type, rarity, faction, cost, atk, hp ---------- */
$cards = [
    ['Flame Imp', 'Troop', 'Common', 'Fire', 1, 2, 1], ['Lava Hound', 'Troop', 'Common', 'Fire', 3, 3, 3],
    ['Fireball', 'Spell', 'Common', 'Fire', 4, 5, 0], ['Phoenix Rider', 'Troop', 'Rare', 'Fire', 5, 4, 5],
    ['Ember Totem', 'Artifact', 'Epic', 'Fire', 3, 0, 6], ['Inferno Drake', 'Troop', 'Legendary', 'Fire', 5, 12, 10],
    ['Reef Guard', 'Troop', 'Common', 'Water', 2, 1, 4], ['Tidal Wave', 'Spell', 'Common', 'Water', 5, 4, 0],
    ['Coral Archer', 'Troop', 'Common', 'Water', 3, 3, 2], ['Ice Mage', 'Troop', 'Rare', 'Water', 4, 3, 5],
    ['Frozen Shrine', 'Artifact', 'Epic', 'Water', 4, 0, 7], ['Leviathan', 'Troop', 'Legendary', 'Water', 8, 8, 10],
    ['Oak Sentinel', 'Troop', 'Common', 'Earth', 3, 2, 5], ['Rockslide', 'Spell', 'Common', 'Earth', 3, 3, 0],
    ['Thorn Sprite', 'Troop', 'Common', 'Earth', 1, 1, 2], ['Stone Golem', 'Troop', 'Rare', 'Earth', 5, 4, 7],
    ['Ancient Grove', 'Artifact', 'Epic', 'Earth', 5, 0, 9], ['Titan of the Peaks', 'Troop', 'Legendary', 'Earth', 9, 9, 12],
    ['Night Stalker', 'Troop', 'Common', 'Shadow', 2, 3, 1], ['Soul Drain', 'Spell', 'Common', 'Shadow', 2, 2, 0],
    ['Grave Rat', 'Troop', 'Common', 'Shadow', 1, 1, 1], ['Shade Assassin', 'Troop', 'Rare', 'Shadow', 4, 6, 2],
    ['Cursed Idol', 'Artifact', 'Epic', 'Shadow', 3, 0, 5], ['Void Reaper', 'Troop', 'Legendary', 'Shadow', 7, 8, 6],
    ['Militia Recruit', 'Troop', 'Common', 'Neutral', 1, 1, 2], ['Wandering Bard', 'Troop', 'Common', 'Neutral', 2, 2, 2],
    ['Healing Potion', 'Spell', 'Common', 'Neutral', 2, 0, 0], ['Iron Shield', 'Artifact', 'Common', 'Neutral', 2, 0, 4],
    ['Mercenary Captain', 'Troop', 'Common', 'Neutral', 4, 4, 4], ['Siege Catapult', 'Artifact', 'Rare', 'Neutral', 6, 5, 4],
    ['Dragon Egg', 'Artifact', 'Epic', 'Neutral', 5, 0, 3], ['Old Golem Prototype', 'Troop', 'Rare', 'Neutral', 6, 5, 6],
];
q("INSERT INTO balance_versions (version_name, notes, published_by, published_at) VALUES ('1.0', 'Launch version', ?, ?)", [$admin, $day(55, 10)]);
$C = [];
foreach ($cards as [$name, $type, $rar, $fac, $cost, $atk, $hp]) {
    q('INSERT INTO cards (name, card_type, rarity, faction) VALUES (?, ?, ?, ?)', [$name, $type, $rar, $fac]);
    $C[$name] = (int) db()->lastInsertId();
    q('INSERT INTO card_versions (card_id, version_id, mana_cost, attack_power, health) VALUES (?, 1, ?, ?, ?)', [$C[$name], $cost, $atk, $hp]);
}

/* ---------- collections ---------- */
foreach ($P as $n => $pid) {
    give_starter_cards($pid);
    for ($i = 0, $packs = $n === 'alice' ? 16 : mt_rand(5, 10); $i < $packs; $i++) open_pack($pid);
}
foreach (['Inferno Drake', 'Phoenix Rider', 'Ember Totem', 'Lava Hound'] as $n)   // alice is a dedicated Fire player
    q('INSERT INTO player_cards (player_id, card_id, card_level) VALUES (?, ?, 6) ON DUPLICATE KEY UPDATE card_level = 6', [$P['alice'], $C[$n]]);
q('UPDATE player_cards pc JOIN players p ON p.player_id = pc.player_id SET pc.unlocked_at = p.created_at');

/* ---------- decks: strongest owned cards of hero faction + Neutral ---------- */
$favourite = ['alice' => 'Fire', 'bob' => 'Water', 'chen' => 'Earth', 'dana' => 'Shadow', 'erik' => 'Fire',
              'fatima' => 'Water', 'goro' => 'Shadow', 'hana' => 'Earth', 'ivan' => 'Fire', 'jisoo' => 'Water'];
$deckNames = ['Fire' => ['Burn Rush', 'Dragon Fury'], 'Water' => ['Tidal Control', 'Frost Wall'],
              'Earth' => ['Stone Fortress', 'Grove Ramp'], 'Shadow' => ['Night Ambush', 'Soul Harvest']];
$D = [];
$build = function (int $pid, string $faction, int $k) use (&$H, $deckNames) {
    $deckId = create_deck($pid, $deckNames[$faction][$k], $H[$faction][$k]);
    $best = all("SELECT pc.card_id FROM player_cards pc JOIN v_card_current vc ON vc.card_id = pc.card_id
                 WHERE pc.player_id = ? AND vc.faction IN ('Neutral', ?)
                 ORDER BY (vc.attack_power + vc.health) * (1 + pc.card_level / 5) DESC LIMIT " . DECK_SIZE, [$pid, $faction]);
    foreach ($best as $b) add_card_to_deck($deckId, $pid, (int)$b['card_id']);
    return $deckId;
};
foreach ($P as $n => $pid) {
    $D[$n] = $build($pid, $favourite[$n], 0);
    if (in_array($n, ['alice', 'chen', 'goro', 'hana'])) {
        $other = ['alice' => 'Shadow', 'chen' => 'Water', 'goro' => 'Fire', 'hana' => 'Earth'][$n];
        $build($pid, $other, $other === $favourite[$n] ? 1 : 0);
    }
}
q('UPDATE decks d JOIN players p ON p.player_id = d.player_id SET d.created_at = p.created_at + INTERVAL 1 DAY');

/* ---------- match simulation ---------- */
// The stronger deck (attack + health weighted by card level) usually wins.
function pick_winner(int $mid): int
{
    $ps = all('SELECT player_id FROM match_participants WHERE match_id = ? ORDER BY slot', [$mid]);
    $a = (int)$ps[0]['player_id']; $b = (int)$ps[1]['player_id'];
    $sa = (float) val('SELECT SUM((vc.attack_power + vc.health) * (1 + pc.card_level / 10)) FROM match_participants mp
                       JOIN deck_cards dc ON dc.deck_id = mp.deck_id JOIN v_card_current vc ON vc.card_id = dc.card_id
                       JOIN player_cards pc ON pc.player_id = mp.player_id AND pc.card_id = dc.card_id
                       WHERE mp.match_id = ? AND mp.player_id = ?', [$mid, $a]);
    $sb = (float) val('SELECT SUM((vc.attack_power + vc.health) * (1 + pc.card_level / 10)) FROM match_participants mp
                       JOIN deck_cards dc ON dc.deck_id = mp.deck_id JOIN v_card_current vc ON vc.card_id = dc.card_id
                       JOIN player_cards pc ON pc.player_id = mp.player_id AND pc.card_id = dc.card_id
                       WHERE mp.match_id = ? AND mp.player_id = ?', [$mid, $b]);
    $pa = 1 / (1 + exp(-($sa - $sb) / 12));
    return mt_rand() / mt_getrandmax() < $pa ? $a : $b;
}
function play(int $mid, string $reportAt, ?string $confirmAt, string $end = 'confirm', ?int $forceWinner = null): void
{
    $ps = all('SELECT player_id FROM match_participants WHERE match_id = ? ORDER BY slot', [$mid]);
    $winner = $forceWinner ?? pick_winner($mid);
    $reporter = $forceWinner ?? (int)$ps[mt_rand(0, 1)]['player_id'];
    report_result($mid, $reporter, $winner, $reportAt);
    $opp = (int)($ps[0]['player_id'] == $reporter ? $ps[1]['player_id'] : $ps[0]['player_id']);
    if ($end === 'confirm') confirm_result($mid, $opp, $confirmAt);
    if ($end === 'dispute') dispute_result($mid, $opp);
}
function casual(string $a, string $b, int $daysAgo, string $end = 'confirm', ?string $winner = null): int
{
    global $P, $D, $day;
    $mid = create_challenge($P[$a], $P[$b], $D[$a]);
    q('UPDATE matches SET created_at = ? WHERE match_id = ?', [$day($daysAgo, 17), $mid]);
    if ($end === 'challenged') return $mid;
    accept_challenge($mid, $P[$b], $D[$b]);
    if ($end === 'accepted') return $mid;
    play($mid, $day($daysAgo, 19), $day($daysAgo, 21), $end, $winner ? $P[$winner] : null);
    return $mid;
}
function tournament(string $name, int $rounds, array $players, int $createdAgo, ?int $admin = null): int
{
    global $P, $D, $day;
    q('INSERT INTO tournaments (name, total_rounds, created_by, created_at) VALUES (?, ?, ?, ?)', [$name, $rounds, $admin, $day($createdAgo, 9)]);
    $tid = (int) db()->lastInsertId();
    foreach ($players as $n) {
        register_for_tournament($tid, $P[$n], $D[$n]);
        q('UPDATE tournament_players SET registered_at = ? WHERE tournament_id = ? AND player_id = ?', [$day($createdAgo - 1, 12), $tid, $P[$n]]);
    }
    return $tid;
}
function round_of(int $tid, int $daysAgo, array $endings = []): void
{
    global $day, $NOW;
    $mids = generate_round($tid, $day($daysAgo, 10));
    foreach ($mids as $i => $mid) {
        $end = $endings[$i] ?? 'confirm';
        if ($end === 'scheduled') continue;
        $reportAt = $end === 'pending_old' ? date('Y-m-d H:i:s', $NOW - 30 * 3600)
                  : ($end === 'pending' || $end === 'dispute' ? date('Y-m-d H:i:s', $NOW - mt_rand(1, 5) * 3600) : $day($daysAgo, 20));
        play($mid, $reportAt, $day($daysAgo, 22), $end === 'pending_old' ? 'pending' : $end);
    }
}

// Era 1.0: Inferno Drake is overpowered
$t1 = tournament('Autumn Cup', 3, ['alice', 'bob', 'chen', 'dana', 'erik', 'fatima', 'goro', 'hana'], 50, $admin);
round_of($t1, 48); round_of($t1, 46); round_of($t1, 44);
finish_tournament($t1);
foreach ([['ivan', 'jisoo', 43], ['alice', 'erik', 42], ['bob', 'fatima', 41], ['chen', 'hana', 40], ['goro', 'dana', 39],
          ['ivan', 'alice', 38], ['jisoo', 'bob', 37], ['erik', 'ivan', 36]] as [$a, $b, $d]) casual($a, $b, $d);
// goro reports wrong results twice; admin cancels them
foreach ([[38, 'goro', 'chen'], [35, 'goro', 'hana']] as [$d, $a, $b]) {
    $mid = casual($a, $b, $d, 'dispute', 'goro');
    resolve_dispute($mid, 'cancel');
}

// Patch 1.1: nerf Inferno Drake, buff Ice Mage and Oak Sentinel
q("INSERT INTO balance_versions (version_name, notes, published_by, published_at) VALUES ('1.1', 'Inferno Drake nerf, Ice Mage and Oak Sentinel buff', ?, ?)", [$admin, $day(34, 10)]);
$v = current_version();
foreach ([['Inferno Drake', 7, 7, 7], ['Ice Mage', 4, 4, 5], ['Oak Sentinel', 3, 3, 5]] as [$n, $c, $a, $h])
    q('INSERT INTO card_versions VALUES (?, ?, ?, ?, ?)', [$C[$n], $v, $c, $a, $h]);

$t2 = tournament('Halloween Clash', 3, ['alice', 'bob', 'chen', 'dana', 'erik', 'fatima', 'ivan', 'jisoo'], 30, $admin);
round_of($t2, 28); round_of($t2, 27); round_of($t2, 26);
finish_tournament($t2);
foreach ([['alice', 'bob', 25], ['hana', 'goro', 24], ['chen', 'dana', 23], ['fatima', 'erik', 22], ['jisoo', 'ivan', 21],
          ['bob', 'chen', 20], ['dana', 'alice', 19], ['erik', 'hana', 18]] as [$a, $b, $d]) casual($a, $b, $d);

// Patch 1.2
q("INSERT INTO balance_versions (version_name, notes, published_by, published_at) VALUES ('1.2', 'Earth decks too strong: Titan, Ancient Grove and Rockslide nerfed; Shade Assassin buff', ?, ?)", [$admin, $day(15, 10)]);
$v = current_version();
foreach ([['Titan of the Peaks', 9, 7, 10], ['Ancient Grove', 6, 0, 7], ['Rockslide', 4, 3, 0], ['Shade Assassin', 4, 6, 3]] as [$n, $c, $a, $h])
    q('INSERT INTO card_versions VALUES (?, ?, ?, ?, ?)', [$C[$n], $v, $c, $a, $h]);

// Running tournament: round 1 done, round 2 in progress with all kinds of states
$t3 = tournament('Winter League', 3, $names, 12, $admin);
round_of($t3, 10);
round_of($t3, 2, ['confirm', 'pending', 'dispute', 'scheduled', 'pending_old']);

// Recent casual activity
foreach ([['chen', 'erik', 9], ['ivan', 'dana', 8], ['hana', 'fatima', 6], ['bob', 'jisoo', 5], ['alice', 'chen', 4]] as [$a, $b, $d]) casual($a, $b, $d);
casual('goro', 'ivan', 1, 'dispute', 'goro');      // goro disputes again -> appears in suspicious list
casual('bob', 'alice', 0, 'challenged');            // alice has a challenge to accept
casual('dana', 'alice', 0, 'pending', 'dana');      // dana reported a win, alice must confirm or dispute
casual('alice', 'hana', 1, 'accepted');             // accepted, result not reported yet

// Upcoming tournament (registration open; alice not registered yet)
tournament('December Open', 4, ['bob', 'chen', 'dana', 'fatima', 'jisoo'], 1, $admin);

echo "Seed data generated.\n";
foreach (['players', 'heroes', 'cards', 'card_versions', 'player_cards', 'decks', 'deck_cards', 'tournaments', 'matches', 'match_participants', 'match_deck_cards'] as $t)
    echo str_pad($t, 20) . val("SELECT COUNT(*) FROM $t") . "\n";
