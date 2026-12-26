"""Signing in to Google and Microsoft, and the tokens that come from it."""

import base64
import hashlib
import json
import secrets
from datetime import timedelta
from urllib.parse import urlencode

import requests
from cryptography.fernet import InvalidToken
from django.conf import settings
from django.utils import timezone

from .crypto import decrypt, encrypt
from .models import Connection, Service, SignInAttempt

TIMEOUT = 10
ATTEMPT_MINUTES = 15

_GOOGLE = {
    "client": "google",
    "authorize": "https://accounts.google.com/o/oauth2/v2/auth",
    "token": "https://oauth2.googleapis.com/token",
    # Google only gives a refresh token when it asks the user again.
    "extra": {"access_type": "offline", "prompt": "consent"},
}
PROVIDERS = {
    Service.GOOGLE_CALENDAR: {
        **_GOOGLE,
        "scopes": [
            "openid",
            "email",
            "https://www.googleapis.com/auth/calendar.events",
            "https://www.googleapis.com/auth/calendar.calendarlist.readonly",
        ],
    },
    Service.GOOGLE_BUSINESS: {
        **_GOOGLE,
        "scopes": ["openid", "email", "https://www.googleapis.com/auth/business.manage"],
    },
    Service.MICROSOFT_CALENDAR: {
        "client": "microsoft",
        "authorize": "https://login.microsoftonline.com/common/oauth2/v2.0/authorize",
        "token": "https://login.microsoftonline.com/common/oauth2/v2.0/token",
        "extra": {"prompt": "select_account"},
        "scopes": ["openid", "email", "offline_access", "Calendars.ReadWrite"],
    },
}


# Other errors are a mistake in the settings of DocMe, which signing in again cannot fix.
REFUSALS = {"invalid_grant", "interaction_required", "consent_required", "login_required"}


class SignInFailed(Exception):
    """The message is written for the doctor."""


class NeedsSignIn(Exception):
    """The permission is gone. The doctor has to connect the account again."""


def is_configured(service):
    return all(settings.OAUTH_CLIENTS[PROVIDERS[service]["client"]])


def start(user, service):
    """The page of Google or Microsoft to send the doctor to."""
    provider = PROVIDERS[service]
    verifier = secrets.token_urlsafe(64)
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest())
    SignInAttempt.objects.filter(
        created_at__lt=timezone.now() - timedelta(minutes=ATTEMPT_MINUTES)
    ).delete()
    attempt = SignInAttempt.objects.create(
        state=secrets.token_urlsafe(32), user=user, service=service, verifier=verifier
    )
    return f"{provider['authorize']}?" + urlencode(
        {
            "client_id": settings.OAUTH_CLIENTS[provider["client"]][0],
            "redirect_uri": settings.PROVIDER_APP_URL,
            "response_type": "code",
            "scope": " ".join(provider["scopes"]),
            "state": attempt.state,
            "code_challenge": challenge.decode().rstrip("="),
            "code_challenge_method": "S256",
            **provider["extra"],
        }
    )


def finish(user, state, code):
    """Trades [code] for tokens. Only the doctor who started may finish, once."""
    attempt = SignInAttempt.objects.filter(
        state=state,
        user=user,
        created_at__gte=timezone.now() - timedelta(minutes=ATTEMPT_MINUTES),
    ).first()
    # Deleting decides which of two answers at once goes on.
    if attempt is None or not SignInAttempt.objects.filter(state=state).delete()[0]:
        raise SignInFailed("This sign-in has expired. Please start again.")
    tokens = _ask_for_tokens(
        attempt.service,
        grant_type="authorization_code",
        code=code,
        code_verifier=attempt.verifier,
        redirect_uri=settings.PROVIDER_APP_URL,
    )
    if tokens is None:
        raise SignInFailed("The sign-in was not accepted. Please start again.")
    provider = PROVIDERS[attempt.service]
    if provider["client"] == "google":
        # Google lets the user untick what DocMe asks for.
        granted = tokens.get("scope", "").split()
        if any(s.startswith("https:") and s not in granted for s in provider["scopes"]):
            raise SignInFailed("Please start again and tick every box Google shows for DocMe.")
    connection, _ = Connection.objects.update_or_create(
        user=user,
        service=attempt.service,
        defaults={
            "account": _email(tokens.get("id_token", "")),
            "refresh_token": encrypt(tokens.get("refresh_token", "")),
            "needs_sign_in": False,
            **_access(tokens),
        },
    )
    return connection


def access_token(connection):
    """A token that works for at least a minute. Raises NeedsSignIn."""
    if connection.needs_sign_in:
        raise NeedsSignIn
    try:
        if connection.expires_at > timezone.now() + timedelta(minutes=1):
            return decrypt(connection.access_token)
        refresh = decrypt(connection.refresh_token) if connection.refresh_token else ""
    except InvalidToken:
        refresh = ""
    tokens = refresh and _ask_for_tokens(
        connection.service, grant_type="refresh_token", refresh_token=refresh
    )
    # The doctor may connect again or disconnect in the meantime. What they did stays.
    unchanged = Connection.objects.filter(
        pk=connection.pk, refresh_token=connection.refresh_token
    )
    if not tokens:
        connection.needs_sign_in = True
        unchanged.update(needs_sign_in=True)
        raise NeedsSignIn
    changes = _access(tokens)
    # Microsoft replaces it each time; Google leaves it out.
    if tokens.get("refresh_token"):
        changes["refresh_token"] = encrypt(tokens["refresh_token"])
    unchanged.update(**changes)
    for name, value in changes.items():
        setattr(connection, name, value)
    return tokens["access_token"]


def expire(connection):
    """For when the access token is refused early: [access_token] then gets a new one."""
    connection.expires_at = timezone.now()


def _ask_for_tokens(service, **grant):
    """None when the grant is refused. Raises requests.RequestException otherwise."""
    provider = PROVIDERS[service]
    client_id, client_secret = settings.OAUTH_CLIENTS[provider["client"]]
    response = requests.post(
        provider["token"],
        data={"client_id": client_id, "client_secret": client_secret, **grant},
        timeout=TIMEOUT,
    )
    if response.status_code == 400 and _error(response) in REFUSALS:
        return None
    response.raise_for_status()
    return response.json()


def _error(response):
    try:
        return response.json().get("error")
    except (ValueError, AttributeError):
        return None


def _access(tokens):
    return {
        "access_token": encrypt(tokens["access_token"]),
        "expires_at": timezone.now() + timedelta(seconds=int(tokens.get("expires_in", 3600))),
    }


def _email(id_token):
    """Only for showing which account it is, so the signature is not checked."""
    try:
        payload = id_token.split(".")[1]
        claims = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))
        return str(claims.get("email") or claims.get("preferred_username") or "")[:254]
    except (IndexError, ValueError, AttributeError):
        return ""
