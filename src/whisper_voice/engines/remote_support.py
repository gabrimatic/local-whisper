# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""
Endpoint, location and credential helpers for the remote transcription engine.

The remote engine is the only path in Local Whisper that can send audio off
this Mac, so everything that decides *where* audio goes and *which* secret
travels with it lives here, in one small module:

  - ``resolve_endpoint`` turns whatever the user pasted (a base URL, a full
    ``/audio/transcriptions`` URL, a bare host) into one validated endpoint.
  - ``classify_host`` says whether that endpoint is this Mac, the local
    network, or the internet, so every surface can label it honestly.
  - The API key is stored in the macOS login Keychain, one item per host, so a
    key saved for one server is never sent to another.
"""

from __future__ import annotations

import ipaddress
import os
import re
import subprocess
from dataclasses import dataclass
from urllib.parse import urlsplit, urlunsplit

KEYCHAIN_SERVICE = "com.local-whisper.remote"
API_KEY_ENV = "LOCAL_WHISPER_REMOTE_API_KEY"
SECURITY_BIN = "/usr/bin/security"

LOCATION_THIS_MAC = "this_mac"
LOCATION_LAN = "lan"
LOCATION_INTERNET = "internet"

_TRANSCRIPTIONS_SUFFIX = "/audio/transcriptions"
_MAX_KEY_LENGTH = 4096
# Characters every mainstream API key, bearer token and JWT is made of. The
# key is handed to `security -i` on stdin inside double quotes, so anything
# that could end the quoted string is refused instead of escaped.
_KEY_RE = re.compile(r"^[A-Za-z0-9._~+/=:@-]+$")
_HOST_LABEL_RE = re.compile(r"^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$")


class RemoteConfigError(ValueError):
    """The remote engine settings cannot be used as written."""


@dataclass(frozen=True)
class RemoteEndpoint:
    """A validated remote transcription endpoint."""

    transcriptions_url: str
    models_url: str | None
    base_url: str
    host: str          # hostname only, lowercased
    account: str       # host[:port], the Keychain account for this server
    location: str      # LOCATION_*
    scheme: str

    @property
    def is_off_device(self) -> bool:
        return self.location != LOCATION_THIS_MAC

    @property
    def location_label(self) -> str:
        return location_label(self.location)


def location_label(location: str) -> str:
    return {
        LOCATION_THIS_MAC: "This Mac",
        LOCATION_LAN: "Local network",
        LOCATION_INTERNET: "Internet",
    }.get(location, "Unknown")


# One number, hex, or dotted groups of them: "134744072", "0x08080808",
# "8.8.2056". The system resolver reads these as IPv4 addresses (134744072 is
# 8.8.8.8), so they are never the name of a machine on the local network.
_NUMERIC_HOST_RE = re.compile(r"^(?:0[xX][0-9A-Fa-f]+|[0-9]+)(?:\.(?:0[xX][0-9A-Fa-f]+|[0-9]+))*$")


def is_numeric_host(host: str) -> bool:
    """True for a host written as numbers that is not a plain IP address."""
    name = (host or "").strip().strip("[]").rstrip(".")
    if not _NUMERIC_HOST_RE.match(name):
        return False
    try:
        ipaddress.ip_address(name)
    except ValueError:
        return True
    return False


def classify_host(host: str) -> str:
    """Classify a hostname or IP literal as this Mac, the LAN, or the internet.

    Only what the name itself proves is trusted: an IP literal in a private
    range, ``localhost``, a ``.local`` Bonjour name, or a single-label name
    that can only resolve on the local network. A dotted DNS name counts as
    the internet even if it currently resolves to a private address, because
    that can change between the check and the request.
    """
    name = (host or "").strip().strip("[]").rstrip(".").lower()
    if not name:
        return LOCATION_INTERNET
    if name == "localhost" or name.endswith(".localhost"):
        return LOCATION_THIS_MAC
    try:
        ip = ipaddress.ip_address(name.split("%", 1)[0])
    except ValueError:
        ip = None
    if ip is not None:
        mapped = getattr(ip, "ipv4_mapped", None)
        if mapped is not None:
            ip = mapped
        if ip.is_loopback:
            return LOCATION_THIS_MAC
        if ip.is_unspecified:
            return LOCATION_THIS_MAC
        if ip.is_private or ip.is_link_local:
            return LOCATION_LAN
        # Carrier-grade NAT space, used by Tailscale and similar overlays.
        if ip.version == 4 and ip in ipaddress.ip_network("100.64.0.0/10"):
            return LOCATION_LAN
        return LOCATION_INTERNET
    if is_numeric_host(name):
        # An IP address in an old spelling. Where it points is not judged
        # here; it is never trusted as a local name.
        return LOCATION_INTERNET
    if name.endswith(".local") or name.endswith(".lan") or name.endswith(".home.arpa"):
        return LOCATION_LAN
    if "." not in name:
        return LOCATION_LAN
    return LOCATION_INTERNET


def resolve_endpoint(raw_url: str) -> RemoteEndpoint:
    """Validate and normalize a user-supplied server address.

    Accepted forms:
      https://api.example.com/v1
      https://api.example.com/v1/audio/transcriptions
      https://api.example.com            (-> /v1)
      api.example.com/v1                 (-> https://)
      192.168.1.20:8000                  (-> http://, private address)
      https://x.openai.azure.com/openai/deployments/d/audio/transcriptions?api-version=...

    Raises RemoteConfigError with a sentence a person can act on.
    """
    text = (raw_url or "").strip()
    if not text:
        raise RemoteConfigError("Enter the server address first.")
    if any(ch.isspace() for ch in text) or any(ord(ch) < 32 for ch in text):
        raise RemoteConfigError("The server address cannot contain spaces.")

    if "://" not in text:
        # No scheme: decide from the host so a LAN box works as typed while a
        # public host never silently falls back to cleartext.
        probe = urlsplit("//" + text)
        scheme = "http" if classify_host(probe.hostname or "") != LOCATION_INTERNET else "https"
        text = f"{scheme}://{text}"

    try:
        parts = urlsplit(text)
        port = parts.port
    except ValueError as exc:
        raise RemoteConfigError(f"That server address is not valid ({exc}).") from exc

    scheme = (parts.scheme or "").lower()
    if scheme not in ("http", "https"):
        raise RemoteConfigError("The server address must start with https:// or http://.")
    host = (parts.hostname or "").lower()
    if not host:
        raise RemoteConfigError("The server address is missing a host name.")
    if parts.username or parts.password:
        raise RemoteConfigError(
            "Do not put a user name or password in the address. Save the API key separately."
        )
    if parts.fragment:
        raise RemoteConfigError("The server address cannot contain a # fragment.")
    try:
        ipaddress.ip_address(host.split("%", 1)[0])
    except ValueError:
        if is_numeric_host(host):
            raise RemoteConfigError(
                f"'{host}' is not a plain IP address. Write it as four numbers, for example 192.168.1.5."
            ) from None
        labels = host.rstrip(".").split(".")
        if not all(_HOST_LABEL_RE.match(label) for label in labels):
            raise RemoteConfigError(f"'{host}' is not a valid host name.") from None

    location = classify_host(host)
    if scheme == "http" and location == LOCATION_INTERNET:
        raise RemoteConfigError(
            "Use https:// for a server on the internet. Plain http:// would send "
            "your audio and API key unencrypted. http:// is only allowed for this "
            "Mac and private network addresses."
        )

    path = re.sub(r"/{2,}", "/", parts.path or "")
    path = path.rstrip("/")
    query = parts.query
    if path.lower().endswith(_TRANSCRIPTIONS_SUFFIX):
        base_path = path[: -len(_TRANSCRIPTIONS_SUFFIX)]
        transcriptions_path = path
    else:
        if query:
            raise RemoteConfigError(
                "An address with ?parameters must be the full "
                "…/audio/transcriptions URL."
            )
        base_path = path or "/v1"
        transcriptions_path = base_path + _TRANSCRIPTIONS_SUFFIX

    netloc = host if ":" not in host else f"[{host}]"
    default_port = 443 if scheme == "https" else 80
    if port is not None and port != default_port:
        netloc = f"{netloc}:{port}"
    account = netloc

    transcriptions_url = urlunsplit((scheme, netloc, transcriptions_path, query, ""))
    base_url = urlunsplit((scheme, netloc, base_path, "", ""))
    # Deployment-style URLs (Azure) have no sibling /models route.
    models_url = None
    if not query and "/deployments/" not in base_path.lower():
        models_url = urlunsplit((scheme, netloc, base_path + "/models", "", ""))

    return RemoteEndpoint(
        transcriptions_url=transcriptions_url,
        models_url=models_url,
        base_url=base_url,
        host=host,
        account=account,
        location=location,
        scheme=scheme,
    )


def try_resolve_endpoint(raw_url: str) -> tuple[RemoteEndpoint | None, str | None]:
    """resolve_endpoint that returns (endpoint, error) instead of raising."""
    try:
        return resolve_endpoint(raw_url), None
    except RemoteConfigError as exc:
        return None, str(exc)


# ---------------------------------------------------------------------------
# API key storage (macOS login Keychain, one item per server)
# ---------------------------------------------------------------------------

def validate_api_key(key: str) -> str:
    """Return the trimmed key or raise RemoteConfigError."""
    cleaned = (key or "").strip()
    if cleaned.lower().startswith("bearer "):
        cleaned = cleaned[7:].strip()
    if not cleaned:
        raise RemoteConfigError("The API key is empty.")
    if len(cleaned) > _MAX_KEY_LENGTH:
        raise RemoteConfigError("That API key is too long to be valid.")
    if not _KEY_RE.match(cleaned):
        raise RemoteConfigError(
            "That API key contains characters keys do not use (spaces or quotes). "
            "Copy it again from your provider."
        )
    return cleaned


def _valid_account(account: str) -> bool:
    return bool(account) and len(account) <= 300 and re.match(r"^[A-Za-z0-9.\-:\[\]%_]+$", account) is not None


def keychain_get(account: str) -> str | None:
    """Read the API key saved for a server, or None."""
    if not _valid_account(account):
        return None
    try:
        result = subprocess.run(
            [SECURITY_BIN, "find-generic-password", "-s", KEYCHAIN_SERVICE, "-a", account, "-w"],
            capture_output=True,
            text=True,
            timeout=10,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    if result.returncode != 0:
        return None
    value = result.stdout.rstrip("\n")
    return value or None


def keychain_set(account: str, key: str) -> None:
    """Save (or replace) the API key for a server.

    The secret goes to `security -i` on stdin, never on a command line, so it
    cannot be read from the process list.
    """
    if not _valid_account(account):
        raise RemoteConfigError("Set a valid server address before saving a key.")
    cleaned = validate_api_key(key)
    command = (
        f'add-generic-password -U -s "{KEYCHAIN_SERVICE}" -a "{account}" '
        f'-l "Local Whisper remote server ({account})" -w "{cleaned}"\n'
    )
    try:
        result = subprocess.run(
            [SECURITY_BIN, "-i"],
            input=command,
            capture_output=True,
            text=True,
            timeout=15,
            check=False,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        raise RemoteConfigError("The Keychain is not available right now.") from exc
    # `security -i` reports per-command failures on stderr with exit code 0,
    # so confirm by reading the item back.
    if result.returncode != 0 or keychain_get(account) != cleaned:
        raise RemoteConfigError(
            "The API key could not be saved to the Keychain. Unlock the login "
            "keychain and try again."
        )


def keychain_delete(account: str) -> bool:
    """Remove the saved key for a server. Returns True if one was removed."""
    if not _valid_account(account):
        return False
    try:
        result = subprocess.run(
            [SECURITY_BIN, "delete-generic-password", "-s", KEYCHAIN_SERVICE, "-a", account],
            capture_output=True,
            text=True,
            timeout=10,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return False
    return result.returncode == 0


def api_key_for(endpoint: RemoteEndpoint) -> tuple[str | None, str]:
    """Return (key, source) for an endpoint. source is keychain, env or none.

    The environment variable exists for headless and scripted setups; it is
    only consulted when the Keychain has nothing for this server.
    """
    key = keychain_get(endpoint.account)
    if key:
        return key, "keychain"
    env_key = os.environ.get(API_KEY_ENV, "").strip()
    if env_key:
        try:
            return validate_api_key(env_key), "env"
        except RemoteConfigError:
            return None, "none"
    return None, "none"


def redact(text: str, *secrets: str | None) -> str:
    """Strip secrets and bearer-looking tokens from text bound for logs or UI."""
    out = str(text)
    for secret in secrets:
        if secret:
            out = out.replace(secret, "[key]")
    out = re.sub(r"(?i)(bearer\s+)[A-Za-z0-9._~+/=:@-]{8,}", r"\1[key]", out)
    out = re.sub(r"\b(sk|gsk|pk|rk)[-_][A-Za-z0-9_-]{12,}", "[key]", out)
    return out


__all__ = [
    "API_KEY_ENV",
    "KEYCHAIN_SERVICE",
    "LOCATION_INTERNET",
    "LOCATION_LAN",
    "LOCATION_THIS_MAC",
    "RemoteConfigError",
    "RemoteEndpoint",
    "api_key_for",
    "classify_host",
    "keychain_delete",
    "keychain_get",
    "keychain_set",
    "is_numeric_host",
    "location_label",
    "redact",
    "resolve_endpoint",
    "try_resolve_endpoint",
    "validate_api_key",
]
