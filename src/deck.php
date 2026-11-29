<?php
require_once __DIR__ . '/lib/layout.php';
$me = require_login();
$pid = (int)$me['player_id'];
$id = (int)($_GET['id'] ?? 0);

$deck = one('SELECT * FROM v_deck_validity WHERE deck_id = ? AND player_id = ?', [$id, $pid]);
if (!$deck) { flash('danger', 'Deck not found.'); redirect('decks.php'); }

handle_post(function () use ($id, $pid) {
    switch (post('action')) {
        case 'add':
            add_card_to_deck($id, $pid, (int)post('card_id'));
            return null;
        case 'remove':
            q('DELETE dc FROM deck_cards dc JOIN decks d ON d.deck_id = dc.deck_id
               WHERE dc.deck_id = ? AND d.player_id = ? AND dc.card_id = ?', [$id, $pid, (int)post('card_id')]);
            return null;
        case 'rename':
            q('UPDATE decks SET deck_name = ? WHERE deck_id = ? AND player_id = ?', [post('deck_name', ''), $id, $pid]);
            return 'Deck renamed.';
    }
}, "deck.php?id=$id");

$in = all('SELECT dc.slot_number, vc.*, pc.card_level
           FROM deck_cards dc
           JOIN v_card_current vc ON vc.card_id = dc.card_id
           LEFT JOIN player_cards pc ON pc.card_id = dc.card_id AND pc.player_id = ?
           WHERE dc.deck_id = ? ORDER BY dc.slot_number', [$pid, $id]);
// Owned, active cards that fit the hero's faction and are not yet in the deck
$avail = all("SELECT vc.*, pc.card_level FROM player_cards pc
              JOIN v_card_current vc ON vc.card_id = pc.card_id
              WHERE pc.player_id = ? AND vc.is_active = 1 AND vc.faction IN ('Neutral', ?)
                AND vc.card_id NOT IN (SELECT card_id FROM deck_cards WHERE deck_id = ?)
              ORDER BY vc.mana_cost, vc.name", [$pid, $deck['hero_faction'], $id]);
$problems = deck_problems($id);

page_header('Deck: ' . $deck['deck_name']);
?>
<p>Hero: <b><?= h($deck['hero_name']) ?></b> <?= badge_faction($deck['hero_faction']) ?> · <?= count($in) ?>/<?= DECK_SIZE ?> cards · average cost <?= $deck['avg_mana_cost'] ?? '–' ?>
  · <a href="decks.php">back to decks</a></p>
<?php if ($problems): ?>
  <div class="alert alert-warning py-2"><b>Not ready:</b> <?= h(implode(' ', $problems)) ?></div>
<?php else: ?>
  <div class="alert alert-success py-2">Deck is valid and can be used in matches and tournaments.</div>
<?php endif ?>

<div class="row g-4">
  <div class="col-lg-6">
    <h5>In deck</h5>
    <table class="table table-sm align-middle">
      <thead><tr><th>#</th><th>Card</th><th>Cost</th><th>ATK/HP</th><th>Lvl</th><th></th></tr></thead>
      <tbody>
      <?php foreach ($in as $c): ?>
        <tr><td><?= $c['slot_number'] ?></td><td><b><?= h($c['name']) ?></b> <?= badge_rarity($c['rarity']) ?></td>
          <td><span class="mana"><?= $c['mana_cost'] ?></span></td><td><?= $c['attack_power'] ?>/<?= $c['health'] ?></td><td><?= $c['card_level'] ?? '–' ?></td>
          <td><form method="post"><input type="hidden" name="card_id" value="<?= $c['card_id'] ?>"><button name="action" value="remove" class="btn btn-sm btn-outline-danger">Remove</button></form></td></tr>
      <?php endforeach ?>
      </tbody>
    </table>
    <form method="post" class="d-flex gap-2 mt-3">
      <input name="deck_name" class="form-control form-control-sm" value="<?= h($deck['deck_name']) ?>" maxlength="50">
      <button name="action" value="rename" class="btn btn-sm btn-outline-secondary">Rename</button>
    </form>
  </div>
  <div class="col-lg-6">
    <h5>Available cards <span class="small text-muted">(Neutral + <?= h($deck['hero_faction']) ?>, owned)</span></h5>
    <table class="table table-sm align-middle">
      <thead><tr><th>Card</th><th>Cost</th><th>ATK/HP</th><th>Lvl</th><th></th></tr></thead>
      <tbody>
      <?php foreach ($avail as $c): ?>
        <tr><td><b><?= h($c['name']) ?></b> <?= badge_rarity($c['rarity']) ?> <?= badge_faction($c['faction']) ?></td>
          <td><span class="mana"><?= $c['mana_cost'] ?></span></td><td><?= $c['attack_power'] ?>/<?= $c['health'] ?></td><td><?= $c['card_level'] ?></td>
          <td><form method="post"><input type="hidden" name="card_id" value="<?= $c['card_id'] ?>"><button name="action" value="add" class="btn btn-sm btn-success" <?= count($in) >= DECK_SIZE ? 'disabled' : '' ?>>Add</button></form></td></tr>
      <?php endforeach ?>
      </tbody>
    </table>
  </div>
</div>
<?php page_footer();
