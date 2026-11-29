<?php
require_once __DIR__ . '/lib/layout.php';
$me = require_login();
$pid = (int)$me['player_id'];

handle_post(function () use ($me, $pid) {
    if (post('action') === 'create') {
        require_admin();
        $rounds = (int)post('total_rounds', 3);
        q('INSERT INTO tournaments (name, total_rounds, created_by) VALUES (?, ?, ?)', [post('name', ''), $rounds, $pid]);
        return 'Tournament created. Players can register now.';
    }
    if (post('action') === 'register') {
        register_for_tournament((int)post('tournament_id'), $pid, (int)post('deck_id'));
        return 'You are registered.';
    }
}, 'tournaments.php');

$list = all('SELECT t.*, COUNT(tp.player_id) AS players,
                    MAX(tp.player_id = ?) AS joined
             FROM tournaments t LEFT JOIN tournament_players tp ON tp.tournament_id = t.tournament_id
             GROUP BY t.tournament_id ORDER BY FIELD(t.status, "running", "registration", "finished"), t.created_at DESC', [$pid]);

page_header('Tournaments');
?>
<p class="text-muted">Ranked play happens only in tournaments: the system pairs players every round (Swiss system), players report results, opponents confirm, ratings change.</p>
<?php if (is_admin()): ?>
<div class="card p-3 mb-4">
  <h5>Create tournament</h5>
  <form method="post" class="row g-2">
    <input type="hidden" name="action" value="create">
    <div class="col-md-6"><input name="name" class="form-control" placeholder="Tournament name" required maxlength="100"></div>
    <div class="col-md-3"><input name="total_rounds" type="number" min="1" max="10" value="3" class="form-control"></div>
    <div class="col-md-3"><button class="btn btn-primary w-100">Create</button></div>
  </form>
</div>
<?php endif ?>

<table class="table align-middle">
  <thead><tr><th>Tournament</th><th>Status</th><th>Round</th><th>Players</th><th></th></tr></thead>
  <tbody>
  <?php foreach ($list as $t): ?>
    <tr>
      <td><a href="tournament.php?id=<?= $t['tournament_id'] ?>"><b><?= h($t['name']) ?></b></a></td>
      <td><?= badge_status($t['status']) ?></td>
      <td><?= $t['current_round'] ?>/<?= $t['total_rounds'] ?></td>
      <td><?= $t['players'] ?></td>
      <td>
        <?php if ($t['status'] === 'registration' && !$t['joined'] && !is_admin()): ?>
          <form method="post" class="d-flex gap-1"><input type="hidden" name="action" value="register"><input type="hidden" name="tournament_id" value="<?= $t['tournament_id'] ?>">
            <?= deck_select($pid) ?><button class="btn btn-sm btn-success">Register</button></form>
        <?php elseif ($t['joined']): ?><span class="badge text-bg-success">registered</span><?php endif ?>
      </td>
    </tr>
  <?php endforeach ?>
  </tbody>
</table>
<?php page_footer();
