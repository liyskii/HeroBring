<?php
require_once __DIR__ . '/lib/db.php';
$_SESSION = [];
session_destroy();
header('Location: login.php');
