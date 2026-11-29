<?php
// Database connection settings (XAMPP defaults: user "root", empty password)
const DB_HOST = '127.0.0.1';
const DB_PORT = 3306;
const DB_NAME = 'herobring_db';
const DB_USER = 'root';
const DB_PASS = '';

// Game rules
const DECK_SIZE         = 8;    // cards per deck
const ELO_K             = 32;   // rating change factor
const AUTO_CONFIRM_HOURS = 24;  // pending results are auto-confirmed after this time
const PACK_SIZE         = 3;    // cards per opened pack
