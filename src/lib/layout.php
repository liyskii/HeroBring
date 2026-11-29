<?php
require_once __DIR__ . '/game.php';

/** Inline SVG icon from assets/icons (game-icons.net, CC BY 3.0). */
function icon(string $name, string $class = 'hb-icon'): string
{
    $file = __DIR__ . '/../assets/icons/' . basename($name) . '.svg';
    if (!is_file($file)) return '';
    return str_replace('<svg ', '<svg class="' . h($class) . '" aria-hidden="true" ', file_get_contents($file));
}

function ornament(): string
{
    return '<svg class="hb-ornament" viewBox="0 0 320 18" aria-hidden="true"><path d="M0 9H135M185 9H320" stroke="currentColor" stroke-width="2"/>'
         . '<path d="M160 1l10 8-10 8-10-8z" fill="currentColor"/><path d="M138 9l7-5v10zM182 9l-7-5v10z" fill="currentColor"/></svg>';
}

const PAGE_ICONS = [
    'index.php' => 'castle', 'cards.php' => 'card-pick', 'collection.php' => 'chest', 'decks.php' => 'tied-scroll',
    'deck.php' => 'tied-scroll', 'matches.php' => 'sword-clash', 'match.php' => 'duel', 'tournaments.php' => 'knight-banner',
    'tournament.php' => 'knight-banner', 'leaderboard.php' => 'laurels-trophy', 'stats.php' => 'scales', 'admin.php' => 'crown',
    'login.php' => 'visored-helm', 'register.php' => 'quill-ink',
];

