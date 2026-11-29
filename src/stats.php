<?php
require_once __DIR__ . '/lib/layout.php';
$me = require_login();

// Filters: date range, balance version, match type
$versions = all('SELECT version_id, version_name FROM balance_versions ORDER BY version_id');
$from = $_GET['from'] ?? '';
$to   = $_GET['to'] ?? '';
$ver  = $_GET['version'] ?? '';
$type = $_GET['type'] ?? '';

$cond = ["m.status = 'confirmed'"];
$params = [];
if ($from !== '') { $cond[] = 'm.confirmed_at >= ?'; $params[] = $from . ' 00:00:00'; }
if ($to !== '')   { $cond[] = 'm.confirmed_at <= ?'; $params[] = $to . ' 23:59:59'; }
if ($ver !== '')  { $cond[] = 'm.version_id = ?';    $params[] = (int)$ver; }
if (in_array($type, ['ranked', 'casual'], true)) { $cond[] = 'm.match_type = ?'; $params[] = $type; }
$W = implode(' AND ', $cond);

$totalMatches = (int) val("SELECT COUNT(*) FROM matches m WHERE $W", $params);

// Card usage: how many decks (in matches) contained the card, and how often that deck won
$cardStats = all("SELECT c.name, c.rarity, c.faction, COUNT(*) AS played,
                         SUM(m.winner_id = mdc.player_id) AS wins,
                         ROUND(100 * SUM(m.winner_id = mdc.player_id) / COUNT(*), 1) AS win_rate,
                         ROUND(AVG(mdc.card_level), 1) AS avg_level
                  FROM match_deck_cards mdc
                  JOIN matches m ON m.match_id = mdc.match_id
                  JOIN cards c ON c.card_id = mdc.card_id
                  WHERE $W
                  GROUP BY c.card_id, c.name, c.rarity, c.faction
                  ORDER BY played DESC, win_rate DESC", $params);

$heroStats = all("SELECT h.name, h.faction, COUNT(*) AS played,
                         ROUND(100 * SUM(m.winner_id = mp.player_id) / COUNT(*), 1) AS win_rate
                  FROM match_participants mp
                  JOIN matches m ON m.match_id = mp.match_id
                  JOIN heroes h ON h.hero_id = mp.hero_id
                  WHERE $W
                  GROUP BY h.hero_id, h.name, h.faction ORDER BY played DESC", $params);

// Average resource (mana) cost of decks as played, using stats of the match's version
$avgCost = val("SELECT ROUND(AVG(deck_cost), 2) FROM (
                  SELECT mdc.match_id, mdc.player_id, AVG(cv.mana_cost) AS deck_cost
                  FROM match_deck_cards mdc
                  JOIN matches m ON m.match_id = mdc.match_id
                  JOIN card_versions cv ON cv.card_id = mdc.card_id
                   AND cv.version_id = (SELECT MAX(version_id) FROM card_versions x WHERE x.card_id = mdc.card_id AND x.version_id <= m.version_id)
                  WHERE $W
                  GROUP BY mdc.match_id, mdc.player_id) d", $params);

$byFaction = all("SELECT c.faction, COUNT(*) AS n FROM match_deck_cards mdc
                  JOIN matches m ON m.match_id = mdc.match_id JOIN cards c ON c.card_id = mdc.card_id
                  WHERE $W GROUP BY c.faction ORDER BY n DESC", $params);
$maxFaction = max(array_column($byFaction, 'n') ?: [1]);

page_header('Analytics');
?>
<form class="row g-2 mb-4">
  <div class="col-md-2"><label class="small">From</label><input type="date" name="from" value="<?= h($from) ?>" class="form-control form-control-sm"></div>
  <div class="col-md-2"><label class="small">To</label><input type="date" name="to" value="<?= h($to) ?>" class="form-control form-control-sm"></div>
  <div class="col-md-3"><label class="small">Balance version</label><select name="version" class="form-select form-select-sm"><option value="">All versions</option>
    <?php foreach ($versions as $v): ?><option value="<?= $v['version_id'] ?>" <?= $ver == $v['version_id'] ? 'selected' : '' ?>><?= h($v['version_name']) ?></option><?php endforeach ?></select></div>
  <div class="col-md-2"><label class="small">Match type</label><select name="type" class="form-select form-select-sm">
    <option value="">All</option><option <?= $type === 'ranked' ? 'selected' : '' ?>>ranked</option><option <?= $type === 'casual' ? 'selected' : '' ?>>casual</option></select></div>
  <div class="col-md-2 d-flex align-items-end"><button class="btn btn-sm btn-primary w-100">Apply</button></div>
</form>

<div class="row g-3 mb-4">
  <div class="col-md-3"><div class="card p-3"><div class="text-muted small">Confirmed matches</div><div class="stat"><?= $totalMatches ?></div></div></div>
  <div class="col-md-3"><div class="card p-3"><div class="text-muted small">Avg. deck cost (as played)</div><div class="stat"><?= $avgCost ?? '–' ?></div></div></div>
  <div class="col-md-6"><div class="card p-3"><div class="text-muted small mb-1">Card usage by faction</div>
    <?php foreach ($byFaction as $f): ?>
      <div class="d-flex align-items-center gap-2 small"><span style="width:60px"><?= h($f['faction']) ?></span>
        <div class="bar flex-grow-1"><div style="width:<?= round(100 * $f['n'] / $maxFaction) ?>%"></div></div><span><?= $f['n'] ?></span></div>
    <?php endforeach ?>
  </div></div>
</div>

<div class="row g-4">
  <div class="col-lg-8">
    <h5>Cards: usage and win rate</h5>
    <table class="table table-sm align-middle">
      <thead><tr><th>Card</th><th>Rarity</th><th>Faction</th><th>Played</th><th>Wins</th><th>Win rate</th><th>Avg. level</th></tr></thead>
      <tbody>
      <?php foreach ($cardStats as $c): ?>
        <tr><td><b><?= h($c['name']) ?></b></td><td><?= badge_rarity($c['rarity']) ?></td><td><?= badge_faction($c['faction']) ?></td>
          <td><?= $c['played'] ?></td><td><?= $c['wins'] ?></td>
          <td><?= $c['win_rate'] ?>% <?= $c['played'] < 5 ? '<span class="small text-muted">(few games)</span>' : '' ?></td><td><?= $c['avg_level'] ?></td></tr>
      <?php endforeach ?>
      </tbody>
    </table>
  </div>
  <div class="col-lg-4">
    <h5>Heroes</h5>
    <table class="table table-sm">
      <thead><tr><th>Hero</th><th>Played</th><th>Win rate</th></tr></thead>
      <tbody>
      <?php foreach ($heroStats as $hs): ?>
        <tr><td><?= h($hs['name']) ?> <?= badge_faction($hs['faction']) ?></td><td><?= $hs['played'] ?></td><td><?= $hs['win_rate'] ?>%</td></tr>
      <?php endforeach ?>
      </tbody>
    </table>
  </div>
</div>
<?php page_footer();
