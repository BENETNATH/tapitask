import { test } from 'node:test';
import assert from 'node:assert/strict';

import { createApi } from '../modules/api.js';
import { setDropState } from '../modules/drop.js';
import { makeStorage, makeEl } from './helpers.js';

test('sans token : zone de drop désactivée', () => {
  const api = createApi({ fetchImpl: async () => { throw new Error('nope'); }, storage: makeStorage() });
  const drop = makeEl();
  setDropState(drop, api.hasToken());
  assert.ok(drop.classList.contains('off'));
  assert.equal(drop.getAttribute('aria-disabled'), 'true');
});

test('avec token : zone de drop active', () => {
  const storage = makeStorage();
  storage.setItem(
    'tapitask.tokens',
    JSON.stringify({ access_token: 'A', refresh_token: 'R' })
  );
  const api = createApi({ fetchImpl: async () => { throw new Error('nope'); }, storage });
  const drop = makeEl(['off']);
  setDropState(drop, api.hasToken());
  assert.ok(!drop.classList.contains('off'));
  assert.equal(drop.getAttribute('aria-disabled'), null);
});
