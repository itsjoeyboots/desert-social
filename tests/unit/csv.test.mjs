import { test } from 'node:test';
import assert from 'node:assert/strict';
import { csvCell, toCsv, csvName } from '../../src/scripts/admin/csv.js';

test('plain values pass through', () => {
  assert.equal(csvCell('Gia'), 'Gia');
  assert.equal(csvCell(3), '3');
  assert.equal(csvCell(true), 'true');
  assert.equal(csvCell(null), '');
  assert.equal(csvCell(undefined), '');
});

test('commas, quotes and new lines are quoted', () => {
  assert.equal(csvCell('Moss, Gia'), '"Moss, Gia"');
  assert.equal(csvCell('She said "hi"'), '"She said ""hi"""');
  assert.equal(csvCell('line one\nline two'), '"line one\nline two"');
});

test('cells that a spreadsheet would run as a formula are made text', () => {
  assert.equal(csvCell('=HYPERLINK("http://x","click")'), `"'=HYPERLINK(""http://x"",""click"")"`);
  assert.equal(csvCell('+14805550199'), "'+14805550199");
  assert.equal(csvCell('-5'), "'-5");
  assert.equal(csvCell('@cmd'), "'@cmd");
  assert.equal(csvCell(-5), '-5', 'real numbers stay numbers');
});

test('objects become JSON', () => {
  assert.equal(csvCell({ why: 'friends' }), '"{""why"":""friends""}"');
});

test('a file has a BOM, a header row and CRLF lines', () => {
  const out = toCsv(['email', 'name'], [['a@example.com', 'A, B'], ['b@example.com', null]]);
  assert.equal(out, '﻿email,name\r\na@example.com,"A, B"\r\nb@example.com,\r\n');
});

test('file names are dated in Arizona time and safe', () => {
  assert.equal(csvName('contacts', new Date('2026-12-09T05:00:00Z')), 'dsc-contacts-2026-12-08.csv');
  assert.equal(csvName('../evil', new Date('2026-12-09T12:00:00Z')), 'dsc-evil-2026-12-09.csv');
});
