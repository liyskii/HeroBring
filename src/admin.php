<?php
require_once __DIR__ . '/lib/layout.php';
$me = require_admin();
$aid = (int)$me['player_id'];

handle_post(function () use ($aid) {
    switch (post('action')) {
        case 'resolve':
            resolve_dispute((int)post('match_id'), post('decision'));
            return 'Dispute resolved.';
        case 'auto_confirm':
            return auto_confirm() . ' pending result(s) auto-confirmed.';
        case 'add_card':
            tx(function () {
                q('INSERT INTO cards (name, card_type, rarity, faction) VALUES (?, ?, ?, ?)',
                  [post('name', ''), post('card_type'), post('rarity'), post('faction')]);
                q('INSERT INTO card_versions (card_id, version_id, mana_cost, attack_power, health) VALUES (?, ?, ?, ?, ?)',
                  [db()->lastInsertId(), current_version(), (int)post('mana_cost'), (int)post('attack_power'), (int)post('health')]);
            });
            return 'Card added to the catalog.';
        case 'archive':
        case 'restore':
            q('UPDATE cards SET is_active = ? WHERE card_id = ?', [post('action') === 'restore' ? 1 : 0, (int)post('card_id')]);
            return post('action') === 'archive'
                ? 'Card archived: it can no longer be added to decks; match history is kept.'
                : 'Card restored.';
        case 'publish':
            // New balance version: insert card_versions rows only for cards whose stats changed
            $changed = tx(function () use ($aid) {
                q('INSERT INTO balance_versions (version_name, notes, published_by) VALUES (?, ?, ?)',
                  [post('version_name', ''), post('notes', ''), $aid]);
                $vid = (int) db()->lastInsertId();
                $n = 0;
                foreach (all('SELECT * FROM v_card_current') as $c) {
                    $new = [(int)($_POST['cost'][$c['card_id']] ?? $c['mana_cost']),
                            (int)($_POST['atk'][$c['card_id']] ?? $c['attack_power']),
                            (int)($_POST['hp'][$c['card_id']] ?? $c['health'])];
                    if ($new !== [(int)$c['mana_cost'], (int)$c['attack_power'], (int)$c['health']]) {
                        q('INSERT INTO card_versions (card_id, version_id, mana_cost, attack_power, health) VALUES (?, ?, ?, ?, ?)',
                          [$c['card_id'], $vid, ...$new]);
                        $n++;
                    }
                }
                if ($n === 0) throw new RuleError('No card stats were changed; version not published.');
                return $n;
            });
            return "Balance version published: $changed card(s) changed. Old matches keep their original stats.";
    }
}, 'admin.php' . (isset($_GET['tab']) ? '?tab=' . urlencode($_GET['tab']) : ''));

