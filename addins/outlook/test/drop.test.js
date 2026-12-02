import { test } from 'node:test';
import assert from 'node:assert/strict';

import { handleDrop, submitTask } from '../modules/drop.js';
import { makeFile, readFixture } from './helpers.js';

test('drop .msg : dialog ouvert pré-rempli (sujet, De:, liste par défaut)', async () => {
  const file = makeFile(await readFixture('./fixtures/test.msg'), 'mail.msg');
  const opened = [];
  const r = await handleDrop([file], {
    currentListId: 'L1',
    openDialog: (prefill, meta) => opened.push({ prefill, meta }),
  });
  assert.equal(opened.length, 1);
  assert.equal(opened[0].prefill.label, 'asdf');
  assert.equal(opened[0].prefill.list_id, 'L1');
  assert.equal(opened[0].meta.multiNote, null);
  assert.equal(r.prefill.label, 'asdf');
});

test('drop multi-dépôt : premier traité + note « 1 mail sur N traité »', async () => {
  const f1 = makeFile(await readFixture('./fixtures/test.msg'), 'mail1.msg');
  const f2 = makeFile(await readFixture('./fixtures/sample.eml'), 'mail2.eml');
  const opened = [];
  const r = await handleDrop([f1, f2], {
    currentListId: 'L2',
    openDialog: (prefill, meta) => opened.push({ prefill, meta }),
  });
  assert.equal(opened.length, 1);
  assert.equal(opened[0].prefill.label, 'asdf'); // le PREMIER, pas le second
  assert.equal(r.multiNote, '1 mail sur 2 traité');
});

test('drop .eml : subject/sender du MIME pré-remplissent le dialog', async () => {
  const file = makeFile(await readFixture('./fixtures/sample.eml'), 'mail.eml');
  const opened = [];
  await handleDrop([file], { currentListId: null, openDialog: (p) => opened.push(p) });
  assert.equal(opened[0].label, 'Commander du papier');
  assert.ok(opened[0].notes.includes('De: M. Dupont <dupont@lab.fr>'));
});

test('submitTask : POST créé → toast ; 4xx → erreur, dialog conservé', async () => {
  const toasts = [];
  const ok = await submitTask({
    api: { request: async () => ({ status: 201, data: { id: 'I' } }) },
    prefill: { label: 't', notes: 'n', list_id: 'L', due_date: null },
    showToast: (m) => toasts.push(m),
  });
  assert.equal(ok.ok, true);
  assert.deepEqual(toasts, ['Tâche créée']);

  const bad = await submitTask({
    api: { request: async () => ({ status: 422, data: { detail: 'label requis' } }) },
    prefill: { label: 't', notes: 'n', list_id: 'L', due_date: null },
    showToast: (m) => toasts.push(m),
  });
  assert.equal(bad.ok, false);
  assert.equal(bad.detail, 'label requis');
});
