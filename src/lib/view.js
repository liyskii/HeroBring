'use strict';
// Formatting helpers available in every template (res.locals.h).

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

function toDate(d) {
  return d instanceof Date ? d : new Date(d);
}

function date(d) {
  if (!d) return '';
  const x = toDate(d);
  return `${x.getUTCDate()} ${MONTHS[x.getUTCMonth()]} ${x.getUTCFullYear()}`;
}

function shortDate(d) {
  if (!d) return '';
  const x = toDate(d);
  return `${x.getUTCDate()} ${MONTHS[x.getUTCMonth()]}`;
}

function dateTime(d) {
  if (!d) return '';
  const x = toDate(d);
  return `${date(x)}, ${String(x.getUTCHours()).padStart(2, '0')}:${String(x.getUTCMinutes()).padStart(2, '0')} UTC`;
}

function ago(d) {
  if (!d) return '';
  const s = Math.round((Date.now() - toDate(d).getTime()) / 1000);
  if (s < 60) return 'just now';
  if (s < 3600) return `${Math.floor(s / 60)} min ago`;
  if (s < 86400) return `${Math.floor(s / 3600)} h ago`;
  if (s < 86400 * 14) return `${Math.floor(s / 86400)} d ago`;
  return shortDate(d);
}

/** Signed number with a real minus sign: +12, −8, 0 */
function delta(n) {
  if (n === null || n === undefined) return '';
  const v = Number(n);
  if (v > 0) return `+${v}`;
  if (v < 0) return `−${Math.abs(v)}`;
  return '0';
}

function deltaClass(n) {
  const v = Number(n);
  return v > 0 ? 'pos' : v < 0 ? 'neg' : 'zero';
}

function pct(x) {
  if (x === null || x === undefined) return '–';
  return `${Math.round(Number(x) * 100)}%`;
}

function roundName(round, rounds, format) {
  if (format !== 'single_elimination') return `Round ${round}`;
  const left = rounds - round;
  if (left === 0) return 'Final';
  if (left === 1) return 'Semifinals';
  if (left === 2) return 'Quarterfinals';
  return `Round of ${2 ** (left + 1)}`;
}

const FORMAT = { single_elimination: 'Single elimination', round_robin: 'Round robin', swiss: 'Swiss' };
const STATUS = {
  registration: 'Registration open', in_progress: 'In progress', completed: 'Completed', cancelled: 'Cancelled',
};

function ordinal(n) {
  if (!n) return '';
  const s = ['th', 'st', 'nd', 'rd'];
  const v = n % 100;
  return n + (s[(v - 20) % 10] || s[v] || s[0]);
}

/**
 * Server-rendered SVG line chart of rating history.
 * points: [{rating_after, played_at|created_at}]
 */
function ratingChart(history, { width = 680, height = 180 } = {}) {
  const values = [1000, ...history.map((e) => e.rating_after)];
  if (values.length < 2) return '';
  const pad = { l: 40, r: 8, t: 10, b: 20 };
  const min = Math.floor((Math.min(...values) - 10) / 50) * 50;
  const max = Math.ceil((Math.max(...values) + 10) / 50) * 50;
  const w = width - pad.l - pad.r;
  const hgt = height - pad.t - pad.b;
  const x = (i) => pad.l + (i / (values.length - 1)) * w;
  const y = (v) => pad.t + (1 - (v - min) / (max - min)) * hgt;
  const path = values.map((v, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)},${y(v).toFixed(1)}`).join('');
  const ticks = [];
  const step = (max - min) / 50 > 6 ? 100 : 50;
  for (let v = min; v <= max; v += step) ticks.push(v);
  const grid = ticks.map((v) => `<line x1="${pad.l}" x2="${width - pad.r}" y1="${y(v).toFixed(1)}" y2="${y(v).toFixed(1)}" class="grid${v === 1000 ? ' base' : ''}"/>`
    + `<text x="${pad.l - 6}" y="${(y(v) + 4).toFixed(1)}" text-anchor="end">${v}</text>`).join('');
  const last = values[values.length - 1];
  return `<svg class="chart" viewBox="0 0 ${width} ${height}" role="img" aria-label="Rating history from 1000 to ${last} over ${values.length - 1} rated events">`
    + grid
    + `<path d="${path}" class="line"/>`
    + `<circle cx="${x(values.length - 1).toFixed(1)}" cy="${y(last).toFixed(1)}" r="3" class="dot"/>`
    + `<text x="${pad.l}" y="${height - 4}">start</text><text x="${width - pad.r}" y="${height - 4}" text-anchor="end">${values.length - 1} events</text>`
    + '</svg>';
}

module.exports = { date, shortDate, dateTime, ago, delta, deltaClass, pct, roundName, FORMAT, STATUS, ordinal, ratingChart };
