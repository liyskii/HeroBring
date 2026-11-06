'use strict';
// Splits a .sql file that uses the mysql-client DELIMITER command into
// single statements, so it can be run through mysql2 (which does not know
// DELIMITER). Handles quotes and -- / # / /* */ comments.

function splitSql(text) {
  const statements = [];
  let delimiter = ';';
  let buf = '';
  let i = 0;
  const n = text.length;
  let atLineStart = true;

  while (i < n) {
    // DELIMITER command at the start of a line
    if (atLineStart) {
      const m = /^[ \t]*DELIMITER[ \t]+(\S+)[ \t]*(\r?\n|$)/i.exec(text.slice(i, i + 64));
      if (m) {
        if (buf.trim()) statements.push(buf.trim());
        buf = '';
        delimiter = m[1];
        i += m[0].length;
        continue;
      }
    }
    const ch = text[i];
    atLineStart = false;

    if (ch === '-' && text[i + 1] === '-' && /\s/.test(text[i + 2] || ' ')) {
      const end = text.indexOf('\n', i);
      i = end === -1 ? n : end;
      continue;
    }
    if (ch === '#') {
      const end = text.indexOf('\n', i);
      i = end === -1 ? n : end;
      continue;
    }
    if (ch === '/' && text[i + 1] === '*') {
      const end = text.indexOf('*/', i + 2);
      i = end === -1 ? n : end + 2;
      continue;
    }
    if (ch === "'" || ch === '"' || ch === '`') {
      let j = i + 1;
      while (j < n) {
        if (text[j] === '\\' && ch !== '`') { j += 2; continue; }
        if (text[j] === ch) {
          if (text[j + 1] === ch) { j += 2; continue; }
          break;
        }
        j++;
      }
      buf += text.slice(i, j + 1);
      i = j + 1;
      continue;
    }
    if (text.startsWith(delimiter, i)) {
      if (buf.trim()) statements.push(buf.trim());
      buf = '';
      i += delimiter.length;
      continue;
    }
    if (ch === '\n') atLineStart = true;
    buf += ch;
    i++;
  }
  if (buf.trim()) statements.push(buf.trim());
  return statements;
}

module.exports = { splitSql };
