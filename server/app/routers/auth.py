from __future__ import annotations

import asyncio
import json
import logging
from datetime import datetime, timedelta, timezone
from uuid import UUID, uuid4

from fastapi import APIRouter, Depends, HTTPException, Request, status
from sqlalchemy import or_, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from ..config import settings
from ..db import get_session
from ..deps import Principal, RateLimiter, client_key, get_principal
from ..events import hub
from ..models import RefreshToken, User, utcnow
from ..schemas import (
    COMMON_PASSWORDS,
    ChangeEmailIn,
    ChangePasswordIn,
    ChangePasswordOut,
    LoginIn,
    RefreshIn,
    RegisterIn,
    TokenOut,
    TotpEnableIn,
    TotpSetupOut,
    UserOut,
    UserSettingsIn,
    VerifyEmailIn,
)


async def _send_verification_email(to: str, token: str) -> None:
    """Best-effort async SMTP send; failures are logged, never blocking
    the event loop (asyncio.to_thread inside mailer.send_email)."""
    from ..mailer import send_email

    await send_email(
        to,
        "Tapitask — vérification de votre email",
        "Bienvenue sur Tapitask !\n\n"
        "Vérifiez votre adresse email avec ce code :\n\n"
        f"{token}\n\n"
        "Collez-le dans l'application (écran de connexion → « Vérifier mon email »).",
    )


async def _send_change_email(to: str, token: str) -> None:
    from ..mailer import send_email

    await send_email(
        to,
        "Tapitask — changement d'email",
        f"{to} a demandé le changement de l'adresse email de votre compte Tapitask. "
        "Si c'était vous, collez ce code dans l'application :\n\n"
        f"{token}\n\n"
        "Si ce n'était pas vous, ignorez ce message.",
    )


from ..security import (  # noqa: E402
    create_access_token,
    create_refresh_token,
    create_totp_setup_token,
    decode_token,
    hash_password,
    new_email_token,
    new_totp_secret,
    token_fingerprint,
    totp_uri,
    verify_password,
    verify_totp,
)

router = APIRouter(prefix="/auth", tags=["auth"])

# S5 (prod4) : tâches mail en vol — sans référence forte, asyncio peut les
# garbage-collecter avant exécution (même motif que sharing._in_flight_emails,
# 3.4 prod3).
_in_flight_emails: set[asyncio.Task] = set()


def _spawn_auth_email(coro) -> None:
    task = asyncio.create_task(coro)
    _in_flight_emails.add(task)
    task.add_done_callback(_in_flight_emails.discard)


_login_limiter = RateLimiter(settings.RATE_LIMIT_PER_MINUTE)
_register_limiter = RateLimiter(5)
_change_email_limiter = RateLimiter(settings.RATE_LIMIT_PER_MINUTE)
# MD-3 (prod3) : /verify-email est borné (5/min par clé client).
_verify_email_limiter = RateLimiter(5)
# Failed-login lockout: {key: (count, first_failure_monotonic)}.
# Entries expire after 15 minutes so an account is never locked forever
# and the dict cannot grow unbounded.
_FAILED_LOGINS_TTL = 900.0
_FAILED_LOGINS_MAX = 10
_failed_logins: dict[str, tuple[int, float]] = {}

# W2 (audit 2026-12-08, spec 2026-12-08-change-password-w2) : verrou
# change-password — 5 échecs / 10 min, DEUX seaux par requête (compte +
# IP, cf. endpoint : les deux sont actifs). Même mécanique que
# _failed_logins (compteur + fenêtre depuis le 1er échec), généralisée
# ci-dessous ; réinitialisé dès que current_password est prouvé.
_CHANGE_PW_MAX_FAILURES = 5
_CHANGE_PW_TTL = 600.0
_change_pw_failures: dict[str, tuple[int, float]] = {}


def _record_failure(bucket: dict[str, tuple[int, float]], key: str, ttl: float) -> None:
    """Incrémente le compteur d'échecs d'une clé ; purge les entrées
    expirées (cheap: bounded by distinct keys seen)."""
    import time

    now = time.monotonic()
    for k in [k for k, (_, t) in bucket.items() if now - t > ttl]:
        bucket.pop(k, None)
    count, _ = bucket.get(key, (0, now))
    bucket[key] = (count + 1, now)


