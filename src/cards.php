<?php
require_once __DIR__ . '/lib/layout.php';
$me = require_login();

$versions = all('SELECT version_id, version_name FROM balance_versions ORDER BY version_id DESC');
$ver = (int)($_GET['version'] ?? current_version());

// Search filters -> parameterized WHERE clause
$where = ['1'];
$params = [$ver];
if (($s = trim($_GET['name'] ?? '')) !== '') { $where[] = 'c.name LIKE ?'; $params[] = "%$s%"; }
foreach (['rarity', 'faction', 'card_type'] as $f) {
    if (!empty($_GET[$f])) { $where[] = "c.$f = ?"; $params[] = $_GET[$f]; }
}
if (($_GET['cost'] ?? '') !== '') { $where[] = 'cv.mana_cost = ?'; $params[] = (int)$_GET['cost']; }
if (empty($_GET['archived'])) $where[] = 'c.is_active = 1';

// Stats valid in the chosen version: the newest card_versions row with version_id <= chosen version
$cards = all('SELECT c.*, cv.mana_cost, cv.attack_power, cv.health, cv.version_id AS changed_in,
                     (SELECT card_level FROM player_cards pc WHERE pc.card_id = c.card_id AND pc.player_id = ' . (int)$me['player_id'] . ') AS my_level
              FROM cards c
              JOIN card_versions cv ON cv.card_id = c.card_id
              WHERE cv.version_id = (SELECT MAX(version_id) FROM card_versions x WHERE x.card_id = c.card_id AND x.version_id <= ?)
                AND ' . implode(' AND ', $where) . '
              ORDER BY cv.mana_cost, c.name', $params);

$sel = fn($name, $opts) => '<select name="' . $name . '" class="form-select form-select-sm"><option value="">' . ucfirst(str_replace('_', ' ', $name)) . ': any</option>'
    . implode('', array_map(fn($o) => '<option' . (($_GET[$name] ?? '') === $o ? ' selected' : '') . '>' . $o . '</option>', $opts)) . '</select>';

page_header('Card catalog');
?>
<form class="row g-2 mb-3">
  <div class="col-md-3"><input name="name" value="<?= h($_GET['name'] ?? '') ?>" class="form-control form-control-sm" placeholder="Search by name"></div>
  <div class="col-md-2"><?= $sel('rarity', ['Common', 'Rare', 'Epic', 'Legendary']) ?></div>
  <div class="col-md-2"><?= $sel('faction', ['Fire', 'Water', 'Earth', 'Shadow', 'Neutral']) ?></div>
  <div class="col-md-1"><?= $sel('card_type', ['Troop', 'Spell', 'Artifact']) ?></div>
  <div class="col-md-1"><input name="cost" type="number" min="1" max="10" value="<?= h($_GET['cost'] ?? '') ?>" class="form-control form-control-sm" placeholder="Cost"></div>
  <div class="col-md-2"><select name="version" class="form-select form-select-sm">
    <?php foreach ($versions as $v): ?><option value="<?= $v['version_id'] ?>" <?= $v['version_id'] == $ver ? 'selected' : '' ?>>Version <?= h($v['version_name']) ?></option><?php endforeach ?>
  </select></div>
  <div class="col-md-1"><button class="btn btn-sm btn-primary w-100">Filter</button></div>
  <div class="col-12 small"><label><input type="checkbox" name="archived" value="1" <?= !empty($_GET['archived']) ? 'checked' : '' ?>> show archived cards</label></div>
</form>

<p class="text-muted small"><?= count($cards) ?> card(s). Stats shown for the selected balance version.</p>
<div class="row g-3">
<?php foreach ($cards as $c): ?>
  <div class="col-md-3 col-sm-6">
    <div class="game-card f-<?= strtolower($c['faction']) ?> <?= $c['is_active'] ? '' : 'opacity-50' ?>">
      <div class="d-flex justify-content-between align-items-start">
        <b><?= h($c['name']) ?></b><span class="mana"><?= $c['mana_cost'] ?></span>
      </div>
      <div class="my-1"><?= badge_rarity($c['rarity']) ?> <?= badge_faction($c['faction']) ?> <span class="badge text-bg-light border"><?= h($c['card_type']) ?></span></div>
      <div class="small">⚔ <?= $c['attack_power'] ?> &nbsp; ❤ <?= $c['health'] ?></div>
      <div class="small text-muted">
        <?= $c['my_level'] ? 'You own it · level ' . $c['my_level'] : 'Not in your collection' ?>
        <?= $c['is_active'] ? '' : ' · <b>archived</b>' ?>
      </div>
    </div>
  </div>
<?php endforeach ?>
</div>
<?php page_footer();
