"""Thin relay for keyed fingerprints. It stores only opaque HMAC tags.

The server never gets document content, field names or plain hashes. It does
see which device sent a message and when; state that in the paper's threat model.
Storage is behind `Store` so PostgreSQL can replace the in-memory version.
"""

import os
import time
from typing import Protocol

from fastapi import FastAPI, Header, HTTPException
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field

from .accounts import AccountError, Accounts


class FingerprintIn(BaseModel):
    device_id: str = Field(min_length=1, max_length=64)
    doc: str = Field(min_length=64, max_length=64)  # hex HMAC-SHA256 tag
    fields: dict[str, str] = Field(max_length=64)  # field tag -> value tag


class Credentials(BaseModel):
    email: str = Field(max_length=254)
    password: str = Field(max_length=256)


class Store(Protocol):
    def put(self, owner: str, fp: FingerprintIn) -> int: ...
    def changes(self, owner: str, since: int, device_id: str) -> list[dict]: ...
    def forget(self, owner: str) -> None: ...


class MemoryStore:
    """Per-owner append-only log. `owner` is a pairing token chosen by the app."""

    def __init__(self) -> None:
        self.log: dict[str, list[dict]] = {}

    def put(self, owner: str, fp: FingerprintIn) -> int:
        entries = self.log.setdefault(owner, [])
        entries.append({"seq": len(entries) + 1, "ts": time.time(), **fp.model_dump()})
        return len(entries)

    def changes(self, owner: str, since: int, device_id: str) -> list[dict]:
        return [e for e in self.log.get(owner, []) if e["seq"] > since and e["device_id"] != device_id]

    def forget(self, owner: str) -> None:
        self.log.pop(owner, None)


def create_app(store: Store | None = None, accounts: Accounts | None = None) -> FastAPI:
    """With `accounts`, every relay call needs a signed-in account
    (`Authorization: Bearer <token>`) that owns the mailbox. Without it (local
    demo relay, tests), anyone holding a mailbox's owner token may use it."""
    app = FastAPI(title="Docuveil relay")
    st = store or MemoryStore()

    @app.exception_handler(AccountError)
    def account_error(_, e: AccountError):
        return JSONResponse({"detail": e.message}, status_code=e.status)

    def bearer(authorization: str | None) -> str | None:
        if authorization and authorization.lower().startswith("bearer "):
            return authorization[7:].strip()
        return None

    def allowed(owner: str, authorization: str | None) -> None:
        if not (16 <= len(owner) <= 128):
            raise HTTPException(422, "owner token must be 16-128 characters")
        if accounts is not None:
            accounts.check_mailbox(accounts.user_for(bearer(authorization)), owner)

    @app.get("/health")
    def health() -> dict:
        return {"ok": True, "login": accounts is not None}

    @app.post("/v1/account/register")
    def register(c: Credentials) -> dict:
        if accounts is None:
            raise HTTPException(404, "This relay has no accounts.")
        return {"token": accounts.register(c.email, c.password), "email": c.email.strip().lower()}

    @app.post("/v1/account/login")
    def login(c: Credentials) -> dict:
        if accounts is None:
            raise HTTPException(404, "This relay has no accounts.")
        return {"token": accounts.login(c.email, c.password), "email": c.email.strip().lower()}

    @app.get("/v1/account")
    def me(authorization: str | None = Header(None)) -> dict:
        if accounts is None:
            raise HTTPException(404, "This relay has no accounts.")
        return {"email": accounts.email_of(accounts.user_for(bearer(authorization)))}

    @app.post("/v1/account/logout")
    def logout(authorization: str | None = Header(None)) -> dict:
        if accounts is not None and bearer(authorization):
            accounts.logout(bearer(authorization))
        return {"ok": True}

    @app.delete("/v1/account")
    def delete_account(authorization: str | None = Header(None)) -> dict:
        """Deletes the account and every fingerprint its devices sent."""
        if accounts is None:
            raise HTTPException(404, "This relay has no accounts.")
        for owner in accounts.delete_account(accounts.user_for(bearer(authorization))):
            st.forget(owner)
        return {"ok": True}

    @app.post("/v1/{owner}/fingerprints")
    def post_fingerprint(owner: str, fp: FingerprintIn, authorization: str | None = Header(None)) -> dict:
        allowed(owner, authorization)
        return {"seq": st.put(owner, fp)}

    @app.get("/v1/{owner}/changes")
    def get_changes(owner: str, device_id: str, since: int = 0, authorization: str | None = Header(None)) -> dict:
        """Fingerprints sent by the owner's other devices after `since`; the
        app compares them with its own and decides whether to alert."""
        allowed(owner, authorization)
        return {"changes": st.changes(owner, since, device_id)}

    return app


def sqlalchemy_url(url: str) -> str:
    """Hosts such as Neon give `postgresql://...` (or `postgres://`); SQLAlchemy
    needs the driver named."""
    for prefix in ("postgres://", "postgresql://"):
        if url.startswith(prefix):
            return "postgresql+psycopg://" + url[len(prefix):]
    return url


def _default_store() -> Store:
    """PostgreSQL (or any SQLAlchemy URL) when DATABASE_URL is set, else memory."""
    url = os.environ.get("DATABASE_URL")
    if not url:
        return MemoryStore()
    from .store_sql import SqlStore

    return SqlStore(sqlalchemy_url(url))


def _default_accounts() -> Accounts | None:
    """Accounts are on when REQUIRE_LOGIN=1 (the hosted relay). The local demo
    relay leaves it off."""
    if os.environ.get("REQUIRE_LOGIN") != "1":
        return None
    return Accounts(sqlalchemy_url(os.environ.get("DATABASE_URL", "sqlite://")))


app = create_app(_default_store(), _default_accounts())
