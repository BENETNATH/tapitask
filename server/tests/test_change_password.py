"""Changement de mot de passe self-service (POST /auth/change-password) —
spec 2026-12-07-change-password.md, DURCI par la spec
2026-12-08-change-password-w2.md (audit 2026-12-08 sur 65cffe9).

Règles : même règle que register (10–128 caractères + blacklist
`COMMON_PASSWORDS`), 401 générique si le mot de passe actuel est faux,
400 si le nouveau est rejeté (court / blacklisté / identique). W2 :
current_password TOUJOURS requis ; verrou 5 échecs / 10 min par compte ET
par IP (deux seaux actifs) ; TOTP exigé si activé ; clé d'API refusée
(403) ; réponse SANS jeton (confirmation seule) — MD-2 conservé : TOUS
les refresh tokens du compte sont révoqués (y compris la session
courante), sans émission de nouveaux."""

from __future__ import annotations

import pytest
from app.main import app
from httpx import ASGITransport, AsyncClient, Response

OLD = "LongPassw0rd!x"
NEW = "NouveauPassw0rd!x"
WRONG = "MauvaisMdp!xxxx"
# Champs de session INTERDITS dans la réponse W2-5.
TOKEN_FIELDS = frozenset(
    {"access_token", "refresh_token", "token", "jwt", "token_type", "access", "refresh"}
)


@pytest.fixture
async def client():
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as c:
        yield c


async def register(client: AsyncClient, email: str, password: str = OLD):
    r = await client.post("/auth/register", json={"email": email, "password": password})
    assert r.status_code == 201, r.text
    return r.json()


def auth_headers(tokens: dict) -> dict:
    return {"Authorization": f"Bearer {tokens['access_token']}"}


async def _change(
    client: AsyncClient,
    tokens: dict,
    current: str,
    new: str,
    totp_code: str | None = None,
) -> Response:
    body: dict[str, str] = {"current_password": current, "new_password": new}
    if totp_code is not None:
        body["totp_code"] = totp_code
    return await client.post(
        "/auth/change-password",
        json=body,
        headers=auth_headers(tokens),
    )


async def _enable_totp(client: AsyncClient, h: dict) -> str:
    """Active la 2FA (motif test_audit_prod3._enable_totp) ; renvoie le secret."""
    import pyotp

    setup = (await client.post("/auth/totp/setup", headers=h)).json()
    r = await client.post(
        "/auth/totp/enable",
        json={"code": pyotp.TOTP(setup["secret"]).now(), "token": setup["token"]},
        headers=h,
    )
    assert r.status_code == 204, r.text
    return str(setup["secret"])


# ---- Contrat W2-5 / MD-2 conservé : succès + révocation, SANS jeton -------


@pytest.mark.asyncio
async def test_change_password_success_rotates_sessions(client):
    """MD-2 conservé + W2-5 : 200 + CONFIRMATION seule (plus aucun jeton) ;
    TOUS les anciens refresh (session courante comprise + « autre appareil »)
    sont révoqués ; le nouveau mot de passe marche, l'ancien est refusé."""
    tokens = await register(client, "cp1@example.com")
    # Un second login = une second refresh token (« autre appareil »).
    other = await client.post(
        "/auth/login", json={"email": "cp1@example.com", "password": OLD}
    )
    assert other.status_code == 200
    other_refresh = other.json()["refresh_token"]

    r = await _change(client, tokens, OLD, NEW)
    assert r.status_code == 200, r.text
    body = r.json()
    # W2-5 : plus AUCUN jeton en réponse (l'ancien test exigeait TokenOut).
    assert not (TOKEN_FIELDS & body.keys()), body
    assert body["status"] == "ok"

    # Les DEUX anciens refresh sont révoqués (y compris celui d'origine).
    for stale in (tokens["refresh_token"], other_refresh):
        r = await client.post("/auth/refresh", json={"refresh_token": stale})
        assert r.status_code == 401, "refresh révoqué après changement de mdp"

    # Hash écrit : nouveau mdp OK, ancien refusé.
    r = await client.post(
        "/auth/login", json={"email": "cp1@example.com", "password": OLD}
    )
    assert r.status_code == 401
    r = await client.post(
        "/auth/login", json={"email": "cp1@example.com", "password": NEW}
    )
    assert r.status_code == 200


