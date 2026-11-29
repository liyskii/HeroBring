<?php
require_once __DIR__ . '/lib/layout.php';

if (me()) redirect('index.php');

if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    $user = one('SELECT player_id, password_hash FROM players WHERE username = ?', [post('username', '')]);
    if ($user && password_verify(post('password', ''), $user['password_hash'])) {
        session_regenerate_id(true);
        $_SESSION['player_id'] = $user['player_id'];
        redirect('index.php');
    }
    flash('danger', 'Wrong username or password.');
    redirect('login.php');
}

page_header('Log in');
?>
<div class="row justify-content-center">
  <div class="col-md-5">
    <div class="card p-4">
      <?= icon('swords-emblem', 'hb-login-crest') ?>
      <form method="post">
        <div class="mb-3"><label class="form-label">Username</label>
          <input name="username" class="form-control" required autofocus></div>
        <div class="mb-3"><label class="form-label">Password</label>
          <input name="password" type="password" class="form-control" required></div>
        <button class="btn btn-primary w-100">Enter the realm</button>
      </form>
      <p class="mt-3 mb-0 text-center">No account? <a href="register.php">Register</a></p>
    </div>
    <div class="card p-3 mt-3 small text-muted">
      Demo accounts: <b>admin / admin123</b> (administrator), <b>alice / pass123</b>, <b>bob / pass123</b> (players).
    </div>
  </div>
</div>
<?php page_footer();
