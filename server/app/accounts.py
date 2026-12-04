"""Accounts for the hosted relay: email + password, and which pairing
mailboxes (owner tokens) belong to which account.

Only the login gate lives here. Documents never reach the server, and the
relay still stores only keyed fingerprints. Passwords are hashed with scrypt
(Python standard library) and a per-user salt; session tokens are random and
stored only as SHA-256 hashes, so a database leak gives no usable token.
"""

import hashlib
import hmac
import re
import secrets
import time

from sqlalchemy import Column, Float, ForeignKey, Integer, String, create_engine, delete, select
from sqlalchemy.orm import DeclarativeBase, Session

EMAIL = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")
MIN_PASSWORD = 8
# scrypt cost: about 50 ms and 16 MB per hash on a small server.
_N, _R, _P = 2**14, 8, 1


class Base(DeclarativeBase):
    pass


class User(Base):
    __tablename__ = "users"
    id = Column(Integer, primary_key=True, autoincrement=True)
    email = Column(String(254), nullable=False, unique=True)
    salt = Column(String(32), nullable=False)
    password_hash = Column(String(128), nullable=False)
    created = Column(Float, nullable=False)


class SessionToken(Base):
    __tablename__ = "sessions"
    token_hash = Column(String(64), primary_key=True)
    user_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    created = Column(Float, nullable=False)


class Mailbox(Base):
    """An owner token (from the devices' pairing key) claimed by one account."""

    __tablename__ = "mailboxes"
    owner = Column(String(128), primary_key=True)
    user_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)


class AccountError(Exception):
    def __init__(self, status: int, message: str) -> None:
        super().__init__(message)
        self.status = status
        self.message = message


def _hash_password(password: str, salt: str) -> str:
    return hashlib.scrypt(password.encode(), salt=bytes.fromhex(salt), n=_N, r=_R, p=_P, dklen=32).hex()


def _token_hash(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


class Accounts:
    """`url` is any SQLAlchemy URL; `sqlite://` keeps everything in memory."""

    def __init__(self, url: str = "sqlite://") -> None:
        kwargs = {}
        if url == "sqlite://" or ":memory:" in url:
            from sqlalchemy.pool import StaticPool

            kwargs = {"connect_args": {"check_same_thread": False}, "poolclass": StaticPool}
        self.engine = create_engine(url, **kwargs)
        Base.metadata.create_all(self.engine)
        # Failed logins per email: (count, first failure time). In memory: a
        # restart clears it, which is acceptable for slowing guessing.
        self._failures: dict[str, tuple[int, float]] = {}

    # --- sign-up and login --------------------------------------------------

    def register(self, email: str, password: str) -> str:
        email = email.strip().lower()
        if not EMAIL.match(email) or len(email) > 254:
            raise AccountError(422, "Enter a valid email address.")
        if len(password) < MIN_PASSWORD:
            raise AccountError(422, f"Use a password of at least {MIN_PASSWORD} characters.")
        salt = secrets.token_hex(16)
        with Session(self.engine) as s:
            if s.scalar(select(User).where(User.email == email)) is not None:
                raise AccountError(409, "An account with this email already exists. Sign in instead.")
            user = User(email=email, salt=salt, password_hash=_hash_password(password, salt), created=time.time())
            s.add(user)
            s.commit()
            return self._new_session(s, user.id)

    def login(self, email: str, password: str) -> str:
        email = email.strip().lower()
        count, since = self._failures.get(email, (0, time.time()))
        if count >= 5 and time.time() - since < 15 * 60:
            raise AccountError(429, "Too many wrong passwords. Wait 15 minutes and try again.")
        with Session(self.engine) as s:
            user = s.scalar(select(User).where(User.email == email))
            ok = user is not None and hmac.compare_digest(
                user.password_hash, _hash_password(password, user.salt)
            )
            if not ok:
                if time.time() - since >= 15 * 60:
                    count, since = 0, time.time()
                self._failures[email] = (count + 1, since)
                raise AccountError(401, "Wrong email or password.")
            self._failures.pop(email, None)
            return self._new_session(s, user.id)

    def _new_session(self, s: Session, user_id: int) -> str:
        token = secrets.token_urlsafe(32)
        s.add(SessionToken(token_hash=_token_hash(token), user_id=user_id, created=time.time()))
        s.commit()
        return token

    def logout(self, token: str) -> None:
        with Session(self.engine) as s:
            s.execute(delete(SessionToken).where(SessionToken.token_hash == _token_hash(token)))
            s.commit()

    def user_for(self, token: str | None) -> int:
        if not token:
            raise AccountError(401, "Sign in to sync.")
        with Session(self.engine) as s:
            row = s.get(SessionToken, _token_hash(token))
            if row is None:
                raise AccountError(401, "Your sign-in has ended. Sign in again.")
            return row.user_id

    def email_of(self, user_id: int) -> str:
        with Session(self.engine) as s:
            return s.get(User, user_id).email

    # --- mailboxes ----------------------------------------------------------

    def check_mailbox(self, user_id: int, owner: str) -> None:
        """The first account to use a mailbox claims it; others are refused,
        so nobody else can read or write your devices' fingerprints."""
        with Session(self.engine) as s:
            box = s.get(Mailbox, owner)
            if box is None:
                s.add(Mailbox(owner=owner, user_id=user_id))
                s.commit()
            elif box.user_id != user_id:
                raise AccountError(403, "These devices are linked to another account.")

    def mailboxes(self, user_id: int) -> list[str]:
        with Session(self.engine) as s:
            return list(s.scalars(select(Mailbox.owner).where(Mailbox.user_id == user_id)))

    def delete_account(self, user_id: int) -> list[str]:
        """Remove the account, its sessions and mailbox claims. Returns the
        mailboxes, so the caller can delete their fingerprints too."""
        boxes = self.mailboxes(user_id)
        with Session(self.engine) as s:
            s.execute(delete(SessionToken).where(SessionToken.user_id == user_id))
            s.execute(delete(Mailbox).where(Mailbox.user_id == user_id))
            s.execute(delete(User).where(User.id == user_id))
            s.commit()
        return boxes