def _is_bucket_locked(
    bucket: dict[str, tuple[int, float]], key: str, ttl: float, max_failures: int
) -> bool:
    """True si la clé a atteint max_failures échecs dans la fenêtre ttl
    (l'entrée expirée est retirée du bucket)."""
    import time

    entry = bucket.get(key)
    if entry is None:
        return False
    count, first = entry
    if time.monotonic() - first > ttl:
        bucket.pop(key, None)
        return False
    return count >= max_failures


def _register_failed_login(key: str) -> None:
    _record_failure(_failed_logins, key, _FAILED_LOGINS_TTL)


def _is_locked_out(key: str) -> bool:
    return _is_bucket_locked(
        _failed_logins, key, _FAILED_LOGINS_TTL, _FAILED_LOGINS_MAX
    )


# Same status AND body for a fresh and a repeat register: the caller must
# never learn whether the account already exists (Strix vuln-0003).
_REGISTER_UNIFORM_MESSAGE = (
    "Si ce compte existe, un email de vérification a été (re)envoyé."
)

# Spec 2026-12-07 §3 : inscription fermable sur une instance publique.
_REGISTER_DISABLED_MESSAGE = "L'inscription est désactivée sur cette instance."


@router.post("/register", response_model=TokenOut, status_code=status.HTTP_201_CREATED)
async def register(
    request: Request,
    data: RegisterIn,
    session: AsyncSession = Depends(get_session),
):
    if settings.DISABLE_REGISTRATION:
        # INFO avec la clé client (style _register_failed_login) — ni email
        # ni header versé dans le log.
        logging.getLogger("tapitask").info(
            "register refused (DISABLE_REGISTRATION) key=%s", client_key(request)
        )
        raise HTTPException(status.HTTP_403_FORBIDDEN, _REGISTER_DISABLED_MESSAGE)
    await _register_limiter.check(f"reg:{client_key(request)}")
    email = data.email.lower()
    existing = (
        await session.execute(select(User).where(User.email == email))
    ).scalar_one_or_none()
    if existing is not None:
        # D-2 (prod4) : compte vérifié OU changement d'email en attente →
        # 202 uniforme SANS toucher email_token ni envoyer d'email. Un token
        # de vérification déjà en cours doit rester valide ; le mail
        # d'origine part vers pending_email, jamais vers l'ancien email.
        if existing.is_email_verified or existing.pending_email is not None:
            raise HTTPException(status.HTTP_202_ACCEPTED, _REGISTER_UNIFORM_MESSAGE)
        # Uniform reply: the tokens are INERT (sub maps to no account), so
        # the response looks identical to a fresh register on the wire but
        # grants nothing — the caller does not own this account.
        if settings.SMTP_ENABLED:
            token = new_email_token()
            existing.email_token = token
            existing.email_token_created_at = utcnow()
            await session.commit()
            _spawn_auth_email(_send_verification_email(existing.email, token))
            raise HTTPException(status.HTTP_202_ACCEPTED, _REGISTER_UNIFORM_MESSAGE)
        return TokenOut(
            access_token=create_access_token(uuid4()),
            refresh_token=create_refresh_token(uuid4()),
        )
    user = User(email=email, password_hash=hash_password(data.password))
    if settings.SMTP_ENABLED:
        token = new_email_token()
        user.is_email_verified = False
        user.email_token = token
        user.email_token_created_at = utcnow()
    session.add(user)
    try:
        await session.commit()
    except IntegrityError:
        # lost the create race: answer exactly like a repeat register
        if settings.SMTP_ENABLED:
            raise HTTPException(status.HTTP_202_ACCEPTED, _REGISTER_UNIFORM_MESSAGE)
        return TokenOut(
            access_token=create_access_token(uuid4()),
            refresh_token=create_refresh_token(uuid4()),
        )
    if settings.SMTP_ENABLED:
        _spawn_auth_email(_send_verification_email(user.email, token))
        raise HTTPException(status.HTTP_202_ACCEPTED, _REGISTER_UNIFORM_MESSAGE)
    return await _issue_tokens(session, user)


