<?php
require_once __DIR__ . '/lib/layout.php';
$me = require_login();
$pid = (int)$me['player_id'];

handle_post(function () use ($pid) {
    $got = open_pack($pid);
    return 'Card pack opened: ' . implode(', ', $got) . '.';
}, 'collection.php');

$cards = all('SELECT vc.*, pc.card_level, pc.unlocked_at,
                     (SELECT COUNT(*) FROM deck_cards dc JOIN decks d ON d.deck_id = dc.deck_id
                      WHERE d.player_id = pc.player_id AND dc.card_id = pc.card_id) AS in_decks
              FROM player_cards pc JOIN v_card_current vc ON vc.card_id = pc.card_id
              WHERE pc.player_id = ?
              ORDER BY vc.faction, vc.mana_cost, vc.name', [$pid]);
$missing = val('SELECT COUNT(*) FROM cards c WHERE c.is_active = 1
                AND NOT EXISTS (SELECT 1 FROM player_cards pc WHERE pc.card_id = c.card_id AND pc.player_id = ?)', [$pid]);

page_header('My collection');
?>
<div class="d-flex align-items-center gap-3 mb-3">
  <form method="post"><button class="btn btn-warning">🎁 Open a card pack (<?= PACK_SIZE ?> cards)</button></form>
  <span class="text-muted small">New cards are unlocked; cards you already own gain +1 level. <?= $missing ?> active card(s) still missing.</span>
</div>
<table class="table table-sm align-middle">
  <thead><tr><th>Card</th><th>Rarity</th><th>Faction</th><th>Type</th><th>Cost</th><th>ATK</th><th>HP</th><th>Level</th><th>In decks</th><th>Unlocked</th></tr></thead>
  <tbody>
  <?php foreach ($cards as $c): ?>
    <tr class="<?= $c['is_active'] ? '' : 'text-muted' ?>">
      <td><b><?= h($c['name']) ?></b><?= $c['is_active'] ? '' : ' <span class="badge text-bg-secondary">archived</span>' ?></td>
      <td><?= badge_rarity($c['rarity']) ?></td><td><?= badge_faction($c['faction']) ?></td><td><?= h($c['card_type']) ?></td>
      <td><span class="mana"><?= $c['mana_cost'] ?></span></td><td><?= $c['attack_power'] ?></td><td><?= $c['health'] ?></td>
      <td><?= $c['card_level'] ?></td><td><?= $c['in_decks'] ?></td><td class="small"><?= h(substr($c['unlocked_at'], 0, 10)) ?></td>
    </tr>
  <?php endforeach ?>
  </tbody>
</table>
<?php page_footer();
