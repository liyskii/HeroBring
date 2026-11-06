'use strict';
const crypto = require('crypto');
const bcrypt = require('bcryptjs');
const db = require('../db');
const config = require('../config');

const COOKIE = 'hb_session';

function hashToken(token) {
  return crypto.createHash('sha256').update(token).digest('hex');
}

class ValidationError extends Error {
  constructor(message) {
    super(message);
    this.status = 400;
    this.expose = true;
  }
}

function normalizeTag(tag) {
  if (!tag) return null;
  const t = String(tag).trim().toUpperCase().replace(/^#?/, '#').replace(/O/g, '0');
  return t === '#' ? null : t;
}

async function register({ username, email, password, gameTag, city }) {
  username = String(username || '').trim();
  email = String(email || '').trim().toLowerCase();
  if (!/^[A-Za-z0-9_.-]{3,32}$/.test(username)) {
    throw new ValidationError('Username: 3–32 characters, letters, digits, _ . -');
  }
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) throw new ValidationError('Enter a valid email address');
  if (!password || password.length < 8) throw new ValidationError('Password must be at least 8 characters');
  const tag = normalizeTag(gameTag);
  if (tag && !/^#[0289PYLQGRJCUV]{3,14}$/.test(tag)) {
    throw new ValidationError('Player tag looks wrong: it uses only 0289PYLQGRJCUV, e.g. #2PP8QL');
  }
  const hash = await bcrypt.hash(password, 10);
  try {
    const res = await db.query(
      'INSERT INTO Users (username, email, password_hash, game_tag, city) VALUES (?, ?, ?, ?, ?)',
      [username, email, hash, tag, city ? String(city).trim() : null],
    );
    return res.insertId;
  } catch (err) {
    if (err.code === 'ER_DUP_ENTRY') {
      if (/username/.test(err.message)) throw new ValidationError('That username is taken');
      if (/email/.test(err.message)) throw new ValidationError('An account with that email already exists');
      if (/game_tag/.test(err.message)) throw new ValidationError('That player tag is already linked to an account');
    }
    throw err;
  }
}

async function login(usernameOrEmail, password) {
  const u = await db.one(
    'SELECT user_id, password_hash, is_active FROM Users WHERE username = ? OR email = ?',
    [String(usernameOrEmail || '').trim(), String(usernameOrEmail || '').trim().toLowerCase()],
  );
  // compare even when the user is missing, so timing does not reveal accounts
  const ok = await bcrypt.compare(String(password || ''), u ? u.password_hash : '$2a$10$invalidinvalidinvalidinvalidinvalidinvalidinvalidinva');
  if (!u || !ok || !u.is_active) throw new ValidationError('Wrong username or password');
  return createSession(u.user_id);
}

async function createSession(userId) {
  const token = crypto.randomBytes(32).toString('base64url');
  await db.query(
    'INSERT INTO Sessions (token_hash, user_id, expires_at) VALUES (?, ?, UTC_TIMESTAMP() + INTERVAL ? DAY)',
    [hashToken(token), userId, config.sessionDays],
  );
  await db.query('UPDATE Users SET last_login_at = UTC_TIMESTAMP() WHERE user_id = ?', [userId]);
  await db.query('DELETE FROM Sessions WHERE expires_at < UTC_TIMESTAMP()');
  return token;
}

async function destroySession(token) {
  if (token) await db.query('DELETE FROM Sessions WHERE token_hash = ?', [hashToken(token)]);
}

function parseCookies(header) {
  const out = {};
  for (const part of String(header || '').split(';')) {
    const i = part.indexOf('=');
    if (i > 0) out[part.slice(0, i).trim()] = decodeURIComponent(part.slice(i + 1).trim());
  }
  return out;
}

function setSessionCookie(res, token) {
  res.cookie(COOKIE, token, {
    httpOnly: true,
    sameSite: 'lax',
    secure: config.cookieSecure,
    maxAge: config.sessionDays * 86400 * 1000,
    path: '/',
  });
}

/** Express middleware: loads req.user from the session cookie. */
async function loadUser(req, res, next) {
  try {
    req.cookies = parseCookies(req.headers.cookie);
    const token = req.cookies[COOKIE];
    req.user = null;
    if (token) {
      req.user = await db.one(
        `SELECT u.user_id, u.username, u.role, u.current_rating, u.game_tag
           FROM Sessions s JOIN Users u ON u.user_id = s.user_id
          WHERE s.token_hash = ? AND s.expires_at > UTC_TIMESTAMP() AND u.is_active`,
        [hashToken(token)],
      );
    }
    res.locals.me = req.user;
    next();
  } catch (err) {
    next(err);
  }
}

function requireUser(req, res, next) {
  if (req.user) return next();
  if (req.path.startsWith('/api/') || req.originalUrl.startsWith('/api/')) {
    return res.status(401).json({ error: 'Sign in required' });
  }
  res.redirect('/login?next=' + encodeURIComponent(req.originalUrl));
}

function requireAdmin(req, res, next) {
  if (req.user && req.user.role === 'admin') return next();
  res.status(403).render('error', { title: 'Forbidden', message: 'Admins only.' });
}

module.exports = {
  COOKIE, ValidationError, register, login, createSession, destroySession,
  setSessionCookie, loadUser, requireUser, requireAdmin, normalizeTag,
};
