// Connexion (spec MD-4) : email + mot de passe via /auth/login.
export function makeAuth({ api, onLoggedIn, onFailed }) {
  async function submit(email, password) {
    const r = await api.login(email, password);
    if (r.status === 200) onLoggedIn?.();
    else onFailed?.(r);
    return r;
  }
  return { submit };
}
