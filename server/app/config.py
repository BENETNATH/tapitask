from __future__ import annotations

import os


def _parse_csv(value: str | None) -> list[str]:
    """MD-6 (prod3) : parsing CSV honnête — espaces stripés, vides écartés
    ("" → [], pas [""])."""
    return [h.strip() for h in (value or "").split(",") if h.strip()]


class Settings:
    DATABASE_URL: str = os.environ.get(
        "DATABASE_URL",
        "postgresql+asyncpg://checklists:checklists@localhost:5432/checklists",
    )
    JWT_SECRET: str = os.environ.get("JWT_SECRET", "")
    ACCESS_TOKEN_TTL: int = int(os.environ.get("ACCESS_TOKEN_TTL", "900"))
    REFRESH_TOKEN_TTL: int = int(
        os.environ.get("REFRESH_TOKEN_TTL", str(60 * 60 * 24 * 30))
    )
    # M4 (prod4) : mêmes règles que TRUSTED_PROXIES — "a, b" → ["a", "b"]
    # (espaces stripés, vides écartés), pas ["a", " b"].
    CORS_ORIGINS: list[str] = _parse_csv(
        os.environ.get("CORS_ORIGINS", "http://localhost:8080")
    )
    RATE_LIMIT_PER_MINUTE: int = int(os.environ.get("RATE_LIMIT_PER_MINUTE", "20"))
    # Rate limit par principal sur les canaux écriture lourds (/sync, bulk
    # items, MCP messages) (audit lot T).
    PRINCIPAL_RATE_LIMIT_PER_MINUTE: int = int(
        os.environ.get("PRINCIPAL_RATE_LIMIT_PER_MINUTE", "300")
    )
    ADMIN_EMAIL: str = os.environ.get("ADMIN_EMAIL", "")
    ADMIN_PASSWORD: str = os.environ.get("ADMIN_PASSWORD", "")

    # --- Instance publique (spec 2026-12-07 §3) ---
    # Ferme POST /auth/register (403). Défaut false : compat solo selfhost
    # inchangée ; l'activation (DISABLE_REGISTRATION=true) se fait côté
    # stack Docker. Valeurs truthy : 1 / true / yes (insensible à la casse).
    DISABLE_REGISTRATION: bool = os.environ.get(
        "DISABLE_REGISTRATION", "0"
    ).strip().lower() in ("1", "true", "yes")

    # --- Email verification (optional) ---
    SMTP_ENABLED: bool = os.environ.get("SMTP_ENABLED", "0") == "1"
    SMTP_HOST: str = os.environ.get("SMTP_HOST", "")
    SMTP_PORT: int = int(os.environ.get("SMTP_PORT", "587"))
    SMTP_USER: str = os.environ.get("SMTP_USER", "")
    SMTP_PASSWORD: str = os.environ.get("SMTP_PASSWORD", "")
    SMTP_FROM: str = os.environ.get("SMTP_FROM", "tapitask@localhost")

    # --- Realtime ---
    WS_PING_INTERVAL: float = float(os.environ.get("WS_PING_INTERVAL", "30.0"))

    # --- Rate limiting (optional Redis) ---
    REDIS_URL: str = os.environ.get("REDIS_URL", "")
    # Comma-separated list of trusted reverse-proxy IPs. Only when the direct
    # peer is one of these is X-Forwarded-For trusted for rate-limit keys;
    # otherwise the rate-limit/lockout key falls back to the direct peer IP so
    # a client cannot rotate a forged XFF header to defeat brute-force limits.
    # MD-6 (prod3) : strip + vides écartés (avant le fix : "a, b" → ["a", " b"]
    # jamais égal au peer ; "" → [""]).
    TRUSTED_PROXIES: list[str] = _parse_csv(os.environ.get("TRUSTED_PROXIES", ""))

    # --- Webhooks ---
    WEBHOOK_TIMEOUT: int = int(os.environ.get("WEBHOOK_TIMEOUT", "5"))
    # Optional explicit allowlist of webhook hostnames (comma separated, may use
    # a leading dot for subdomains, e.g. "hooks.example.com" or ".example.com").
    # Hosts in this list bypass the SSRF block (loopback/private/metadata) so
    # self-hosted webhooks can point at private addresses when intended.
    WEBHOOK_ALLOWED_HOSTS: list[str] = _parse_csv(
        os.environ.get("WEBHOOK_ALLOWED_HOSTS", "")
    )
    # Plafond de webhooks par liste (audit lot T) : borne le gather de
    # fire_webhooks contre l'amplification DoS.
    WEBHOOKS_MAX_PER_LIST: int = int(os.environ.get("WEBHOOKS_MAX_PER_LIST", "10"))

    # --- Serveur de mise à jour (spec 2026-12-06 §5) ---
    # Dossier des paquets de l'application servis par /releases (monté en
    # lecture seule dans le conteneur de prod). Absent/vide → les routes
    # /releases répondent 404 ; aucune valeur par défaut (pas de dossier créé).
    RELEASES_DIR: str = os.environ.get("RELEASES_DIR", "")

    # --- Purge applicative (audit 2026-12-08-deep F2, spec 2026-12-08) ---
    # Job périodique en process (24 h + jitter ≤ 10 %) : tombstones,
    # change_log, refresh expirés/révoqués. PURGE_ON_STARTUP (défaut vrai) :
    # purge aussi au boot ; 0 → job 24 h seul.
    PURGE_ON_STARTUP: bool = os.environ.get(
        "PURGE_ON_STARTUP", "1"
    ).strip().lower() in ("1", "true", "yes")
    # Rétention du change_log (table d'audit technique, conservateur).
    PURGE_CHANGE_LOG_DAYS: int = int(os.environ.get("PURGE_CHANGE_LOG_DAYS", "90"))
    # Rétention des tombstones (listes/items deleted=true) : un client
    # inactif plus longtemps que cette borne ne reçoit plus la tombstone
    # (fantôme local, résurrection possible s'il pousse une édition sur un
    # id purgé) — compromis documenté spec 2026-12-08 MD-8.
    PURGE_TOMBSTONE_DAYS: int = int(os.environ.get("PURGE_TOMBSTONE_DAYS", "30"))


settings = Settings()

# Une rétention nulle ou négative purgerait au prochain cycle toutes les
# suppressions et tout le journal : erreur de configuration, refusée au boot.
for _name in ("PURGE_CHANGE_LOG_DAYS", "PURGE_TOMBSTONE_DAYS"):
    if getattr(settings, _name) < 1:
        raise RuntimeError(f"{_name} doit valoir au moins 1 (jours de rétention)")

if not settings.JWT_SECRET:
    raise RuntimeError("JWT_SECRET environment variable must be set")

# RFC 7518 §3.2: HMAC-SHA256 keys should be at least 32 bytes. Production
# secrets shorter than that are rejected; the exception is the orthogonal
# TEST_ENV marker (exact value "1") — never the secret's content.
if len(settings.JWT_SECRET) < 32 and os.environ.get("TEST_ENV") != "1":
    raise RuntimeError(
        "JWT_SECRET trop court (< 32 octets) — générez un secret solide : "
        'python3 -c "import secrets; print(secrets.token_urlsafe(48))"'
    )
