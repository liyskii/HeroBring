<?php
require_once __DIR__ . '/lib/layout.php';
$me = require_login();
if ($me['role'] === 'admin') redirect('admin.php');
$pid = (int)$me['player_id'];

$rank  = val('SELECT COUNT(*) + 1 FROM players WHERE role = ? AND rating > ?', ['player', $me['rating']]);
$lb    = one('SELECT * FROM v_leaderboard WHERE player_id = ?', [$pid]);
$cards = val('SELECT COUNT(*) FROM player_cards WHERE player_id = ?', [$pid]);
$total = val('SELECT COUNT(*) FROM cards WHERE is_active = 1');
$decks = one('SELECT COUNT(*) n, SUM(is_valid) valid FROM v_deck_validity WHERE player_id = ?', [$pid]);
$todo  = my_matches($pid, "(m.status = 'challenged' AND me.slot = 2) OR m.status IN ('scheduled','accepted')
                           OR (m.status = 'pending' AND m.reported_by <> me.player_id)");
$recent = my_matches($pid, "m.status = 'confirmed'", 5);

page_header('Welcome, ' . $me['username']);
?>
<div class="row g-3 mb-4">
  <div class="col-md-3"><div class="card p-3"><div class="text-muted small">Rating</div><div class="stat"><?= (int)$me['rating'] ?></div><div class="small">Rank #<?= $rank ?></div></div></div>
  <div class="col-md-3"><div class="card p-3"><div class="text-muted small">Ranked record</div><div class="stat"><?= (int)$lb['wins'] ?>–<?= (int)$lb['losses'] ?></div><div class="small">Win rate <?= $lb['win_rate'] ?? 0 ?>%</div></div></div>
  <div class="col-md-3"><div class="card p-3"><div class="text-muted small">Collection</div><div class="stat"><?= $cards ?>/<?= $total ?></div><div class="small"><a href="collection.php">Open a card pack →</a></div></div></div>
  <div class="col-md-3"><div class="card p-3"><div class="text-muted small">Decks</div><div class="stat"><?= (int)$decks['n'] ?></div><div class="small"><?= (int)$decks['valid'] ?> ready to play · <a href="decks.php">build</a></div></div></div>
</div>

<div class="card p-3 mb-4">
  <h5>Action needed <?php if ($todo): ?><span class="badge text-bg-warning"><?= count($todo) ?></span><?php endif ?></h5>
  <?php match_table($todo, $pid); ?>
</div>

<div class="card p-3">
  <h5>Recent results</h5>
  <?php match_table($recent, $pid, false); ?>
  <a href="matches.php">All my matches →</a>
</div>
<?php page_footer();
