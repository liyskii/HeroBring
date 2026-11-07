'use strict';
require('dotenv').config();

const config = {
  port: Number(process.env.PORT || 3000),
  host: process.env.HOST || '0.0.0.0',
  db: {
    host: process.env.DB_HOST || '127.0.0.1',
    port: Number(process.env.DB_PORT || 3306),
    user: process.env.DB_USER || 'root',
    password: process.env.DB_PASSWORD || '',
    database: process.env.DB_NAME || 'herobring',
  },
  cookieSecure: process.env.COOKIE_SECURE === 'true',
  sessionDays: 30,
  crApi: {
    token: process.env.CR_API_TOKEN || '',
    base: (process.env.CR_API_BASE || 'https://api.clashroyale.com/v1').replace(/\/$/, ''),
  },
};

module.exports = config;