$tab = $_GET['tab'] ?? 'moderation';
$counts = one("SELECT (SELECT COUNT(*) FROM players WHERE role = 'player') players,
                      (SELECT COUNT(*) FROM cards WHERE is_active = 1) cards,
                      (SELECT COUNT(*) FROM matches WHERE status = 'confirmed') matches,
                      (SELECT COUNT(*) FROM matches WHERE status = 'pending') pending,
                      (SELECT COUNT(*) FROM matches WHERE status = 'disputed') disputed,
                      (SELECT version_name FROM balance_versions ORDER BY version_id DESC LIMIT 1) version");

page_header('Administration');
?>
<div class="row g-3 mb-4">
  <?php foreach (['players' => 'Players', 'cards' => 'Active cards', 'matches' => 'Confirmed matches', 'pending' => 'Pending results', 'disputed' => 'Disputes', 'version' => 'Balance version'] as $k => $label): ?>
    <div class="col-md-2"><div class="card p-3"><div class="text-muted small"><?= $label ?></div><div class="stat <?= $k === 'disputed' && $counts[$k] ? 'text-danger' : '' ?>"><?= h($counts[$k]) ?></div></div></div>
  <?php endforeach ?>
</div>

<ul class="nav nav-tabs mb-3">
  <?php foreach (['moderation' => 'Moderation', 'cards' => 'Cards', 'balance' => 'Publish balance version'] as $k => $label): ?>
    <li class="nav-item"><a class="nav-link <?= $tab === $k ? 'active' : '' ?>" href="?tab=<?= $k ?>"><?= $label ?></a></li>
  <?php endforeach ?>
  <li class="nav-item"><a class="nav-link" href="tournaments.php">Tournaments →</a></li>
</ul>

<?php if ($tab === 'moderation'):
    $disputes = all('SELECT * FROM v_disputed_matches ORDER BY reported_at');
    $sus = all('SELECT * FROM v_suspicious_players ORDER BY currently_disputed + rejected_by_admin DESC'); ?>
  <div class="card p-3 mb-4">
    <h5>Disputed matches</h5>
    <?php if (!$disputes): ?><p class="text-muted mb-0">No disputes. 🎉</p><?php else: ?>
    <table class="table table-sm align-middle">
      <thead><tr><th>#</th><th>Type</th><th>Players</th><th>Claimed winner</th><th>Reported by</th><th>Decision</th></tr></thead>
      <tbody>
      <?php foreach ($disputes as $d): ?>
        <tr><td><a href="match.php?id=<?= $d['match_id'] ?>"><?= $d['match_id'] ?></a></td>
          <td><?= h($d['match_type']) ?> <?= $d['tournament'] ? '<span class="small">' . h($d['tournament']) . ' R' . $d['round_no'] . '</span>' : '' ?></td>
          <td><?= h($d['player1']) ?> vs <?= h($d['player2']) ?></td><td><b><?= h($d['claimed_winner']) ?></b></td>
          <td><?= h($d['reported_by']) ?> <span class="small text-muted"><?= h(substr($d['reported_at'], 0, 16)) ?></span></td>
          <td><form method="post" class="d-flex gap-1"><input type="hidden" name="action" value="resolve"><input type="hidden" name="match_id" value="<?= $d['match_id'] ?>">
            <button name="decision" value="reported" class="btn btn-sm btn-success">Keep result</button>
            <button name="decision" value="swap" class="btn btn-sm btn-warning">Other player won</button>
            <button name="decision" value="cancel" class="btn btn-sm btn-outline-secondary">Cancel match</button></form></td></tr>
      <?php endforeach ?>
      </tbody>
    </table>
    <?php endif ?>
  </div>
  <div class="row g-4">
    <div class="col-md-7"><div class="card p-3">
      <h5>Suspicious players <span class="small text-muted">(2+ disputed or cancelled reports)</span></h5>
      <table class="table table-sm mb-0"><thead><tr><th>Player</th><th>Reports</th><th>Disputed now</th><th>Rejected by admin</th></tr></thead><tbody>
      <?php foreach ($sus as $s): ?><tr><td><?= h($s['username']) ?></td><td><?= $s['reports_made'] ?></td><td><?= $s['currently_disputed'] ?></td><td><?= $s['rejected_by_admin'] ?></td></tr><?php endforeach ?>
      <?php if (!$sus): ?><tr><td colspan="4" class="text-muted">None.</td></tr><?php endif ?>
      </tbody></table>
    </div></div>
    <div class="col-md-5"><div class="card p-3">
      <h5>Auto-confirmation</h5>
      <p class="small">Results not confirmed or disputed within <?= AUTO_CONFIRM_HOURS ?> hours are confirmed automatically (runs on every page load).</p>
      <form method="post"><button name="action" value="auto_confirm" class="btn btn-outline-primary btn-sm">Run now</button></form>
    </div></div>
  </div>

<?php elseif ($tab === 'cards'):
    $cards = all('SELECT vc.*, (SELECT COUNT(*) FROM match_deck_cards m WHERE m.card_id = vc.card_id) AS used FROM v_card_current vc ORDER BY vc.is_active DESC, vc.faction, vc.mana_cost'); ?>
  <div class="card p-3 mb-4">
    <h5>Add card</h5>
    <form method="post" class="row g-2">
      <input type="hidden" name="action" value="add_card">
      <div class="col-md-3"><input name="name" class="form-control form-control-sm" placeholder="Name" required maxlength="50"></div>
      <div class="col-md-2"><select name="card_type" class="form-select form-select-sm"><option>Troop</option><option>Spell</option><option>Artifact</option></select></div>
      <div class="col-md-2"><select name="rarity" class="form-select form-select-sm"><option>Common</option><option>Rare</option><option>Epic</option><option>Legendary</option></select></div>
      <div class="col-md-2"><select name="faction" class="form-select form-select-sm"><option>Fire</option><option>Water</option><option>Earth</option><option>Shadow</option><option>Neutral</option></select></div>
      <div class="col-md-1"><input name="mana_cost" type="number" class="form-control form-control-sm" placeholder="Cost" required></div>
      <div class="col-md-1"><input name="attack_power" type="number" class="form-control form-control-sm" placeholder="ATK" value="0"></div>
      <div class="col-md-1"><input name="health" type="number" class="form-control form-control-sm" placeholder="HP" value="0"></div>
      <div class="col-12"><button class="btn btn-sm btn-primary">Add card</button> <span class="small text-muted">Cost must be 1–10 (CHECK constraint).</span></div>
    </form>
  </div>
  <table class="table table-sm align-middle">
    <thead><tr><th>Card</th><th>Rarity</th><th>Faction</th><th>Type</th><th>Cost</th><th>ATK/HP</th><th>Times played</th><th></th></tr></thead>
    <tbody>
    <?php foreach ($cards as $c): ?>
      <tr class="<?= $c['is_active'] ? '' : 'text-muted' ?>"><td><b><?= h($c['name']) ?></b></td><td><?= badge_rarity($c['rarity']) ?></td><td><?= badge_faction($c['faction']) ?></td>
        <td><?= h($c['card_type']) ?></td><td><?= $c['mana_cost'] ?></td><td><?= $c['attack_power'] ?>/<?= $c['health'] ?></td><td><?= $c['used'] ?></td>
        <td><form method="post"><input type="hidden" name="card_id" value="<?= $c['card_id'] ?>">
          <?= $c['is_active'] ? '<button name="action" value="archive" class="btn btn-sm btn-outline-secondary">Archive</button>'
                              : '<button name="action" value="restore" class="btn btn-sm btn-outline-success">Restore</button>' ?></form></td></tr>
    <?php endforeach ?>
    </tbody>
  </table>

<?php else:
    $cards = all('SELECT * FROM v_card_current WHERE is_active = 1 ORDER BY faction, mana_cost, name');
    $usage = [];
    foreach (all('SELECT card_id, times_played, win_rate FROM v_card_usage') as $u) $usage[$u['card_id']] = $u;
    $history = all('SELECT bv.*, p.username, (SELECT COUNT(*) FROM card_versions cv WHERE cv.version_id = bv.version_id) AS changes
                    FROM balance_versions bv JOIN players p ON p.player_id = bv.published_by ORDER BY bv.version_id DESC'); ?>
  <div class="row g-4">
    <div class="col-lg-8">
      <form method="post" class="card p-3">
        <input type="hidden" name="action" value="publish">
        <h5>New balance version</h5>
        <div class="row g-2 mb-3">
          <div class="col-md-3"><input name="version_name" class="form-control form-control-sm" placeholder="e.g. 1.3" required maxlength="20"></div>
          <div class="col-md-9"><input name="notes" class="form-control form-control-sm" placeholder="Patch notes" maxlength="255"></div>
        </div>
        <p class="small text-muted">Change the numbers you want to rebalance. Only changed cards get a new row in <code>card_versions</code>.</p>
        <table class="table table-sm align-middle">
          <thead><tr><th>Card</th><th>Win rate</th><th>Cost</th><th>ATK</th><th>HP</th></tr></thead>
          <tbody>
          <?php foreach ($cards as $c): $u = $usage[$c['card_id']] ?? null; ?>
            <tr><td><?= h($c['name']) ?> <?= badge_faction($c['faction']) ?></td>
              <td class="small <?= $u && $u['win_rate'] > 60 ? 'text-danger fw-bold' : '' ?>"><?= $u ? $u['win_rate'] . '% (' . $u['times_played'] . ')' : '–' ?></td>
              <td><input name="cost[<?= $c['card_id'] ?>]" type="number" min="1" max="10" value="<?= $c['mana_cost'] ?>" class="form-control form-control-sm" style="width:70px"></td>
              <td><input name="atk[<?= $c['card_id'] ?>]" type="number" min="0" value="<?= $c['attack_power'] ?>" class="form-control form-control-sm" style="width:70px"></td>
              <td><input name="hp[<?= $c['card_id'] ?>]" type="number" min="0" value="<?= $c['health'] ?>" class="form-control form-control-sm" style="width:70px"></td></tr>
          <?php endforeach ?>
          </tbody>
        </table>
        <button class="btn btn-primary">Publish version</button>
      </form>
    </div>
    <div class="col-lg-4">
      <div class="card p-3">
        <h5>Version history</h5>
        <?php foreach ($history as $v): ?>
          <div class="border-bottom py-2"><b><?= h($v['version_name']) ?></b> <span class="small text-muted"><?= h(substr($v['published_at'], 0, 10)) ?> by <?= h($v['username']) ?> · <?= $v['changes'] ?> card(s)</span>
            <div class="small"><?= h($v['notes']) ?></div></div>
        <?php endforeach ?>
      </div>
    </div>
  </div>
<?php endif;
page_footer();
