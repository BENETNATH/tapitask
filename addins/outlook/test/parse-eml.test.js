import { test } from 'node:test';
import assert from 'node:assert/strict';

import { parseEml } from '../modules/parse/eml.js';
import { readFixture } from './helpers.js';

test('parser .eml : subject, sender, date, body texte', async () => {
  const d = parseEml((await readFixture('./fixtures/sample.eml')).toString('utf-8'));
  assert.equal(d.subject, 'Commander du papier');
  assert.equal(d.senderName, 'M. Dupont');
  assert.equal(d.senderEmail, 'dupont@lab.fr');
  assert.ok(d.date instanceof Date);
  assert.equal(d.date.getUTCMonth(), 10); // novembre
  assert.ok(d.body.includes('réserves de papier A4'));
});

test('parser .eml : subject encodé MIME + multipart (base64, html→texte)', async () => {
  const d = parseEml((await readFixture('./fixtures/sample-html.eml')).toString('utf-8'));
  assert.equal(d.subject, 'Mail test');
  assert.equal(d.senderEmail, 'dupont@lab.fr');
  // multipart/alternative : la partie text/plain est privilégiée
  assert.ok(d.body.includes('Body plain.'));
  assert.ok(!d.body.includes('<html>'));
});
