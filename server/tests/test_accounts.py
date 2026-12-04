import pytest
from fastapi.testclient import TestClient

from app.accounts import Accounts
from app.main import MemoryStore, create_app, sqlalchemy_url

OWNER = "owner-token-0123456789"
TAG = "a" * 64


def fp(device, value):
    return {"device_id": device, "doc": TAG, "fields": {"b" * 64: value * 64}}


@pytest.fixture
def client():
    return TestClient(create_app(MemoryStore(), Accounts("sqlite://")))


def signup(client, email="asha@example.com", password="correct horse"):
    r = client.post("/v1/account/register", json={"email": email, "password": password})
    assert r.status_code == 200, r.text
    return {"Authorization": f"Bearer {r.json()['token']}"}


def test_relay_calls_need_a_signed_in_account(client):
    assert client.post(f"/v1/{OWNER}/fingerprints", json=fp("pc", "c")).status_code == 401
    assert client.get(f"/v1/{OWNER}/changes", params={"device_id": "x"}).status_code == 401
    bad = {"Authorization": "Bearer not-a-token"}
    assert client.post(f"/v1/{OWNER}/fingerprints", json=fp("pc", "c"), headers=bad).status_code == 401


def test_two_devices_of_one_account_sync(client):
    pc = signup(client)
    phone = {"Authorization": "Bearer " + client.post(
        "/v1/account/login", json={"email": "ASHA@example.com ", "password": "correct horse"}
    ).json()["token"]}
    assert client.post(f"/v1/{OWNER}/fingerprints", json=fp("pc", "c"), headers=pc).status_code == 200
    got = client.get(f"/v1/{OWNER}/changes", params={"device_id": "phone"}, headers=phone).json()["changes"]
    assert len(got) == 1


def test_another_account_cannot_use_your_mailbox(client):
    mine = signup(client)
    client.post(f"/v1/{OWNER}/fingerprints", json=fp("pc", "c"), headers=mine)
    theirs = signup(client, email="other@example.com")
    assert client.get(f"/v1/{OWNER}/changes", params={"device_id": "x"}, headers=theirs).status_code == 403
    assert client.post(f"/v1/{OWNER}/fingerprints", json=fp("x", "d"), headers=theirs).status_code == 403


def test_sign_up_rules_and_wrong_password(client):
    assert client.post("/v1/account/register", json={"email": "nope", "password": "longenough"}).status_code == 422
    assert client.post("/v1/account/register", json={"email": "a@b.co", "password": "short"}).status_code == 422
    signup(client, email="a@b.co")
    assert client.post("/v1/account/register", json={"email": "a@b.co", "password": "longenough"}).status_code == 409
    assert client.post("/v1/account/login", json={"email": "a@b.co", "password": "wrong-one"}).status_code == 401
    assert client.post("/v1/account/login", json={"email": "who@b.co", "password": "wrong-one"}).status_code == 401


def test_repeated_wrong_passwords_are_slowed_down(client):
    signup(client, email="a@b.co")
    for _ in range(5):
        client.post("/v1/account/login", json={"email": "a@b.co", "password": "wrong-one"})
    r = client.post("/v1/account/login", json={"email": "a@b.co", "password": "correct horse"})
    assert r.status_code == 429


def test_logout_ends_the_session(client):
    h = signup(client)
    assert client.get("/v1/account", headers=h).json() == {"email": "asha@example.com"}
    client.post("/v1/account/logout", headers=h)
    assert client.get("/v1/account", headers=h).status_code == 401


def test_deleting_the_account_deletes_its_fingerprints(client):
    store = MemoryStore()
    c = TestClient(create_app(store, Accounts("sqlite://")))
    h = signup(c)
    c.post(f"/v1/{OWNER}/fingerprints", json=fp("pc", "c"), headers=h)
    assert store.log[OWNER]
    assert c.delete("/v1/account", headers=h).status_code == 200
    assert OWNER not in store.log
    assert c.get("/v1/account", headers=h).status_code == 401


def test_passwords_and_tokens_are_not_stored_in_plain_text():
    acc = Accounts("sqlite://")
    token = acc.register("a@b.co", "correct horse")
    with acc.engine.connect() as conn:
        dump = " ".join(str(r) for t in ("users", "sessions") for r in conn.exec_driver_sql(f"SELECT * FROM {t}"))
    assert "correct horse" not in dump and token not in dump


def test_hosted_database_urls_name_the_driver():
    assert sqlalchemy_url("postgresql://u:p@h/db?sslmode=require") == "postgresql+psycopg://u:p@h/db?sslmode=require"
    assert sqlalchemy_url("postgres://u:p@h/db") == "postgresql+psycopg://u:p@h/db"
    assert sqlalchemy_url("sqlite://") == "sqlite://"


def test_health_says_whether_login_is_needed(client):
    assert client.get("/health").json() == {"ok": True, "login": True}
    assert TestClient(create_app(MemoryStore())).get("/health").json() == {"ok": True, "login": False}
