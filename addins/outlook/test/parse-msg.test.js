import { test } from 'node:test';
import assert from 'node:assert/strict';

import { parseMsgFile, htmlToText } from '../modules/parse/msg.js';
import { readFixture } from './helpers.js';

test('parser .msg (fixture réel) : sujet, expéditeur, corps, nb pièces jointes', async () => {
  const d = await parseMsgFile(await readFixture('./fixtures/test.msg'));
  assert.equal(d.subject, 'asdf');
  assert.equal(d.senderName, 'christoph@freiraum.xyz');
  assert.equal(typeof d.body, 'string');
  assert.equal(d.attachmentCount, 1);
});

test('parser .msg : corps HTML → texte', () => {
  const text = htmlToText('<html><div>Body html: <b>gros</b></div></html>');
  assert.ok(text.includes('Body html:'));
  assert.ok(text.includes('gros'));
  assert.ok(!text.includes('<b>'));
});

test('parser .msg : file brouillon (ArrayBuffer)', async () => {
  const buf = await readFixture('./fixtures/test.msg');
  const file = new File([buf], 'mail.msg');
  const d = await parseMsgFile(file);
  assert.equal(d.subject, 'asdf');
  assert.equal(d.attachmentCount, 1);
});
