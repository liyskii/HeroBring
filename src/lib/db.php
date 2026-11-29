<?php
require_once __DIR__ . '/../config.php';

if (PHP_SAPI !== 'cli' && session_status() === PHP_SESSION_NONE) {
    session_start();
}

/** Shared PDO connection. Every query in the project uses prepared statements. */
function db(): PDO
{
    static $pdo = null;
    if ($pdo === null) {
        $dsn = 'mysql:host=' . DB_HOST . ';port=' . DB_PORT . ';dbname=' . DB_NAME . ';charset=utf8mb4';
        try {
            $pdo = new PDO($dsn, DB_USER, DB_PASS, [
                PDO::ATTR_ERRMODE            => PDO::ERRMODE_EXCEPTION,
                PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
                PDO::ATTR_EMULATE_PREPARES   => false,
            ]);
        } catch (PDOException $e) {
            http_response_code(500);
            exit('<h3>Cannot connect to the database.</h3><p>Start MySQL in the XAMPP Control Panel and import '
                . '<code>database/herobring.sql</code> in phpMyAdmin.</p><pre>' . htmlspecialchars($e->getMessage()) . '</pre>');
        }
    }
    return $pdo;
}

/** Run a query and return the statement. */
function q(string $sql, array $params = []): PDOStatement
{
    $st = db()->prepare($sql);
    $st->execute($params);
    return $st;
}

function all(string $sql, array $params = []): array  { return q($sql, $params)->fetchAll(); }
function one(string $sql, array $params = []): ?array { $r = q($sql, $params)->fetch(); return $r === false ? null : $r; }
function val(string $sql, array $params = [])        { return q($sql, $params)->fetchColumn(); }

/** Run $fn inside a transaction; roll back on any error. */
function tx(callable $fn)
{
    $pdo = db();
    $pdo->beginTransaction();
    try {
        $result = $fn();
        $pdo->commit();
        return $result;
    } catch (Throwable $e) {
        $pdo->rollBack();
        throw $e;
    }
}

/** Business-rule violation shown to the user as a friendly message. */
class RuleError extends Exception {}

function h($s): string { return htmlspecialchars((string)$s, ENT_QUOTES, 'UTF-8'); }

function flash(string $type, string $msg): void { $_SESSION['flash'][] = [$type, $msg]; }

function redirect(string $url): void { header('Location: ' . $url); exit; }

function me(): ?array
{
    if (empty($_SESSION['player_id'])) return null;
    static $me = null;
    if ($me === null) {
        $me = one('SELECT player_id, username, email, role, rating FROM players WHERE player_id = ?', [$_SESSION['player_id']]);
    }
    return $me;
}

function require_login(): array
{
    $me = me();
    if (!$me) redirect('login.php');
    return $me;
}

function require_admin(): array
{
    $me = require_login();
    if ($me['role'] !== 'admin') {
        flash('danger', 'Administrator access only.');
        redirect('index.php');
    }
    return $me;
}

function is_admin(): bool { $m = me(); return $m && $m['role'] === 'admin'; }

function post(string $key, $default = null) { return isset($_POST[$key]) ? trim((string)$_POST[$key]) : $default; }

/**
 * Handle a POST action: run $fn, turn RuleError / constraint errors into
 * flash messages, then redirect back (Post/Redirect/Get).
 */
function handle_post(callable $fn, string $back, ?string $errorBack = null): void
{
    if ($_SERVER['REQUEST_METHOD'] !== 'POST') return;
    try {
        $msg = $fn();
        if ($msg) flash('success', $msg);
    } catch (RuleError $e) {
        flash('danger', $e->getMessage());
        $back = $errorBack ?? $back;
    } catch (PDOException $e) {
        $code = $e->errorInfo[1] ?? 0;
        $text = [
            1062 => 'Duplicate entry: this record already exists.',
            1451 => 'This record is used elsewhere and cannot be deleted.',
            1452 => 'Referenced record does not exist.',
            4025 => 'Value violates a CHECK constraint.',
            3819 => 'Value violates a CHECK constraint.',
        ][$code] ?? 'Database error: ' . $e->getMessage();
        flash('danger', $text);
        $back = $errorBack ?? $back;
    }
    redirect($back);
}

function badge_status(string $s): string
{
    $c = [
        'challenged' => 'info', 'accepted' => 'primary', 'scheduled' => 'primary',
        'pending' => 'warning', 'confirmed' => 'success', 'disputed' => 'danger',
        'declined' => 'secondary', 'cancelled' => 'secondary',
        'registration' => 'info', 'running' => 'primary', 'finished' => 'success',
    ][$s] ?? 'secondary';
    return '<span class="badge text-bg-' . $c . '">' . h($s) . '</span>';
}

function badge_rarity(string $r): string
{
    return '<span class="badge rarity-' . strtolower($r) . '">' . h($r) . '</span>';
}

function badge_faction(string $f): string
{
    return '<span class="badge faction-' . strtolower($f) . '">' . h($f) . '</span>';
}

/** Page the form was sent from (same site only), used to return after an action. */
function back_url(string $default): string
{
    $ref = $_SERVER['HTTP_REFERER'] ?? '';
    $path = basename((string) parse_url($ref, PHP_URL_PATH));
    if (!preg_match('/^[a-z_]+\.php$/', $path)) return $default;
    $query = parse_url($ref, PHP_URL_QUERY);
    return $path . ($query ? '?' . $query : '');
}