@router.post("/login", response_model=TokenOut)
async def login(
    request: Request,
    data: LoginIn,
    session: AsyncSession = Depends(get_session),
):
    key = f"login:{client_key(request)}"
    await _login_limiter.check(key)
    if _is_locked_out(key):
        raise HTTPException(
            status.HTTP_429_TOO_MANY_REQUESTS, "Too many failed attempts, try later"
        )
    result = await session.execute(select(User).where(User.email == data.email.lower()))
    user = result.scalar_one_or_none()
    # 1.6 (prod3) : verify_password D'ABORD, pour tout compte connu —
    # un mdp faux (et un compte inconnu) donne le MÊME 401 uniforme et
    # compte dans le lockout. Avant le fix, l'ordre is_active → 428 →
    # TOTP → mdp permettait l'énumération d'état de compte et un
    # contournement du lockout (les échecs TOTAUX ne passaient pas par
    # _register_failed_login).
    if user is None or not verify_password(user.password_hash, data.password):
        _register_failed_login(key)
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid credentials")
    if not user.is_active:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Account disabled")
    if settings.SMTP_ENABLED and not user.is_email_verified:
        raise HTTPException(
            status.HTTP_428_PRECONDITION_REQUIRED,
            "Email non vérifié — utilisez « Vérifier mon email » avec le code reçu.",
        )
    if user.totp_secret and not (
        data.totp_code and verify_totp(user.totp_secret, data.totp_code)
    ):
        # L'échec TOTP est compté dans le lockout (avant le fix, il ne
        # l'était pas — contournement du lockout par TOTP).
        _register_failed_login(key)
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Code 2FA requis ou invalide")
    _failed_logins.pop(key, None)
    return await _issue_tokens(session, user)


@router.post("/refresh", response_model=TokenOut)
async def refresh(data: RefreshIn, session: AsyncSession = Depends(get_session)):
    try:
        payload = decode_token(data.refresh_token, "refresh")
    except Exception:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid refresh token")
    fingerprint = token_fingerprint(data.refresh_token)
    user_result = await session.execute(
        select(User).where(User.id == UUID(payload["sub"]))
    )
    user = user_result.scalar_one_or_none()
    if user is None or not user.is_active:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid refresh token")
    # Prise de possession atomique (audit lot T) : UPDATE conditionnel, un seul
    # /refresh concurrent gagne. rowcount == 0 → inconnu, déjà utilisé, expiré.
    claimed = await session.execute(
        update(RefreshToken)
        .where(
            RefreshToken.token_hash == fingerprint,
            RefreshToken.revoked.is_(False),
            RefreshToken.expires_at > utcnow(),
        )
        .values(revoked=True)
    )
    # `session.execute(update(...))` retourne un `CursorResult` à l'exécution
    # (qui possède `rowcount`) ; les stubs SQLAlchemy élargissent le type de
    # retour en `Result` (pattern documenté SQLAlchemy 2.0).
    if claimed.rowcount == 0:  # ty: ignore[missing-attribute]
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid refresh token")
    await session.commit()
    return await _issue_tokens(session, user)


@router.get("/me", response_model=UserOut)
async def me(
    principal: Principal = Depends(get_principal),
    session: AsyncSession = Depends(get_session),
):
    result = await session.execute(select(User).where(User.id == principal.user_id))
    user = result.scalar_one_or_none()
    if user is None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid token")
    try:
        settings = json.loads(user.settings) if user.settings else {}
    except Exception:
        settings = {}
    return UserOut(
        id=user.id,
        email=user.email,
        is_admin=user.is_admin,
        settings=settings,
        pending_email=user.pending_email,
        totp=user.totp_secret is not None,
    )


@router.patch("/me", response_model=UserOut)
async def update_settings(
    data: UserSettingsIn,
    principal: Principal = Depends(get_principal),
    session: AsyncSession = Depends(get_session),
):
    result = await session.execute(select(User).where(User.id == principal.user_id))
    user = result.scalar_one_or_none()
    if user is None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid token")
    user.settings = json.dumps(data.settings)
    await session.commit()
    return UserOut(
        id=user.id,
        email=user.email,
        is_admin=user.is_admin,
        settings=data.settings,
        pending_email=user.pending_email,
        totp=user.totp_secret is not None,
    )


