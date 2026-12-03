import { test } from 'node:test';
import assert from 'node:assert/strict';

import { createApi } from '../modules/api.js';
import { toggleDone } from '../modules/tasks.js';
import { API_BASE } from '../config.js';
import { makeStorage, mockFetch } from './helpers.js';

test('config.js exporte API_BASE ("" = même origine)', () => {
  assert.equal(API_BASE, '');
});

test('base vide → URLs relatives (comportement actuel)', async () => {
  const { fn, calls } = mockFetch([
    {
      match: (u) => u === '/auth/login',
      status: 200,
      body: { access_token: 'A', refresh_token: 'R' },
    },
    { match: (u) => u === '/lists', status: 200, body: [] },
  ]);
  const api = createApi({ base: '', fetchImpl: fn });
  await api.login('u@example.com', 'mdp');
  await api.request('/lists');
  assert.deepEqual(calls.map((c) => c.url), ['/auth/login', '/lists']);
});

test('base posée → URLs absolues (login + request + refresh)', async () => {
  const BASE = 'https://api.mondomaine.fr';
  const storage = makeStorage();
  storage.setItem(
    'tapitask.tokens',
    JSON.stringify({ access_token: 'OLD', refresh_token: 'R1' })
  );
  const { fn, calls } = mockFetch([
    {
      match: (u) => u === `${BASE}/auth/login`,
      status: 200,
      body: { access_token: 'NEW', refresh_token: 'R2' },
    },
    {
      match: (u, init) =>
        u === `${BASE}/lists` && init.headers?.Authorization === 'Bearer NEW',
      status: 200,
      body: [{ id: 'L1', title: 'Travail' }],
    },
  ]);
  const api = createApi({ base: BASE, fetchImpl: fn, storage });
  const l = await api.login('u@example.com', 'mdp');
  assert.equal(l.status, 200);
  const r = await api.request('/lists');
  assert.equal(r.status, 200);
  assert.deepEqual(
    calls.map((c) => c.url),
    [`${BASE}/auth/login`, `${BASE}/lists`]
  );
});

test('base posée → refresh préfixé', async () => {
  const BASE = 'https://api.mondomaine.fr';
  const storage = makeStorage();
  storage.setItem(
    'tapitask.tokens',
    JSON.stringify({ access_token: 'OLD', refresh_token: 'R1' })
  );
  const { fn, calls } = mockFetch([
    {
      match: (u, init) =>
        u === `${BASE}/lists` && init.headers?.Authorization === 'Bearer OLD',
      status: 401,
      body: { detail: 'Expired' },
    },
    {
      match: (u) => u === `${BASE}/auth/refresh`,
      status: 200,
      body: { access_token: 'NEW', refresh_token: 'R2' },
    },
    {
      match: (u, init) =>
        u === `${BASE}/lists` && init.headers?.Authorization === 'Bearer NEW',
      status: 200,
      body: [],
    },
  ]);
  const api = createApi({ base: BASE, fetchImpl: fn, storage });
  const r = await api.request('/lists');
  assert.equal(r.status, 200);
  assert.deepEqual(
    calls.map((c) => c.url),
    [`${BASE}/lists`, `${BASE}/auth/refresh`, `${BASE}/lists`]
  );
});

test('login → JWT stocké', async () => {
  const storage = makeStorage();
  const { fn, calls } = mockFetch([
    {
      match: (u) => u === '/auth/login',
      status: 200,
      body: { access_token: 'A', refresh_token: 'R', token_type: 'bearer' },
    },
  ]);
  const api = createApi({ fetchImpl: fn, storage });
  const r = await api.login('u@example.com', 'mdp');
  assert.equal(r.status, 200);
  assert.equal(api.hasToken(), true);
  const saved = JSON.parse(storage.getItem('tapitask.tokens'));
  assert.equal(saved.access_token, 'A');
  assert.equal(saved.refresh_token, 'R');
  assert.equal(calls.length, 1);
});

