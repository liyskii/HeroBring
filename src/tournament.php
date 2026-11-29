<?php
require_once __DIR__ . '/lib/layout.php';
$me = require_login();
$id = (int)($_GET['id'] ?? 0);
$t = one('SELECT * FROM tournaments WHERE tournament_id = ?', [$id]);
if (!$t) { flash('danger', 'Tournament not found.'); redirect('tournaments.php'); }

handle_post(function () use ($id) {
    require_admin();
    if (post('action') === 'round') {
        $pairs = generate_round($id);
        return 'Round generated: ' . count($pairs) . ' match(es) scheduled.';
    }
    if (post('action') === 'cancel') {
        cancel_match((int)post('match_id'));
        return 'Match cancelled. It does not count for points or rating.';
    }
    if (post('action') === 'finish') {
        finish_tournament($id);
        return 'Tournament finished.';
    }
}, "tournament.php?id=$id");

$standings = all('SELECT s.*, d.deck_name, h.name AS hero
                  FROM v_tournament_standings s
                  JOIN tournament_players tp ON tp.tournament_id = s.tournament_id AND tp.player_id = s.player_id
                  JOIN decks d ON d.deck_id = tp.deck_id JOIN heroes h ON h.hero_id = d.hero_id
                  WHERE s.tournament_id = ? ORDER BY s.points DESC, s.rating DESC', [$id]);
$matches = all('SELECT m.match_id, m.round_no, m.status, m.winner_id, a.player_id AS p1, pa.username AS u1, b.player_id AS p2, pb.username AS u2,
                       a.rating_change AS c1, b.rating_change AS c2
                FROM matches m
                JOIN match_participants a ON a.match_id = m.match_id AND a.slot = 1
                JOIN match_participants b ON b.match_id = m.match_id AND b.slot = 2
                JOIN players pa ON pa.player_id = a.player_id JOIN players pb ON pb.player_id = b.player_id
                WHERE m.tournament_id = ? ORDER BY m.round_no DESC, m.match_id', [$id]);
$open = count(array_filter($matches, fn($m) => !in_array($m['status'], ['confirmed', 'cancelled'])));

// Who sat out in each round (registered, but no match in that round)
$byes = [];
for ($r = $t['current_round']; $r >= 1; $r--) {
    $inRound = [];
    foreach ($matches as $m) if ($m['round_no'] == $r) { $inRound[] = $m['p1']; $inRound[] = $m['p2']; }
    foreach ($standings as $s) if (!in_array($s['player_id'], $inRound)) $byes[$r] = $s['username'];
}

page_header($t['name']);
?>
<p><?= badge_status($t['status']) ?> · round <?= $t['current_round'] ?> of <?= $t['total_rounds'] ?> · <?= count($standings) ?> players
  · <a href="tournaments.php">all tournaments</a></p>

<?php if (is_admin() && $t['status'] !== 'finished'): ?>
<div class="card p-3 mb-4 d-flex flex-row gap-2 align-items-center">
  <form method="post"><button name="action" value="round" class="btn btn-primary" <?= $t['current_round'] >= $t['total_rounds'] || $open ? 'disabled' : '' ?>>
    <?= $t['current_round'] ? 'Generate next round' : 'Start tournament (round 1)' ?></button></form>
  <form method="post"><button name="action" value="finish" class="btn btn-outline-success" <?= $t['current_round'] < $t['total_rounds'] || $open ? 'disabled' : '' ?>>Finish tournament</button></form>
  <span class="small text-muted"><?= $open ? "$open match(es) of the current round still open." : 'All matches of the current round are finished.' ?></span>
</div>
<?php endif ?>

<div class="row g-4">
  <div class="col-lg-5">
    <h5>Standings</h5>
    <table class="table table-sm">
      <thead><tr><th>#</th><th>Player</th><th>Deck</th><th>Pts</th><th>Played</th><th>Byes</th><th>Rating</th></tr></thead>
      <tbody>
      <?php foreach ($standings as $i => $s): ?>
        <tr class="<?= $s['player_id'] == $me['player_id'] ? 'table-primary' : '' ?>">
          <td><?= $i + 1 ?><?= $t['status'] === 'finished' && $i === 0 ? ' 🏆' : '' ?></td><td><?= h($s['username']) ?></td>
          <td class="small"><?= h($s['deck_name']) ?> (<?= h($s['hero']) ?>)</td><td><b><?= $s['points'] ?></b></td><td><?= $s['played'] ?></td><td><?= $s['byes'] ?: '' ?></td><td><?= $s['rating'] ?></td></tr>
      <?php endforeach ?>
      </tbody>
    </table>
  </div>
  <div class="col-lg-7">
    <h5>Pairings</h5>
    <table class="table table-sm align-middle">
      <thead><tr><th>Round</th><th>#</th><th>Player 1</th><th>Player 2</th><th>Status</th><?php if (is_admin()): ?><th></th><?php endif ?></tr></thead>
      <tbody>
      <?php foreach ($matches as $m):
          $fmt = fn($pid, $u, $c) => ($m['winner_id'] == $pid ? '<b>' . h($u) . '</b> 🏆' : h($u)) . ($c !== null ? ' <span class="small ' . ($c >= 0 ? 'text-success' : 'text-danger') . '">' . ($c >= 0 ? '+' : '') . $c . '</span>' : ''); ?>
        <tr><td>R<?= $m['round_no'] ?></td><td><a href="match.php?id=<?= $m['match_id'] ?>"><?= $m['match_id'] ?></a></td>
          <td><?= $fmt($m['p1'], $m['u1'], $m['c1']) ?></td><td><?= $fmt($m['p2'], $m['u2'], $m['c2']) ?></td><td><?= badge_status($m['status']) ?></td>
          <?php if (is_admin()): ?><td><?php if (!in_array($m['status'], ['confirmed', 'cancelled'])): ?>
            <form method="post" onsubmit="return confirm('Cancel match #<?= (int)$m['match_id'] ?>? It will not count.')">
              <input type="hidden" name="match_id" value="<?= (int)$m['match_id'] ?>">
              <button name="action" value="cancel" class="btn btn-sm btn-outline-secondary">Cancel</button></form>
          <?php endif ?></td><?php endif ?></tr>
      <?php endforeach ?>
      <?php foreach ($byes as $r => $u): ?>
        <tr><td>R<?= $r ?></td><td></td><td><b><?= h($u) ?></b></td><td class="text-muted">bye, +1 point</td><td></td><?php if (is_admin()): ?><td></td><?php endif ?></tr>
      <?php endforeach ?>
      <?php if (!$matches): ?><tr><td colspan="5" class="text-muted">No rounds yet.</td></tr><?php endif ?>
      </tbody>
    </table>
  </div>
</div>
<?php page_footer();