@pytest.mark.asyncio
async def test_change_password_wrong_current_401(client):
    """MD-4 : current faux → 401 générique (même détail que le login —
    pas d'oracle) ; rien ne change (hash + session intacts)."""
    tokens = await register(client, "cp2@example.com")
    r = await _change(client, tokens, WRONG, NEW)
    assert r.status_code == 401
    login_fail = await client.post(
        "/auth/login", json={"email": "cp2@example.com", "password": WRONG}
    )
    assert login_fail.status_code == 401
    assert r.json()["detail"] == login_fail.json()["detail"], "401 générique uniforme"

    # Hash inchangé, refresh toujours valide.
    r = await client.post(
        "/auth/login", json={"email": "cp2@example.com", "password": OLD}
    )
    assert r.status_code == 200
    r = await client.post(
        "/auth/refresh", json={"refresh_token": tokens["refresh_token"]}
    )
    assert r.status_code == 200


@pytest.mark.asyncio
async def test_change_password_weak_new_400(client):
    """MD-3/MD-4 : nouveau rejeté → 400 (même règle que register : trop
    court, blacklisté, trop long, identique à l'actuel) ; rien n'est écrit."""
    tokens = await register(client, "cp3@example.com")
    rejected = [
        ("court123", "trop court (<10)"),
        ("password123", "blacklisté"),
        ("motdepasse123", "blacklisté"),
        ("x" * 200, "trop long (>128)"),
        (OLD, "identique à l'actuel"),
    ]
    for new, why in rejected:
        r = await _change(client, tokens, OLD, new)
        assert r.status_code == 400, (why, r.status_code, r.text)

    # Aucun effet de bord : l'ancien mdp marche toujours.
    r = await client.post(
        "/auth/login", json={"email": "cp3@example.com", "password": OLD}
    )
    assert r.status_code == 200


@pytest.mark.asyncio
async def test_change_password_requires_auth(client):
    """Guard bearer : sans credentials → 401, rien n'est modifié."""
    await register(client, "cp4@example.com")
    r = await client.post(
        "/auth/change-password",
        json={"current_password": OLD, "new_password": NEW},
    )
    assert r.status_code == 401
    r = await client.post(
        "/auth/login", json={"email": "cp4@example.com", "password": OLD}
    )
    assert r.status_code == 200


# ---- W2-1 : current_password TOUJOURS requis ------------------------------


@pytest.mark.asyncio
async def test_change_password_missing_current_rejected(client):
    """W2-1 : current_password ABSENT → refus validation (400 : le handler
    RequestValidationError de main.py convertit le 422 pydantic) + compte
    non modifié. Pas de cas « compte sans ancien mot de passe » exposé —
    le flux de création garde son endpoint dédié (test voisin)."""
    tokens = await register(client, "cp11@example.com")
    r = await client.post(
        "/auth/change-password",
        json={"new_password": NEW},
        headers=auth_headers(tokens),
    )
    assert r.status_code == 400, r.text
    r = await client.post(
        "/auth/login", json={"email": "cp11@example.com", "password": OLD}
    )
    assert r.status_code == 200


@pytest.mark.asyncio
async def test_account_creation_keeps_its_own_endpoint(client):
    """W2-1 (contrat : test qui N'appelle PAS change-password) — la création
    de compte (register ; seul chemin existant du repo, grep « lien magique »
    = 0) pose le mot de passe initial SANS current_password : ce cas ne
    passe JAMAIS par change-password (avec le test voisin : current absent
    → 400). Aucun cas « jamais eu d'ancien » exposé à l'API publique."""
    tokens = await register(client, "cp12@example.com")
    assert tokens["access_token"]
    r = await client.post(
        "/auth/login", json={"email": "cp12@example.com", "password": OLD}
    )
    assert r.status_code == 200


# ---- W2-2 : rate limit dur par compte ET par IP ---------------------------


@pytest.mark.asyncio
async def test_change_password_rate_limited_after_5_bad_current(client):
    """W2-2 : 7 appels current_password faux dans la fenêtre ⇒ 401×5 puis
    429 (6e et 7e) ; le compte n'est PAS modifié."""
    tokens = await register(client, "cp5@example.com")
    codes = []
    for _ in range(7):
        r = await _change(client, tokens, WRONG, NEW)
        codes.append(r.status_code)
    assert codes == [401, 401, 401, 401, 401, 429, 429]
    # Compte intact : l'ancien mdp marche toujours (hash bougé ? non).
    r = await client.post(
        "/auth/login", json={"email": "cp5@example.com", "password": OLD}
    )
    assert r.status_code == 200


