<?php
require_once __DIR__ . '/lib/layout.php';

if (me()) redirect('index.php');

handle_post(function () {
    $u = post('username', '');
    $e = post('email', '');
    $p = post('password', '');
    if (!preg_match('/^[A-Za-z0-9_]{3,50}$/', $u)) throw new RuleError('Username: 3-50 letters, digits or _.');
    if (!filter_var($e, FILTER_VALIDATE_EMAIL))    throw new RuleError('Enter a valid email.');
    if (strlen($p) < 6)                            throw new RuleError('Password must be at least 6 characters.');
    $id = tx(function () use ($u, $e, $p) {
        q('INSERT INTO players (username, email, password_hash) VALUES (?, ?, ?)', [$u, $e, password_hash($p, PASSWORD_DEFAULT)]);
        $id = (int) db()->lastInsertId();
        give_starter_cards($id);
        return $id;
    });
    $_SESSION['player_id'] = $id;
    return 'Welcome to HeroBring! You received the starter collection (all Common cards).';
}, 'index.php', 'register.php');

page_header('Register');
?>
<div class="row justify-content-center">
  <div class="col-md-5">
    <div class="card p-4">
      <form method="post">
        <div class="mb-3"><label class="form-label">Username</label><input name="username" class="form-control" required></div>
        <div class="mb-3"><label class="form-label">Email</label><input name="email" type="email" class="form-control" required></div>
        <div class="mb-3"><label class="form-label">Password</label><input name="password" type="password" class="form-control" required minlength="6"></div>
        <button class="btn btn-primary w-100">Create account</button>
      </form>
      <p class="mt-3 mb-0 text-center"><a href="login.php">Back to log in</a></p>
    </div>
  </div>
</div>
<?php page_footer();
