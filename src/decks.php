<?php
require_once __DIR__ . '/lib/layout.php';
$me = require_login();
$pid = (int)$me['player_id'];

handle_post(function () use ($pid) {
    if (post('action') === 'delete') {
        $n = q('DELETE FROM decks WHERE deck_id = ? AND player_id = ?', [(int)post('deck_id'), $pid])->rowCount();
        return $n ? 'Deck deleted. Past matches keep their deck snapshot.' : null;
    }
    $id = create_deck($pid, post('deck_name', ''), (int)post('hero_id'));
    flash('success', 'Deck created. Now add ' . DECK_SIZE . ' cards.');
    redirect("deck.php?id=$id");
}, 'decks.php');

$decks  = all('SELECT * FROM v_deck_validity WHERE player_id = ? ORDER BY deck_name', [$pid]);
$heroes = all('SELECT * FROM heroes ORDER BY faction, name');

page_header('My decks');
?>
<div class="card p-3 mb-4">
  <h5>Create a deck</h5>
  <form method="post" class="row g-2">
    <div class="col-md-4"><input name="deck_name" class="form-control" placeholder="Deck name" required maxlength="50"></div>
    <div class="col-md-5"><select name="hero_id" class="form-select">
      <?php foreach ($heroes as $hr): ?><option value="<?= $hr['hero_id'] ?>"><?= h($hr['name']) ?> (<?= $hr['faction'] ?>) – <?= h($hr['passive_ability']) ?></option><?php endforeach ?>
    </select></div>
    <div class="col-md-3"><button class="btn btn-primary w-100">Create</button></div>
  </form>
  <div class="small text-muted mt-2">Rules: exactly <?= DECK_SIZE ?> different cards, only cards you own, only active cards, cards must be Neutral or match the hero's faction.</div>
</div>

<table class="table align-middle">
  <thead><tr><th>Deck</th><th>Hero</th><th>Cards</th><th>Avg. cost</th><th>Status</th><th></th></tr></thead>
  <tbody>
  <?php foreach ($decks as $d): ?>
    <tr>
      <td><a href="deck.php?id=<?= $d['deck_id'] ?>"><b><?= h($d['deck_name']) ?></b></a></td>
      <td><?= h($d['hero_name']) ?> <?= badge_faction($d['hero_faction']) ?></td>
      <td><?= $d['card_count'] ?>/<?= DECK_SIZE ?></td>
      <td><?= $d['avg_mana_cost'] ?? '–' ?></td>
      <td><?= $d['is_valid'] ? '<span class="badge text-bg-success">valid</span>' : '<span class="badge text-bg-danger">invalid</span>' ?></td>
      <td class="text-end">
        <a class="btn btn-sm btn-outline-primary" href="deck.php?id=<?= $d['deck_id'] ?>">Edit</a>
        <form method="post" class="d-inline" onsubmit="return confirm('Delete this deck?')">
          <input type="hidden" name="deck_id" value="<?= $d['deck_id'] ?>"><button name="action" value="delete" class="btn btn-sm btn-outline-danger">Delete</button>
        </form>
      </td>
    </tr>
  <?php endforeach ?>
  <?php if (!$decks): ?><tr><td colspan="6" class="text-muted">No decks yet.</td></tr><?php endif ?>
  </tbody>
</table>
<?php page_footer();
