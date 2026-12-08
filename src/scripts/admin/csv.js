// CSV for admin exports. Plain JavaScript so node:test can load it directly
// (tests/unit/csv.test.mjs).

// Spreadsheet apps run a cell that starts with one of these as a formula.
// A leading apostrophe makes them show it as text instead.
const FORMULA = /^[=+\-@\t\r]/;

/** One cell: text, escaped and quoted when needed. */
export function csvCell(value) {
  if (value === null || value === undefined) return '';
  let text;
  if (typeof value === 'string') {
    text = FORMULA.test(value) ? `'${value}` : value;
  } else if (typeof value === 'number' || typeof value === 'boolean') {
    text = String(value);
  } else {
    text = JSON.stringify(value);
    if (FORMULA.test(text)) text = `'${text}`;
  }
  return /[",\r\n]/.test(text) ? `"${text.replace(/"/g, '""')}"` : text;
}

/** A whole file: header row, then one line per row. Starts with a BOM so Excel reads UTF-8. */
export function toCsv(columns, rows) {
  const lines = [columns.map(csvCell).join(',')];
  for (const row of rows) lines.push(row.map(csvCell).join(','));
  return '﻿' + lines.join('\r\n') + '\r\n';
}

/** dsc-contacts-2026-12-08.csv */
export function csvName(kind, date = new Date()) {
  const day = date.toLocaleDateString('en-CA', { timeZone: 'America/Phoenix' });
  return `dsc-${String(kind).replace(/[^a-z0-9-]/gi, '')}-${day}.csv`;
}
