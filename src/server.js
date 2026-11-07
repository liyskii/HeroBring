'use strict';
const path = require('path');
const express = require('express');
const config = require('./config');
const db = require('./db');
const auth = require('./services/auth');
const view = require('./lib/view');

const app = express();
app.set('view engine', 'ejs');
app.set('views', path.join(__dirname, 'views'));
app.disable('x-powered-by');
app.set('trust proxy', 'loopback');

app.use((req, res, next) => {
  res.set('X-Content-Type-Options', 'nosniff');
  res.set('Referrer-Policy', 'same-origin');
  res.set('X-Frame-Options', 'DENY');
  next();
});
app.use('/static', express.static(path.join(__dirname, 'public'), { maxAge: '1h' }));
app.use(express.urlencoded({ extended: false, limit: '64kb' }));
app.use(express.json({ limit: '64kb' }));
app.use(auth.loadUser);

// flash messages survive one redirect
app.use((req, res, next) => {
  res.locals.h = view;
  res.locals.path = req.path;
  res.locals.flash = null;
  if (req.cookies.hb_flash) {
    try { res.locals.flash = JSON.parse(req.cookies.hb_flash); } catch (_) { /* ignore */ }
    res.clearCookie('hb_flash');
  }
  res.flash = (type, text) => res.cookie('hb_flash', JSON.stringify({ type, text }), { httpOnly: true, sameSite: 'lax' });
  next();
});

// pending confirmations badge in the header
app.use(async (req, res, next) => {
  res.locals.inboxCount = 0;
  if (req.user && req.method === 'GET' && !req.path.startsWith('/api/')) {
    try {
      const r = await db.one(
        `SELECT COUNT(*) AS n FROM v_pending_confirmations WHERE must_confirm = ?`, [req.user.user_id]);
      res.locals.inboxCount = r.n;
    } catch (err) { return next(err); }
  }
  next();
});

app.use('/api', require('./routes/api'));
app.use('/', require('./routes/web'));

app.use((req, res) => {
  res.status(404).render('error', { title: 'Not found', message: 'There is nothing at this address.' });
});

// eslint-disable-next-line no-unused-vars
app.use((err, req, res, next) => {
  const expected = err.expose || db.isRuleError(err);
  if (!expected) console.error(err);
  const status = expected ? 400 : 500;
  const message = expected ? err.message : 'Something went wrong on our side.';
  if (req.originalUrl.startsWith('/api/')) return res.status(status).json({ error: message });
  res.status(status).render('error', { title: status === 400 ? 'Not allowed' : 'Error', message });
});

if (require.main === module) {
  app.listen(config.port, config.host, () => {
    console.log(`HeroBring on http://${config.host}:${config.port}`);
  });
}

module.exports = app;