@pytest.mark.asyncio
async def test_change_password_lockout_per_account_and_per_ip():
    """W2-2 : les deux seaux sont ACTIFS et inséparables — 5 échecs depuis
    IP-A verrouillent le compte X même depuis IP-B (seau compte) ; un compte
    Y vierge depuis IP-A est verrouillé aussi (seau IP)."""

    def ip_client(ip: str) -> AsyncClient:
        transport = ASGITransport(app=app, client=(ip, 12345))
        return AsyncClient(transport=transport, base_url="http://test")

    async with ip_client("10.0.0.1") as a, ip_client("10.0.0.2") as b:
        tokens_x = await register(a, "w2x@example.com")
        for _ in range(5):
            r = await _change(a, tokens_x, WRONG, NEW)
            assert r.status_code == 401
        # Seau COMPTE : le compte X est verrouillé même depuis une autre IP,
        # et le current_correct ne contourne pas le verrou (vérifié avant).
        r = await _change(b, tokens_x, OLD, NEW)
        assert r.status_code == 429
        # Seau IP : un compte Y vierge depuis IP-A est verrouillé aussi.
        tokens_y = await register(a, "w2y@example.com")
        r = await _change(a, tokens_y, OLD, NEW)
        assert r.status_code == 429


@pytest.mark.asyncio
async def test_change_password_counter_reset_on_success(client):
    """W2-2 : le compteur est réinitialisé dès que current_password est
    prouvé — 4 échecs (comptés), un changement réussi (reset), puis
    4 échecs : aucun 429."""
    from app.routers import auth as auth_router

    tokens = await register(client, "cp6@example.com")
    for _ in range(4):
        r = await _change(client, tokens, WRONG, NEW)
        assert r.status_code == 401
    assert auth_router._change_pw_failures, "les échecs sont comptés"
    r = await _change(client, tokens, OLD, NEW)
    assert r.status_code == 200, r.text
    assert not auth_router._change_pw_failures, "compteur réinitialisé sur succès"
    # Le vieil access token JWT reste valide (stateless) : il sert aux
    # appels suivants (plus de refresh émis depuis W2-5).
    for _ in range(4):
        r = await _change(client, tokens, WRONG, NEW)
        assert r.status_code == 401, "pas de 429 : compteur réinitialisé"


# ---- W2-3 : TOTP si activé -------------------------------------------------


@pytest.mark.asyncio
async def test_change_password_totp_required_when_enabled(client):
    """W2-3 : compte TOTP — le mdp est vérifié AVANT le code (parité lot
    T3, pas d'oracle 2FA) ; code absent/mauvais → 401 « Code 2FA requis ou
    invalide » + compte non modifié ; bon code + bon ancien → 200."""
    import pyotp

    tokens = await register(client, "cp7@example.com")
    h = auth_headers(tokens)
    secret = await _enable_totp(client, h)

    # mdp faux + code bon → 401 générique (le mdp d'abord).
    r = await _change(client, tokens, WRONG, NEW, totp_code=pyotp.TOTP(secret).now())
    assert r.status_code == 401
    assert r.json()["detail"] == "Invalid credentials"

    # mdp bon + code ABSENT → 401 explicite ; compte non modifié.
    r = await _change(client, tokens, OLD, NEW)
    assert r.status_code == 401
    assert r.json()["detail"] == "Code 2FA requis ou invalide"
    # mdp bon + code mauvais → 401.
    r = await _change(client, tokens, OLD, NEW, totp_code="000000")
    assert r.status_code == 401
    assert r.json()["detail"] == "Code 2FA requis ou invalide"
    # Rien n'a bougé : ancien mdp + code bon → login 200.
    r = await client.post(
        "/auth/login",
        json={
            "email": "cp7@example.com",
            "password": OLD,
            "totp_code": pyotp.TOTP(secret).now(),
        },
    )
    assert r.status_code == 200

    # Bon ancien + bon code → 200 + confirmation, sans jeton.
    r = await _change(client, tokens, OLD, NEW, totp_code=pyotp.TOTP(secret).now())
    assert r.status_code == 200, r.text
    assert r.json()["status"] == "ok"
    assert not (TOKEN_FIELDS & r.json().keys())