function page_header(string $title): void
{
    $me = me();
    if ($me) {
        $n = auto_confirm();
        if ($n) flash('info', "$n pending result(s) older than " . AUTO_CONFIRM_HOURS . 'h were confirmed automatically.');
    }
    $todo = $me ? (int) val("SELECT COUNT(*) FROM matches m JOIN match_participants mp ON mp.match_id = m.match_id
                              WHERE mp.player_id = ? AND (
                                  (m.status = 'challenged' AND mp.slot = 2) OR
                                  (m.status IN ('scheduled','accepted')) OR
                                  (m.status = 'pending' AND m.reported_by <> mp.player_id))", [$me['player_id']]) : 0;
    $page = basename($_SERVER['SCRIPT_NAME']);
    $nav = [
        'index.php' => 'Home', 'cards.php' => 'Cards', 'collection.php' => 'Collection', 'decks.php' => 'Decks',
        'matches.php' => 'Matches', 'tournaments.php' => 'Tournaments', 'leaderboard.php' => 'Leaderboard',
        'stats.php' => 'Analytics',
    ];
    ?>
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title><?= h($title) ?> · HeroBring</title>
<link rel="stylesheet" href="assets/bootstrap.min.css">
<link rel="stylesheet" href="assets/style.css">
</head>
<body>
<nav class="navbar navbar-expand-lg navbar-dark hb-nav mb-4">
  <div class="container-fluid px-4">
    <a class="navbar-brand" href="index.php"><?= icon('crossed-swords') ?> HeroBring</a>
    <?php if ($me): ?>
    <ul class="navbar-nav me-auto flex-wrap">
      <?php foreach ($nav as $file => $label): ?>
        <li class="nav-item"><a class="nav-link <?= $page === $file ? 'active' : '' ?>" href="<?= $file ?>">
          <?= $label ?><?php if ($file === 'matches.php' && $todo): ?> <span class="badge text-bg-warning"><?= $todo ?></span><?php endif ?>
        </a></li>
      <?php endforeach ?>
      <?php if ($me['role'] === 'admin'): ?>
        <li class="nav-item"><a class="nav-link text-warning <?= $page === 'admin.php' ? 'active' : '' ?>" href="admin.php">Admin</a></li>
      <?php endif ?>
    </ul>
    <span class="navbar-text text-light me-3">
      <?= h($me['username']) ?> <?= $me['role'] === 'admin' ? '<span class="badge text-bg-warning">admin</span>' : '· ' . (int)$me['rating'] ?>
    </span>
    <a class="btn btn-sm btn-outline-light" href="logout.php">Log out</a>
    <?php endif ?>
  </div>
</nav>
<main class="container">
<?php foreach ($_SESSION['flash'] ?? [] as [$type, $msg]): ?>
  <div class="alert alert-<?= h($type) ?> alert-dismissible"><?= h($msg) ?></div>
<?php endforeach; unset($_SESSION['flash']); ?>
<div class="hb-heading"><?= icon(PAGE_ICONS[$page] ?? 'heraldic-sun') ?><h2><?= h($title) ?></h2></div>
<?= ornament() ?>
<?php
}

function page_footer(): void
{
    echo "</main>\n<footer class=\"text-center small pb-4\">HeroBring · ISE3235 Database Design · Team Merry DristMass<br>Icons: <a href=\"https://game-icons.net\">game-icons.net</a> (CC BY 3.0)</footer>\n</body>\n</html>";
}

/** <select> of the player's decks; only valid decks are selectable. */
function deck_select(int $playerId, string $name = 'deck_id'): string
{
    $decks = all('SELECT deck_id, deck_name, hero_name, is_valid FROM v_deck_validity WHERE player_id = ? ORDER BY deck_name', [$playerId]);
    $html = '<select name="' . $name . '" class="form-select form-select-sm" required>';
    foreach ($decks as $d) {
        $html .= '<option value="' . $d['deck_id'] . '"' . ($d['is_valid'] ? '' : ' disabled') . '>'
               . h($d['deck_name'] . ' (' . $d['hero_name'] . ')') . ($d['is_valid'] ? '' : ' – invalid') . '</option>';
    }
    return $html . '</select>';
}

/** Matches of one player with the opponent's name (optionally filtered by SQL condition on m.*). */
function my_matches(int $playerId, string $where = '1', int $limit = 200): array
{
    return all("SELECT m.*, t.name AS tournament, me.slot, me.rating_change, op.username AS opponent, opp.player_id AS opponent_id,
                       w.username AS winner
                FROM matches m
                JOIN match_participants me  ON me.match_id = m.match_id AND me.player_id = ?
                JOIN match_participants opp ON opp.match_id = m.match_id AND opp.player_id <> ?
                JOIN players op ON op.player_id = opp.player_id
                LEFT JOIN players w ON w.player_id = m.winner_id
                LEFT JOIN tournaments t ON t.tournament_id = m.tournament_id
                WHERE ($where)
                ORDER BY COALESCE(m.reported_at, m.created_at) DESC, m.match_id DESC
                LIMIT $limit", [$playerId, $playerId]);
}

/** Buttons for what the player can do with a match right now. */
function match_actions(array $m, int $playerId): string
{
    $id = (int)$m['match_id'];
    $form = fn($inner) => '<form method="post" action="matches.php" class="d-inline-flex gap-1 align-items-center">'
                        . '<input type="hidden" name="match_id" value="' . $id . '">' . $inner . '</form>';
    switch ($m['status']) {
        case 'challenged':
            if ($m['slot'] == 2) {
                return $form(deck_select($playerId) . '<button name="action" value="accept" class="btn btn-sm btn-success">Accept</button>')
                     . ' ' . $form('<button name="action" value="decline" class="btn btn-sm btn-outline-secondary">Decline</button>');
            }
            return '<span class="text-muted small">waiting for opponent to accept</span>';
        case 'scheduled':
        case 'accepted':
            return $form('<input type="hidden" name="winner_id" value="' . $playerId . '"><button name="action" value="report" class="btn btn-sm btn-success">I won</button>')
                 . ' ' . $form('<input type="hidden" name="winner_id" value="' . (int)$m['opponent_id'] . '"><button name="action" value="report" class="btn btn-sm btn-outline-danger">Opponent won</button>');
        case 'pending':
            if ($m['reported_by'] != $playerId) {
                return $form('<button name="action" value="confirm" class="btn btn-sm btn-success">Confirm</button>'
                           . '<button name="action" value="dispute" class="btn btn-sm btn-outline-danger">Dispute</button>');
            }
            return '<span class="text-muted small">waiting for opponent to confirm</span>';
        case 'disputed':
            return '<span class="text-danger small">under admin review</span>';
    }
    return '';
}

function match_table(array $rows, int $playerId, bool $actions = true): void
{
    if (!$rows) { echo '<p class="text-muted">No matches.</p>'; return; }
    echo '<div class="table-responsive"><table class="table table-sm align-middle"><thead><tr>'
       . '<th>#</th><th>Type</th><th>Opponent</th><th>Status</th><th>Result</th><th>Rating</th><th>Date</th>'
       . ($actions ? '<th>Action</th>' : '') . '</tr></thead><tbody>';
    foreach ($rows as $m) {
        $type = $m['match_type'] === 'ranked'
            ? '<span class="badge text-bg-dark">ranked</span> <span class="small">' . h($m['tournament']) . ' R' . (int)$m['round_no'] . '</span>'
            : '<span class="badge text-bg-light border">casual</span>';
        $result = $m['winner_id'] ? ($m['winner_id'] == $playerId ? '<b class="text-success">Win</b>' : '<b class="text-danger">Loss</b>') : '–';
        if ($m['winner_id'] && $m['status'] !== 'confirmed') $result .= ' <span class="small text-muted">(claimed)</span>';
        $chg = $m['rating_change'] === null ? '' : ($m['rating_change'] >= 0 ? '+' : '') . (int)$m['rating_change'];
        echo '<tr><td><a href="match.php?id=' . $m['match_id'] . '">' . $m['match_id'] . '</a></td><td>' . $type . '</td><td>'
           . h($m['opponent']) . '</td><td>' . badge_status($m['status']) . '</td><td>' . $result . '</td><td>' . $chg . '</td><td class="small">'
           . h(substr($m['reported_at'] ?? $m['created_at'], 0, 16)) . '</td>'
           . ($actions ? '<td>' . match_actions($m, $playerId) . '</td>' : '') . '</tr>';
    }
    echo '</tbody></table></div>';
}