@router.post("/verify-email", status_code=status.HTTP_204_NO_CONTENT)
async def verify_email(
    request: Request,
    data: VerifyEmailIn,
    session: AsyncSession = Depends(get_session),
):
    await _verify_email_limiter.check(f"verify:{client_key(request)}")
    result = await session.execute(select(User).where(User.email_token == data.token))
    user = result.scalar_one_or_none()
    if user is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Code de vérification invalide")
    # MD-3 (prod3) : le code expire 24 h après émission. Un NULL
    # email_token_created_at (comptes créés avant la migration / tests)
    # reste valable — le token est court et aléatoire, l'expiration
    # n'ajoute que de la robustesse.
    if user.email_token_created_at is not None:
        # Relecture SQLite = naïf-UTC (le format de stockage ne garde pas
        # l'offset) : supposé UTC, comme partout (contrat MD-1).
        created = user.email_token_created_at
        if created.tzinfo is None:
            created = created.replace(tzinfo=timezone.utc)
        age = datetime.now(timezone.utc) - created
        if age > timedelta(hours=24):
            raise HTTPException(
                status.HTTP_400_BAD_REQUEST,
                "Code expiré — utilisez « Renvoyer le code de vérification ».",
            )
    if user.pending_email is not None:
        # Collision (C1.1e) : l'email attendu est déjà pris par UN AUTRE
        # compte (email actif OU en attente) → rien n'est appliqué, 409,
        # l'état périmé est nettoyé (l'utilisateur relance change-email).
        taken = (
            await session.execute(
                select(User).where(
                    or_(
                        User.email == user.pending_email,
                        User.pending_email == user.pending_email,
                    ),
                    User.id != user.id,
                )
            )
        ).first()
        if taken is not None:
            user.pending_email = None
            await session.commit()
            raise HTTPException(
                status.HTTP_409_CONFLICT,
                "Cet email est déjà utilisé par un autre compte",
            )
        user.email = user.pending_email
        user.pending_email = None
    user.is_email_verified = True
    user.email_token = None
    await session.commit()
    return None


@router.post("/resend-verification", status_code=status.HTTP_204_NO_CONTENT)
async def resend_verification(
    request: Request,
    data: LoginIn,
    session: AsyncSession = Depends(get_session),
):
    await _login_limiter.check(f"resend:{client_key(request)}")
    result = await session.execute(select(User).where(User.email == data.email.lower()))
    user = result.scalar_one_or_none()
    # Un compte vérifié avec un changement d'email en attente doit pouvoir
    # se renvoyer le code (vers l'email en attente).
    if user is None or (user.is_email_verified and user.pending_email is None):
        return None
    token = new_email_token()
    user.email_token = token
    user.email_token_created_at = utcnow()
    await session.commit()
    _spawn_auth_email(_send_verification_email(user.pending_email or user.email, token))
    return None


@router.post("/change-email", status_code=status.HTTP_202_ACCEPTED)
async def change_email(
    request: Request,
    data: ChangeEmailIn,
    principal: Principal = Depends(get_principal),
    session: AsyncSession = Depends(get_session),
):
    await _change_email_limiter.check(f"change-email:{client_key(request)}")
    result = await session.execute(select(User).where(User.id == principal.user_id))
    user = result.scalar_one_or_none()
    if user is None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid token")
    new_email = data.new_email.lower()
    # Le mot de passe d'abord (audit lot T) : un mdp mauvais ne doit jamais
    # vérifier le TOTP — sinon oracle de brute-force 2FA avec session volée.
    if not verify_password(user.password_hash, data.password):
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid credentials")
    if user.totp_secret and not (
        data.totp_code and verify_totp(user.totp_secret, data.totp_code)
    ):
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Code 2FA requis ou invalide")
    if new_email == user.email:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Cet email est déjà le vôtre")
    existing = (
        await session.execute(select(User).where(User.email == new_email))
    ).scalar_one_or_none()
    if existing is not None:
        raise HTTPException(status.HTTP_409_CONFLICT, "Cet email est déjà utilisé")
    if not settings.SMTP_ENABLED:
        raise HTTPException(
            status.HTTP_503_SERVICE_UNAVAILABLE,
            "Vérification email indisponible (SMTP non configuré)",
        )
    user.pending_email = new_email
    token = new_email_token()
    user.email_token = token
    user.email_token_created_at = utcnow()
    await session.commit()
    _spawn_auth_email(_send_change_email(new_email, token))
    return None


