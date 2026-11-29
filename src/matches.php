<?php
require_once __DIR__ . '/lib/layout.php';
$me = require_login();
$pid = (int)$me['player_id'];

handle_post(function () use ($pid) {
    $mid = (int)post('match_id');
    switch (post('action')) {
        case 'challenge':
            $id = create_challenge($pid, (int)post('opponent_id'), (int)post('deck_id'));
            return "Challenge #$id sent. The match starts when your opponent accepts.";
        case 'accept':
            accept_challenge($mid, $pid, (int)post('deck_id'));
            return "Challenge #$mid accepted. Play the match and report the result.";
        case 'decline':
            decline_challenge($mid, $pid);
            return "Challenge #$mid declined.";
        case 'report':
            report_result($mid, $pid, (int)post('winner_id'));
            return "Result of match #$mid submitted. It counts after your opponent confirms (or automatically after " . AUTO_CONFIRM_HOURS . 'h).';
        case 'confirm':
            confirm_result($mid, $pid);
            return "Result of match #$mid confirmed.";
        case 'dispute':
            dispute_result($mid, $pid);
            return "Match #$mid sent to an administrator for review.";
    }
}, back_url('matches.php'));

$todo = my_matches($pid, "(m.status = 'challenged' AND me.slot = 2) OR m.status IN ('scheduled','accepted')
                          OR (m.status = 'pending' AND m.reported_by <> me.player_id)");
$waiting = my_matches($pid, "(m.status = 'challenged' AND me.slot = 1) OR (m.status = 'pending' AND m.reported_by = me.player_id) OR m.status = 'disputed'");
$history = my_matches($pid, "m.status IN ('confirmed','declined','cancelled')");
$players = all("SELECT player_id, username, rating FROM players WHERE role = 'player' AND player_id <> ? ORDER BY username", [$pid]);

page_header('Matches');
?>
<div class="card p-3 mb-4">
  <h5>Challenge a player (casual match)</h5>
  <form method="post" class="row g-2 align-items-center">
    <input type="hidden" name="action" value="challenge">
    <div class="col-md-4"><select name="opponent_id" class="form-select form-select-sm">
      <?php foreach ($players as $p): ?><option value="<?= $p['player_id'] ?>"><?= h($p['username']) ?> (<?= $p['rating'] ?>)</option><?php endforeach ?>
    </select></div>
    <div class="col-md-4"><?= deck_select($pid) ?></div>
    <div class="col-md-2"><button class="btn btn-sm btn-primary w-100">Send challenge</button></div>
  </form>
  <div class="small text-muted mt-2">Casual matches count in your personal and card statistics but do not change your rating. Ranked matches are created by tournaments.</div>
</div>

<div class="card p-3 mb-4"><h5>Action needed</h5><?php match_table($todo, $pid); ?></div>
<div class="card p-3 mb-4"><h5>Waiting for others</h5><?php match_table($waiting, $pid); ?></div>
<div class="card p-3"><h5>History</h5><?php match_table($history, $pid, false); ?></div>
<?php page_footer();
