# Relay server

FastAPI relay for the keyed fingerprints from `packages/engine` (`FingerprintSet.toJson()`).
It stores opaque tags only. In-memory today; PostgreSQL (metadata only) goes behind `Store`.

| Method | Path | Body / query |
|---|---|---|
| POST | `/v1/{owner}/fingerprints` | `{device_id, doc, fields: {fieldTag: valueTag}}` |
| GET | `/v1/{owner}/changes?device_id=..&since=N` | entries from the owner's other devices after `N` |

`owner` is a random pairing token (16-128 chars) shared between the owner's devices, not an account.

What the server can learn: message timing and counts, device ids, how many fields a document has.
What it cannot learn: content, field names, values, or whether a tag matches a known file
(tags are HMAC-SHA256 under a key it never sees).

Storage: memory by default. Set `DATABASE_URL` to use SQL, for example PostgreSQL from
`docker-compose.yml`:

```bash
docker compose up -d db
set DATABASE_URL=postgresql+psycopg://docuveil:docuveil_dev@localhost:55432/docuveil
```

The tests run the same cases against memory, SQLite and, when `TEST_DATABASE_URL` is set to the
URL above, PostgreSQL 16 (verified 2026-10-27, all pass).

```bash
py -3.12 -m venv .venv
.venv\Scripts\pip install -r requirements.txt
.venv\Scripts\python -m pytest
.venv\Scripts\python -m uvicorn app.main:app --reload
```

## Accounts

With `REQUIRE_LOGIN=1` (the hosted relay) every relay call needs a signed-in account:
`Authorization: Bearer <token>` from `POST /v1/account/register` or `POST /v1/account/login`
(`{email, password}`). The first account to use a mailbox (owner token) claims it; other
accounts get 403. `GET /v1/account`, `POST /v1/account/logout`, and `DELETE /v1/account`
(removes the account and every fingerprint its devices sent). Passwords are hashed with scrypt
and a per-user salt; session tokens are stored only as SHA-256 hashes. Five wrong passwords lock
that email for 15 minutes. The account adds an email address to what the server knows; it still
never sees documents, field names or values. The local demo relay (`scripts/start-relay.ps1`)
leaves accounts off.

## Hosting (Render + Neon, both free)

1. **Neon** (neon.tech): create a project; copy its connection string (`postgresql://...`).
2. **Render** (render.com): New, Blueprint, pick this GitHub repository. It reads `render.yaml`
   and asks for `DATABASE_URL`: paste the Neon string. Deploy.
3. Open `https://<service>.onrender.com/health`; it should say `{"ok":true,"login":true}`.
4. In the app: Devices and sync, put that `https://...` address as the relay, then sign in.

The free Render service sleeps after about 15 minutes without requests; the next request takes
roughly 30 to 50 seconds to wake it.