@router.post("/change-password", response_model=ChangePasswordOut)
async def change_password(
    request: Request,
    data: ChangePasswordIn,
    principal: Principal = Depends(get_principal),
    session: AsyncSession = Depends(get_session),
):
    """Changement de mot de passe self-service — endpoint HUMAIN durci
    (spec 2026-12-08-change-password-w2, remplace MD-5 de 2026-12-07).

    - clé d'API refusée (403) : la finalité = prouver la possession du
      mot de passe courant, pas un canal d'automation ;
    - verrou 5 échecs / 10 min par compte ET par IP (deux seaux actifs),
      vérifié avant argon2 ; réinitialisé dès que current_password est
      prouvé ;
    - 2FA (TOTP) exigée si activée, comme login/change-email ;
    - réponse SANS jeton (200 + confirmation) : MD-2 conservé, TOUS les
      refresh tokens du compte sont révoqués — chaque appareil (y compris
      celui-ci) se reconnecte avec le nouveau mot de passe."""
    log = logging.getLogger("tapitask")
    ip = client_key(request)
    # W2-4 : même garde que require_admin (via != "jwt") — une clé d'API
    # (automation) n'a rien à faire sur un endpoint d'authentification
    # humaine.
    if principal.via != "jwt":
        log.info(
            "auth.change_password refused reason=api_key user=%s", principal.user_id
        )
        raise HTTPException(
            status.HTTP_403_FORBIDDEN,
            "Session required — API keys are not allowed on this endpoint",
        )
    result = await session.execute(select(User).where(User.id == principal.user_id))
    user = result.scalar_one_or_none()
    if user is None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid token")
    # W2-2 : deux seaux INSÉPARABLES (compte + IP) — un 429 suffit. Le
    # verrou est vérifié AVANT argon2 : le brute-force ne travaille pas.
    ip_key = f"cpw:{ip}"
    user_key = f"cpw-user:{principal.user_id}"
    if _is_bucket_locked(
        _change_pw_failures, ip_key, _CHANGE_PW_TTL, _CHANGE_PW_MAX_FAILURES
    ) or _is_bucket_locked(
        _change_pw_failures, user_key, _CHANGE_PW_TTL, _CHANGE_PW_MAX_FAILURES
    ):
        log.info(
            "auth.change_password refused reason=locked_out user=%s ip=%s",
            principal.user_id,
            ip,
        )
        raise HTTPException(
            status.HTTP_429_TOO_MANY_REQUESTS, "Too many failed attempts, try later"
        )
    # Mot de passe actuel TOUJOURS requis et vérifié EN PREMIER (même
    # ordre que change-email, audit lot T) : un current faux ne doit rien
    # révéler sur le nouveau. 401 générique — même détail que le login,
    # pas d'oracle.
    if not verify_password(user.password_hash, data.current_password):
        _record_failure(_change_pw_failures, ip_key, _CHANGE_PW_TTL)
        _record_failure(_change_pw_failures, user_key, _CHANGE_PW_TTL)
        log.info(
            "auth.change_password refused reason=bad_current user=%s ip=%s",
            principal.user_id,
            ip,
        )
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid credentials")
    # W2-3 : 2FA si activée — même motif que login/change-email (le mdp
    # d'abord, puis le code ; « requis ou invalide » = pas d'oracle).
    # L'échec TOTP compte dans le verrou (parité lot T : sans ça, un
    # porteur de session + mdp valides a un oracle TOTP non borné).
    if user.totp_secret and not (
        data.totp_code and verify_totp(user.totp_secret, data.totp_code)
    ):
        _record_failure(_change_pw_failures, ip_key, _CHANGE_PW_TTL)
        _record_failure(_change_pw_failures, user_key, _CHANGE_PW_TTL)
        log.info(
            "auth.change_password refused reason=bad_totp user=%s ip=%s",
            principal.user_id,
            ip,
        )
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Code 2FA requis ou invalide")
    # current_password (et le TOTP éventuel) PROUVÉS : le compteur est
    # réinitialisé. Les échecs comptés sont des échecs current/TOTP — un
    # new_password rejeté ci-dessous (400) ne doit pas verrouiller plus
    # longtemps que les 5 échecs de current prévus par le contrat.
    _change_pw_failures.pop(ip_key, None)
    _change_pw_failures.pop(user_key, None)
    if data.new_password == data.current_password:
        raise HTTPException(
            status.HTTP_400_BAD_REQUEST,
            "Le nouveau mot de passe doit être différent de l'actuel",
        )
    # Même règle que register (RegisterIn : 10–128 caractères + blacklist
    # commune) — ici en 400 avec détail explicite (spec MD-3).
    if not 10 <= len(data.new_password) <= 128:
        raise HTTPException(
            status.HTTP_400_BAD_REQUEST,
            "Le nouveau mot de passe doit contenir entre 10 et 128 caractères",
        )
    if data.new_password.lower() in COMMON_PASSWORDS:
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Mot de passe trop courant")
    user.password_hash = hash_password(data.new_password)
    # MD-2 conservé : TOUS les refresh tokens du compte sont révoqués (y
    # compris la session courante). W2-5 : plus de nouveaux tokens émis —
    # la réponse est une confirmation seule ; commit atomique hash +
    # révocation (avant : `_issue_tokens` committait l'ensemble).
    await session.execute(
        update(RefreshToken).where(RefreshToken.user_id == user.id).values(revoked=True)
    )
    await session.commit()
    log.info("auth.change_password success user=%s ip=%s", user.id, ip)
    return ChangePasswordOut()


