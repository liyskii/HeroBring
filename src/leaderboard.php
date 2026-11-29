<?php
require_once __DIR__ . '/lib/layout.php';
$me = require_login();

$rows = all('SELECT * FROM v_leaderboard ORDER BY rating DESC, wins DESC, username');
$casual = [];
foreach (all("SELECT * FROM v_player_record WHERE match_type = 'casual'") as $r) $casual[$r['player_id']] = $r;

page_header('Leaderboard');
?>
<p class="text-muted">Rating (Elo, K = <?= ELO_K ?>) changes only in confirmed ranked tournament matches.</p>
<table class="table align-middle">
  <thead><tr><th>#</th><th>Player</th><th>Rating</th><th>Ranked W–L</th><th>Win rate</th><th>Casual W–L</th></tr></thead>
  <tbody>
  <?php foreach ($rows as $i => $r): $c = $casual[$r['player_id']] ?? null; ?>
    <tr class="<?= $r['player_id'] == $me['player_id'] ? 'table-primary' : '' ?>">
      <td><?= [1 => '🥇', 2 => '🥈', 3 => '🥉'][$i + 1] ?? $i + 1 ?></td>
      <td><b><?= h($r['username']) ?></b></td>
      <td><?= $r['rating'] ?></td>
      <td><?= $r['wins'] ?>–<?= $r['losses'] ?></td>
      <td><?= $r['ranked_matches'] ? $r['win_rate'] . '% <span class="small text-muted">(' . $r['ranked_matches'] . ' matches)</span>' : '–' ?></td>
      <td><?= $c ? $c['wins'] . '–' . ($c['matches'] - $c['wins']) : '–' ?></td>
    </tr>
  <?php endforeach ?>
  </tbody>
</table>
<?php page_footer();
