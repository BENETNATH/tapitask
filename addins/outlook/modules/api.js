// Client API Tapitask (spec MD-4) : JWT en localStorage, refresh silencieux
// sur 401, 401 persistant → onUnauthorized (écran login). Zéro autre cible.
const TOKEN_KEY = 'tapitask.tokens';

export function createApi({
  base = '',
  fetchImpl = globalThis.fetch,
  storage = null,
  onUnauthorized = null,
} = {}) {
  let tokens = load();
  // base vide → fetch relatifs (même origine) ; base posée → URLs absolues.
  const url = (p) => base + p;

  function load() {
    if (!storage) return null;
    try {
      const raw = storage.getItem(TOKEN_KEY);
      return raw ? JSON.parse(raw) : null;
    } catch {
      return null;
    }
  }

  function save(t) {
    tokens = t;
    if (!storage) return;
    if (t) storage.setItem(TOKEN_KEY, JSON.stringify(t));
    else storage.removeItem(TOKEN_KEY);
  }

  async function rawFetch(path, { method = 'GET', body } = {}) {
    const headers = {};
    if (tokens?.access_token) headers.Authorization = `Bearer ${tokens.access_token}`;
    if (body !== undefined) headers['Content-Type'] = 'application/json';
    return await fetchImpl(url(path), {
      method,
      headers,
      body: body !== undefined ? JSON.stringify(body) : undefined,
    });
  }

  async function refresh() {
    if (!tokens?.refresh_token) return false;
    try {
      const res = await fetchImpl(url('/auth/refresh'), {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ refresh_token: tokens.refresh_token }),
      });
      if (res.status !== 200) return false;
      save(await res.json());
      return true;
    } catch {
      return false;
    }
  }

  async function request(path, opts = {}) {
    let res = await rawFetch(path, opts);
    if (res.status === 401) {
      if (await refresh()) res = await rawFetch(path, opts);
      if (res.status === 401) {
        save(null);
        onUnauthorized?.();
        return { status: 401, data: null, unauthorized: true };
      }
    }
    let data = null;
    if (res.status !== 204) {
      try {
        data = await res.json();
      } catch {
        // corps non-JSON : on garde status seul
      }
    }
    return { status: res.status, data };
  }

  async function login(email, password) {
    const res = await fetchImpl(url('/auth/login'), {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ email, password }),
    });
    if (res.status === 200) {
      const t = await res.json();
      save(t);
      return { status: 200, data: t };
    }
    let data = null;
    try {
      data = await res.json();
    } catch {
      // pas de JSON dans l'erreur
    }
    return { status: res.status, data };
  }

  return {
    login,
    request,
    hasToken: () => Boolean(tokens?.access_token),
    logout: () => save(null),
  };
}