@router.post("/totp/setup", response_model=TotpSetupOut)
async def totp_setup(
    principal: Principal = Depends(get_principal),
    session: AsyncSession = Depends(get_session),
):
    """Generate a TOTP secret (not yet active until /totp/enable with a valid code)."""
    result = await session.execute(select(User).where(User.id == principal.user_id))
    user = result.scalar_one_or_none()
    if user is None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid token")
    # MD-2 (prod3) : le secret n'est PLUS persisté au setup — sans enable,
    # le compte ne reste pas verrouillé par un secret jamais activé.
    # Le secret voyage dans un token court signé (~10 min) ; il n'est
    # persisté que par /totp/enable.
    secret = new_totp_secret()
    token = create_totp_setup_token(principal.user_id, secret)
    return TotpSetupOut(secret=secret, uri=totp_uri(secret, user.email), token=token)


@router.post("/totp/enable", status_code=status.HTTP_204_NO_CONTENT)
async def totp_enable(
    data: TotpEnableIn,
    principal: Principal = Depends(get_principal),
    session: AsyncSession = Depends(get_session),
):
    result = await session.execute(select(User).where(User.id == principal.user_id))
    user = result.scalar_one_or_none()
    if user is None:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid token")
    if data.disable:
        # MD-2 (prod3) : disable exige un code TOTP VALIDE contre le secret
        # courant (pas le mdp — l'a l'authenticator à la main pour
        # désactiver).
        if not user.totp_secret or not (
            data.code and verify_totp(user.totp_secret, data.code)
        ):
            raise HTTPException(status.HTTP_400_BAD_REQUEST, "Code invalide")
        user.totp_secret = None
        await session.commit()
        await hub.notify_users([user.id], {"kind": "totp.disabled"})
        return None
    # enable : token de setup valide (expiré ~10 min, émis pour CE user) +
    # code TOTP valide contre le secret du token → persister le secret.
    try:
        payload = decode_token(data.token or "", "totp_setup")
    except Exception:
        raise HTTPException(
            status.HTTP_400_BAD_REQUEST, "Token de setup invalide ou expiré"
        )
    if payload.get("sub") != str(principal.user_id) or not payload.get("secret"):
        raise HTTPException(
            status.HTTP_400_BAD_REQUEST, "Token de setup invalide ou expiré"
        )
    secret = payload["secret"]
    if not (data.code and verify_totp(secret, data.code)):
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "Code invalide")
    user.totp_secret = secret
    await session.commit()
    await hub.notify_users([user.id], {"kind": "totp.enabled"})
    return None


@router.post("/logout", status_code=status.HTTP_204_NO_CONTENT)
async def logout(data: RefreshIn, session: AsyncSession = Depends(get_session)):
    fingerprint = token_fingerprint(data.refresh_token)
    result = await session.execute(
        select(RefreshToken).where(RefreshToken.token_hash == fingerprint)
    )
    stored = result.scalar_one_or_none()
    if stored is not None:
        stored.revoked = True
        await session.commit()
    return None


async def _issue_tokens(session: AsyncSession, user: User) -> TokenOut:
    refresh = create_refresh_token(user.id)
    session.add(
        RefreshToken(
            user_id=user.id,
            token_hash=token_fingerprint(refresh),
            expires_at=utcnow() + timedelta(seconds=settings.REFRESH_TOKEN_TTL),
        )
    )
    await session.commit()
    return TokenOut(access_token=create_access_token(user.id), refresh_token=refresh)
