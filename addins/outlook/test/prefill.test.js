import { test } from 'node:test';
import assert from 'node:assert/strict';

import { buildPrefill, buildFromLine, formatShort } from '../modules/prefill.js';

test('pré-remplissage : sujet → titre, corps → notes avec ligne De:', () => {
  const parsed = {
    subject: 'Commander du papier',
    senderName: 'M. Dupont',
    senderEmail: 'dupont@lab.fr',
    date: new Date(2025, 10, 24, 9, 12),
    body: 'Nous avons épuisé les réserves de papier A4 blanc.',
  };
  const p = buildPrefill(parsed, { defaultListId: 'L1' });
  assert.equal(p.label, 'Commander du papier');
  assert.ok(p.notes.startsWith('De: M. Dupont <dupont@lab.fr> — 24/11 09:12\n'));
  assert.ok(p.notes.includes('réserves de papier A4 blanc'));
  assert.equal(p.list_id, 'L1');
});

test('pré-remplissage : notes tronquées à 2000 (limite ItemIn)', () => {
  const p = buildPrefill({
    subject: 'x',
    senderName: 'A',
    senderEmail: 'a@b.c',
    date: null,
    body: 'a'.repeat(5000),
  });
  assert.equal(p.notes.length, 2000);
  assert.ok(p.notes.startsWith('De: A <a@b.c>'));
});

test('pré-remplissage : date absente → pas de suffixe', () => {
  const line = buildFromLine({ senderName: 'A', senderEmail: '', date: null });
  assert.equal(line, 'De: A');
});

test('formatShort : dd/mm hh:mm (heure locale)', () => {
  assert.equal(formatShort(new Date(2025, 10, 24, 9, 12)), '24/11 09:12');
});
