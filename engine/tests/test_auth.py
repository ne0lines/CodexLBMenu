"""Exercise the actual OAuth API and encrypted repository with a fake provider."""
import base64
import hashlib
import asyncio
import json
import os
from pathlib import Path
import sys
import tempfile
import time
from urllib.request import urlopen
from urllib.parse import urlparse, parse_qs
from unittest.mock import patch

sys.path.insert(0, sys.prefix)
from menu_engine import MenuAPI, check_profile, configure, prepare_profile


def exercise(directory):
    configure(directory, 12455)
    prepare_profile(directory)
    key = directory / "encryption.key"
    original_key = key.read_bytes()
    assert key.stat().st_mode & 0o777 == 0o600
    os.environ.update(CODEX_LB_MODEL_REGISTRY_ENABLED="false", CODEX_LB_USAGE_REFRESH_ENABLED="false")
    from fastapi.testclient import TestClient
    from app.main import app
    from app.modules.oauth import service
    from app.core.clients.oauth import OAuthTokens, DeviceCode

    def fake_tokens(user):
        claims = {"email": f"{user}@example.org", "chatgpt_account_id": "workspace",
                  "chatgpt_user_id": user, "chatgpt_plan_type": "plus"}
        payload = base64.urlsafe_b64encode(json.dumps(claims).encode()).decode()
        return OAuthTokens("access", "refresh", f"test.{payload}.test")

    def sign_in(account=None, *, loopback=False):
        data = {"forceMethod": "browser"}
        if account:
            data["accountId"] = account
        response = client.post("/api/oauth/start", json=data).raise_for_status().json()
        assert response["method"] == "browser"
        state = parse_qs(urlparse(response["authorizationUrl"]).query)["state"][0]
        callback = f"http://localhost:1455/auth/callback?state={state}&code=test"
        if loopback:
            server = service._OAUTH_STORE._callback_server
            port = server._runner.addresses[0][1]
            with urlopen(callback.replace("localhost:1455", f"127.0.0.1:{port}"), timeout=10) as page:
                assert page.status == 200
            return client.get("/api/oauth/status", params={"flowId": response["flowId"]}).raise_for_status().json()["status"]
        reply = client.post("/api/oauth/manual-callback", json={"callbackUrl": callback, "flowId": response["flowId"]})
        return reply.raise_for_status().json()["status"]

    def accounts():
        return client.get("/api/dashboard/overview?timeframe=7d").raise_for_status().json()["accounts"]

    device = DeviceCode("https://example.org", "example", "device-test", 1, 120)
    with (patch.object(service, "OAUTH_CALLBACK_PORT", 0),
          patch.object(service, "exchange_authorization_code", return_value=fake_tokens("first")) as exchange,
          patch.object(service, "request_device_code", return_value=device),
          patch.object(service, "exchange_device_token", return_value=fake_tokens("second")),
          TestClient(MenuAPI(app, b"instance", b"private"), base_url="http://127.0.0.1:12455", client=("127.0.0.1", 5001)) as client):
        for path in ("/api/menu/main-account", "/", "/docs", "/api/dashboard/overview", "/api/oauth/status"):
            assert client.get(path).status_code == 404
        assert client.get("/health").status_code == 200
        client.get("/v1/models").raise_for_status()
        # Missing provider credentials must reach the original auth dependency.
        assert client.get("/api/codex/usage").status_code == 401
        assert client.post("/api/codex/rate-limit-reset-credits/consume/", json={}).status_code == 401
        client.headers.update({"x-menu-session": "private"})
        assert client.get("/api/dashboard-auth/session").json()["authenticated"]
        assert accounts() == []
        assert client.get("/api/dashboard-auth/session").json()["role"] == "admin"
        prepare_profile(directory)
        assert check_profile(directory) == (0, 0)
        assert key.read_bytes() == original_key
        assert sign_in(loopback=True) == "success"
        account, = accounts()
        assert sign_in(account["accountId"]) == "success"
        exchange.return_value = fake_tokens("wrong")
        assert sign_in(account["accountId"], loopback=True) == "error"
        assert [a["email"] for a in accounts()] == ["first@example.org"]
        flow = client.post("/api/oauth/start", json={"forceMethod": "device"}).raise_for_status().json()
        assert flow["method"] == "device"
        for _ in range(60):
            status = client.get("/api/oauth/status", params={"flowId": flow["flowId"]}).json()["status"]
            if status != "pending":
                break
            time.sleep(.1)
        assert status == "success"
        assert {a["email"] for a in accounts()} == {"first@example.org", "second@example.org"}
        assert check_profile(directory) == (2, 0)
        from app.modules import local_reserve as guard
        endpoint = "/api/menu/main-account"
        first, second = [a["accountId"] for a in accounts()]
        assert client.get(endpoint).raise_for_status().json()["buffer"] == 6
        for selected, other in [(first, second), (second, first)]:
            data = client.put(endpoint, json={"accountId": selected, "reserve": 15, "buffer": 8}).raise_for_status().json()
            assert data == client.get(endpoint).json()
            assert data["digest"] == hashlib.sha256(selected.encode()).hexdigest()
            assert guard.load_selection().model_dump() == data
            assert data["reserve"] == 15 and data["buffer"] == 8
            for floor, margin in [(99, 1), (-1, 0), (0, -1), (12.5, 6), (0, 100)]:
                assert client.put(endpoint, json={"accountId": other, "reserve": floor, "buffer": margin}).status_code == 422
            assert guard.protected(selected) and not guard.protected(other)
            assert asyncio.run(guard.blocked_until(selected)) is not None
            assert asyncio.run(guard.blocked_until(other)) is None
            assert client.put(endpoint, json={"accountId": "missing"}).status_code == 404
            assert guard.load_selection().model_dump() == data
            assert check_profile(directory) == (2, 1)
        print("PASS main account switch, persistence, invalid account rejection and reserve transfer")
    prepare_profile(directory)
    assert check_profile(directory) == (2, 1)
    assert key.read_bytes() == original_key
    print("PASS first launch, empty restart and existing encrypted accounts")
    print("PASS private management, browser, targeted reauth, wrong identity, device, encrypted profile")


with tempfile.TemporaryDirectory() as temp:
    exercise(Path(temp) / "new-profile")