@pytest.mark.asyncio
async def test_change_password_totp_failures_counted_in_lockout(client):
    """W2-3 (parité lot T) : mdp bon + TOTP mauvais compte dans le verrou —
    5 échecs ⇒ le 6e est 429 (pas d'oracle TOTP non borné avec session +
    mot de passe valides)."""
    tokens = await register(client, "cp8@example.com")
    h = auth_headers(tokens)
    await _enable_totp(client, h)
    codes = []
    for _ in range(6):
        r = await _change(client, tokens, OLD, NEW, totp_code="000000")
        codes.append(r.status_code)
    assert codes == [401, 401, 401, 401, 401, 429]


@pytest.mark.asyncio
async def test_change_password_totp_disabled_account_unaffected(client):
    """W2-3 : un compte SANS TOTP ne voit rien changer — pas de champ
    totp_code requis, le happy path passe."""
    tokens = await register(client, "cp15@example.com")
    r = await _change(client, tokens, OLD, NEW)
    assert r.status_code == 200, r.text


# ---- W2-4 : clés d'API refusées -------------------------------------------


@pytest.mark.asyncio
async def test_change_password_api_key_refused_403(client):
    """W2-4 : endpoint HUMAIN — la clé d'API est refusée 403 explicite ;
    le compte n'est pas modifié ; les AUTRES endpoints gardent les clés
    (« inchangés »)."""
    tokens = await register(client, "cp9@example.com")
    h = auth_headers(tokens)
    r = await client.post("/api-keys", json={"name": "agent"}, headers=h)
    assert r.status_code == 201, r.text
    key_h = {"Authorization": f"Bearer {r.json()['key']}"}

    r = await client.post(
        "/auth/change-password",
        json={"current_password": OLD, "new_password": NEW},
        headers=key_h,
    )
    assert r.status_code == 403, r.text
    # Compte non modifié.
    r = await client.post(
        "/auth/login", json={"email": "cp9@example.com", "password": OLD}
    )
    assert r.status_code == 200
    # Autre endpoint inchangé : la clé liste toujours les listes.
    r = await client.get("/lists", headers=key_h)
    assert r.status_code == 200


# ---- W2-5 : réponse sans jeton --------------------------------------------


@pytest.mark.asyncio
async def test_change_password_response_has_no_token_fields(client):
    """W2-5 : la réponse 200 est une confirmation seule — aucun champ
    token/jwt/access_token."""
    tokens = await register(client, "cp10@example.com")
    r = await _change(client, tokens, OLD, NEW)
    assert r.status_code == 200, r.text
    body = r.json()
    assert not (TOKEN_FIELDS & body.keys()), body
    assert body == {"status": "ok"}


# ---- W2-6 : journal --------------------------------------------------------


@pytest.mark.asyncio
async def test_change_password_logs_event_without_secrets(client, caplog):
    """W2-6 : événement auth.change_password journalisé (succès + refus),
    SANS mot de passe ni code TOTP."""
    import logging

    caplog.set_level(logging.INFO, logger="tapitask")

    def events() -> list[str]:
        return [
            rec.getMessage()
            for rec in caplog.records
            if "auth.change_password" in rec.getMessage()
        ]

    # Refus : current faux. Succès ensuite (compte sans TOTP).
    tokens = await register(client, "cp13@example.com")
    r = await _change(client, tokens, WRONG, NEW)
    assert r.status_code == 401
    r = await _change(client, tokens, OLD, NEW)
    assert r.status_code == 200

    got = events()
    assert any("refused reason=bad_current" in m for m in got), got
    assert any("success" in m for m in got), got
    joined = "\n".join(got)
    for secret in (OLD, NEW, WRONG):
        assert secret not in joined, "aucun mot de passe dans les logs"

    # Refus TOTP : le code ne doit pas plus apparaître.
    tokens2 = await register(client, "cp14@example.com")
    h2 = auth_headers(tokens2)
    await _enable_totp(client, h2)
    caplog.clear()
    r = await _change(client, tokens2, OLD, NEW, totp_code="000000")
    assert r.status_code == 401
    got2 = events()
    assert any("refused reason=bad_totp" in m for m in got2), got2
    joined2 = "\n".join(got2)
    for secret in ("000000", OLD, NEW):
        assert secret not in joined2, "aucun secret (mdp/code TOTP) dans les logs"
