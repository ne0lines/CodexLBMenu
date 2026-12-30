"""Private management API and loopback proxy owned by the macOS app."""
import argparse
from contextlib import closing
import errno
import os
from pathlib import Path
import secrets
import signal
import socket
import sqlite3
import sys
import threading

HOST = "127.0.0.1"
LIMIT = 256 * 1024 * 1024
PROFILE = Path.home() / ".codex-lb"


def configure(directory, port):
    # The bundle must not pick up a remote database or key from the launching shell.
    for name in list(os.environ):
        if name.startswith("CODEX_LB_"):
            del os.environ[name]
    os.environ.update(
        CODEX_LB_TELEMETRY_ENABLED="false",
        CODEX_LB_DATA_DIR=str(directory), CODEX_LB_OAUTH_CALLBACK_HOST=HOST,
        CODEX_LB_MAX_DECOMPRESSED_BODY_BYTES=str(LIMIT),
        CODEX_LB_MAX_DECOMPRESSED_RESPONSES_BODY_BYTES=str(LIMIT),
        PORT=str(port),
    )
    import certifi
    os.environ["SSL_CERT_FILE"] = certifi.where()


def check_profile(directory):
    """Prove compatibility without refreshing, exporting or printing credentials."""
    from app.core.config.settings import get_settings
    from app.core.crypto import TokenEncryptor
    from app.modules import local_reserve
    from app.modules.limit_warmup import local_spacing

    db, key = directory / "store.db", directory / "encryption.key"
    settings = get_settings()
    if (settings.database_url != f"sqlite+aiosqlite:///{db}" or
            settings.encryption_key_file != key or local_reserve.STORE != db or
            local_spacing.ROOT != directory):
        raise RuntimeError("Unexpected profile paths")
    if not db.is_file() or not key.is_file():
        raise FileNotFoundError("Incomplete codex-lb profile")
    cipher = TokenEncryptor(key=key.read_bytes()) if key.stat().st_size else None
    if cipher is None:
        raise ValueError("Empty profile key")
    with closing(sqlite3.connect(db.as_uri() + "?mode=ro", uri=True)) as conn:
        conn.execute("PRAGMA query_only=ON")
        rows = conn.execute("""SELECT id, access_token_encrypted, refresh_token_encrypted,
                               id_token_encrypted FROM accounts""")
        accounts = protected = 0
        for account, *tokens in rows:
            if not all(token and cipher.decrypt(token) for token in tokens):
                raise ValueError("Incomplete credentials")
            accounts += 1
            protected += int(local_reserve.protected(account))
    return accounts, protected


def prepare_profile(directory):
    """Called only after binding the proxy. Never recreate part of an existing profile."""
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    if any(directory.iterdir()):
        check_profile(directory)
        return

    # Create the key before migrations, even if the user quits before adding an account.
    # Exclusive creation also guards against a concurrent initializer.
    from cryptography.fernet import Fernet
    key = directory / "encryption.key"
    with key.open("xb") as output:
        os.fchmod(output.fileno(), 0o600)
        output.write(Fernet.generate_key())
        output.flush()
        os.fsync(output.fileno())
    # Normal engine startup runs the schema migrations and creates store.db.


class MenuAPI:
    """Keep codex-lb's own login checks behind a per-launch management boundary."""

    def __init__(self, app, instance, secret):
        self.app, self.instance, self.secret = app, instance, secret

    async def __call__(self, scope, receive, send):
        if scope["type"] in ("http", "websocket"):
            from starlette.responses import Response
            path = scope["path"]
            if path == "/health/menu" and scope["type"] == "http":
                return await Response(self.instance, headers={"Cache-Control": "no-store"})(scope, receive, send)
            # Codex Desktop uses these two authenticated proxy routes outside /backend-api.
            if path.rstrip("/") in {"/api/codex/usage", "/api/codex/rate-limit-reset-credits/consume"}:
                allowed = True
            elif path.startswith("/api/"):
                token = dict(scope["headers"]).get(b"x-menu-session", b"")
                allowed = secrets.compare_digest(token, self.secret)
            else:
                allowed = path == "/health" or path.startswith(("/backend-api/", "/v1/", "/internal/bridge/"))
            if not allowed:
                if scope["type"] == "websocket":
                    return await send({"type": "websocket.close", "code": 1008})
                return await Response(status_code=404)(scope, receive, send)
        return await self.app(scope, receive, send)


def watch_parent():
    # EOF also closes an orphaned engine after a forced quit.
    sys.stdin.buffer.read()
    os.kill(os.getpid(), signal.SIGTERM)


def serve(listener, instance, secret):
    import uvicorn
    from app.cli import _build_log_config, _load_http_protocol_class, _load_shutdown_drain_timeout_seconds
    from app.core.server import GracefulDrainServer
    from app.main import app

    drain = _load_shutdown_drain_timeout_seconds()
    config = uvicorn.Config(
        MenuAPI(app, instance, secret), host=HOST, port=listener.getsockname()[1],
        workers=1, http=_load_http_protocol_class(), proxy_headers=False,
        timeout_keep_alive=7200, timeout_graceful_shutdown=drain,
        ws_max_size=LIMIT, log_config=_build_log_config(), access_log=False,
    )
    server = GracefulDrainServer(config, drain_timeout_seconds=drain)
    threading.Thread(target=watch_parent, daemon=True).start()
    server.run(sockets=[listener])
    if not server.started:
        raise SystemExit(3)


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser()
    parser.add_argument("--check-profile", action="store_true")
    parser.add_argument("--preview", type=Path)
    parser.add_argument("--port", type=int, default=2455)
    args = parser.parse_args()
    directory = args.preview.resolve() if args.preview else PROFILE
    if args.preview and (directory == PROFILE.resolve() or not directory.is_dir() or any(directory.iterdir())):
        parser.error("Preview requires a separate empty directory")
    if not args.preview and args.port != 2455:
        parser.error("The shared profile is bound to port 2455")
    configure(directory, args.port)
    if args.check_profile:
        count, protected = check_profile(directory)
        print(f"Verified {count} encrypted account sets, {protected} reserve match(es)")
        return
    with socket.socket() as listener:
        listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            # Take the port before FastAPI startup can migrate or refresh anything.
            listener.bind((HOST, args.port))
            listener.listen()
        except OSError as exc:
            if exc.errno == errno.EADDRINUSE:
                raise SystemExit(48)
            raise
        instance, secret = sys.stdin.buffer.readline(256).strip().split()
        if len(instance) < 32 or len(secret) < 32:
            raise SystemExit(64)
        if not args.preview:
            try:
                prepare_profile(directory)
            except Exception:
                raise SystemExit(65) from None
        serve(listener, instance, secret)


if __name__ == "__main__":
    main()