test('401 → refresh silencieux → retry réussi', async () => {
  const storage = makeStorage();
  storage.setItem(
    'tapitask.tokens',
    JSON.stringify({ access_token: 'OLD', refresh_token: 'R1' })
  );
  let lists = 0;
  const { fn, calls } = mockFetch([
    {
      match: (u) => u === '/auth/refresh',
      status: 200,
      body: { access_token: 'NEW', refresh_token: 'R2', token_type: 'bearer' },
    },
    {
      match: (u, init) => u === '/lists' && init.headers?.Authorization === 'Bearer OLD',
      status: 401,
      body: { detail: 'Expired' },
    },
    {
      match: (u, init) => u === '/lists' && init.headers?.Authorization === 'Bearer NEW',
      status: 200,
      body: [{ id: 'L1', title: 'Travail' }],
    },
  ]);
  const api = createApi({ fetchImpl: fn, storage });
  const r = await api.request('/lists');
  assert.equal(r.status, 200);
  assert.deepEqual(r.data, [{ id: 'L1', title: 'Travail' }]);
  assert.deepEqual(
    calls.map((c) => c.url),
    ['/lists', '/auth/refresh', '/lists']
  );
  assert.equal(JSON.parse(storage.getItem('tapitask.tokens')).access_token, 'NEW');
});

test('401 persistant (refresh refusé) → retour écran login', async () => {
  const storage = makeStorage();
  storage.setItem(
    'tapitask.tokens',
    JSON.stringify({ access_token: 'OLD', refresh_token: 'BAD' })
  );
  const { fn, calls } = mockFetch([
    { match: (u) => u === '/auth/refresh', status: 401, body: { detail: 'Invalid' } },
    { match: (u) => u === '/lists', status: 401, body: { detail: 'Expired' } },
  ]);
  let bounced = 0;
  const api = createApi({ fetchImpl: fn, storage, onUnauthorized: () => (bounced += 1) });
  const r = await api.request('/lists');
  assert.equal(r.status, 401);
  assert.equal(r.unauthorized, true);
  assert.equal(bounced, 1);
  assert.equal(api.hasToken(), false);
  assert.equal(storage.getItem('tapitask.tokens'), null);
  // pas de retry après un refresh refusé : le client bascule en login
  assert.deepEqual(calls.map((c) => c.url), ['/lists', '/auth/refresh']);
});

test('PATCH done → rechargement de la liste', async () => {
  const { fn, calls } = mockFetch([
    {
      match: (u, init) => u === '/lists/L/items/i1' && init.method === 'PATCH',
      status: 200,
      body: [{ id: 'i1', done: true }],
    },
    { match: (u) => u === '/lists/L/items?unchecked_only=true', status: 200, body: [] },
  ]);
  const api = createApi({ fetchImpl: fn });
  let loaded = 0;
  const r = await toggleDone({
    api,
    listId: 'L',
    itemId: 'i1',
    loadItems: async () => {
      loaded += 1;
      await api.request('/lists/L/items?unchecked_only=true');
    },
  });
  assert.equal(r.status, 200);
  assert.equal(loaded, 1);
  assert.deepEqual(
    calls.map((c) => c.url),
    ['/lists/L/items/i1', '/lists/L/items?unchecked_only=true']
  );
});

test('POST item 401 persistant → onUnauthorized (retour login)', async () => {
  const storage = makeStorage();
  storage.setItem(
    'tapitask.tokens',
    JSON.stringify({ access_token: 'OLD', refresh_token: 'BAD' })
  );
  const { fn } = mockFetch([
    { match: (u) => u === '/auth/refresh', status: 401, body: { detail: 'x' } },
    { match: (u) => u === '/lists/L/items', status: 401, body: { detail: 'x' } },
  ]);
  let bounced = 0;
  const api = createApi({
    fetchImpl: fn,
    storage,
    onUnauthorized: () => (bounced += 1),
  });
  const r = await api.request('/lists/L/items', {
    method: 'POST',
    body: { label: 't' },
  });
  assert.equal(r.status, 401);
  assert.equal(r.unauthorized, true);
  assert.equal(bounced, 1);
});
