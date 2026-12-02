// Faux DOM / storage pour les tests node --test (zéro dépendance).
import fs from 'node:fs/promises';

export async function readFixture(rel) {
  return fs.readFile(new URL(rel, import.meta.url));
}

export function makeFile(bytes, name) {
  return new File([bytes], name, { type: 'application/octet-stream' });
}

// Élément DOM minimal : classList + attributs.
export function makeEl(initialClasses = []) {
  const el = {
    classes: new Set(initialClasses),
    attrs: new Map(),
    classList: {
      add: (c) => el.classes.add(c),
      remove: (c) => el.classes.delete(c),
      contains: (c) => el.classes.has(c),
      toggle: (c, force) => {
        if (force === undefined) force = !el.classes.has(c);
        force ? el.classes.add(c) : el.classes.delete(c);
        return force;
      },
    },
    setAttribute: (k, v) => el.attrs.set(k, v),
    getAttribute: (k) => el.attrs.get(k) ?? null,
    removeAttribute: (k) => el.attrs.delete(k),
  };
  return el;
}

// localStorage minimal.
export function makeStorage() {
  const m = new Map();
  return {
    getItem: (k) => (m.has(k) ? m.get(k) : null),
    setItem: (k, v) => m.set(k, String(v)),
    removeItem: (k) => m.delete(k),
  };
}

// fetch mocké : script de réponses + journal des appels.
export function mockFetch(script) {
  const calls = [];
  const fn = async (url, init = {}) => {
    calls.push({ url, method: init.method || 'GET', body: init.body, headers: init.headers });
    const step = script.find((s) => s.match(url, init)) ?? script[script.length - 1];
    return { status: step.status, json: async () => step.body };
  };
  return { fn, calls };
}
