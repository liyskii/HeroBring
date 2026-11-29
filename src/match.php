<?php
require_once __DIR__ . '/lib/layout.php';
$me = require_login();
$id = (int)($_GET['id'] ?? 0);

$m = one('SELECT m.*, t.name AS tournament, bv.version_name, w.username AS winner, r.username AS reporter
          FROM matches m
          JOIN balance_versions bv ON bv.version_id = m.version_id
          LEFT JOIN tournaments t ON t.tournament_id = m.tournament_id
          LEFT JOIN players w ON w.player_id = m.winner_id
          LEFT JOIN players r ON r.player_id = m.reported_by
          WHERE m.match_id = ?', [$id]);
if (!$m) { flash('danger', 'Match not found.'); redirect('matches.php'); }

$ps = all('SELECT mp.*, p.username, h.name AS hero, h.faction, d.deck_name
           FROM match_participants mp
           JOIN players p ON p.player_id = mp.player_id
           LEFT JOIN heroes h ON h.hero_id = mp.hero_id
           LEFT JOIN decks d ON d.deck_id = mp.deck_id
           WHERE mp.match_id = ? ORDER BY mp.slot', [$id]);

// Snapshot cards with the stats of the balance version the match was played in
$snap = all('SELECT mdc.player_id, mdc.card_level, c.name, c.rarity, cv.mana_cost, cv.attack_power, cv.health
             FROM match_deck_cards mdc
             JOIN cards c ON c.card_id = mdc.card_id
             JOIN card_versions cv ON cv.card_id = mdc.card_id
              AND cv.version_id = (SELECT MAX(version_id) FROM card_versions x WHERE x.card_id = mdc.card_id AND x.version_id <= ?)
             WHERE mdc.match_id = ? ORDER BY cv.mana_cost, c.name', [$m['version_id'], $id]);

$mine = null;
foreach ($ps as $p) if ($p['player_id'] == $me['player_id']) $mine = $p;

page_header("Match #$id");
?>
<p>
  <?= $m['match_type'] === 'ranked' ? '<span class="badge text-bg-dark">ranked</span> ' . h($m['tournament']) . ', round ' . $m['round_no'] : '<span class="badge text-bg-light border">casual</span>' ?>
  · <?= badge_status($m['status']) ?> · balance version <?= h($m['version_name']) ?>
  · created <?= h(substr($m['created_at'], 0, 16)) ?>
  <?= $m['reported_at'] ? '· reported by ' . h($m['reporter']) . ' at ' . h(substr($m['reported_at'], 0, 16)) : '' ?>
  <?= $m['confirmed_at'] ? '· confirmed ' . h(substr($m['confirmed_at'], 0, 16)) : '' ?>
</p>
<?php if ($mine):
    $row = my_matches((int)$me['player_id'], 'm.match_id = ' . $id)[0];
    $act = match_actions($row, (int)$me['player_id']);
    if ($act) echo '<div class="card p-3 mb-3"><div>' . $act . '</div></div>';
endif ?>

<div class="row g-3">
<?php foreach ($ps as $p): ?>
  <div class="col-md-6"><div class="card p-3 h-100 <?= $m['winner_id'] == $p['player_id'] ? 'border border-success border-2' : '' ?>">
    <h5><?= h($p['username']) ?> <?= $m['winner_id'] == $p['player_id'] ? '🏆' : '' ?></h5>
    <div class="small mb-2">
      Hero: <?= $p['hero'] ? h($p['hero']) . ' ' . badge_faction($p['faction']) : '–' ?> · Deck: <?= h($p['deck_name'] ?? ($p['hero'] ? '(deleted)' : '–')) ?>
      <?php if ($p['rating_change'] !== null): ?>
        · Rating <?= $p['rating_before'] ?> → <?= $p['rating_before'] + $p['rating_change'] ?>
        (<b class="<?= $p['rating_change'] >= 0 ? 'text-success' : 'text-danger' ?>"><?= ($p['rating_change'] >= 0 ? '+' : '') . $p['rating_change'] ?></b>)
      <?php endif ?>
    </div>
    <?php $cards = array_filter($snap, fn($s) => $s['player_id'] == $p['player_id']); ?>
    <?php if ($cards): ?>
      <table class="table table-sm mb-0"><thead><tr><th>Card (as played)</th><th>Cost</th><th>ATK/HP</th><th>Lvl</th></tr></thead><tbody>
      <?php foreach ($cards as $c): ?>
        <tr><td><?= h($c['name']) ?> <?= badge_rarity($c['rarity']) ?></td><td><?= $c['mana_cost'] ?></td><td><?= $c['attack_power'] ?>/<?= $c['health'] ?></td><td><?= $c['card_level'] ?></td></tr>
      <?php endforeach ?>
      </tbody></table>
    <?php else: ?><p class="text-muted small mb-0">Deck snapshot is saved when the result is reported.</p><?php endif ?>
  </div></div>
<?php endforeach ?>
</div>
<?php page_footer();
