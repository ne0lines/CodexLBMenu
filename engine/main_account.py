"""One persistent reserve owner. The routing hot path only reads an immutable policy."""
import hashlib
import os
import sqlite3
import tempfile
from contextlib import closing
from threading import Lock

from fastapi import APIRouter, Depends, HTTPException

from app.core.auth.dependencies import require_dashboard_admin_access
from app.modules import local_reserve as reserve

router = APIRouter(prefix="/api/menu", dependencies=[Depends(require_dashboard_admin_access)])
_lock = Lock()


class Selection(reserve.Limits):
    accountId: str


@router.get("/main-account")
def current():
    return reserve.policy


@router.put("/main-account")
def select(selection: Selection):
    with _lock:
        with closing(sqlite3.connect(reserve.STORE.as_uri() + "?mode=ro", uri=True, timeout=2)) as db:
            row = db.execute("SELECT id FROM accounts WHERE id=? AND delete_requested_at IS NULL",
                             (selection.accountId,)).fetchone()
        if row is None:
            raise HTTPException(404, "Account no longer connected")
        digest = hashlib.sha256(row[0].encode()).hexdigest()
        policy = reserve.Policy(digest=digest, reserve=selection.reserve, buffer=selection.buffer)
        path = reserve.SELECTION
        with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as pending:
            try:
                pending.write(policy.model_dump_json().encode("utf-8"))
                pending.flush()
                os.fsync(pending.fileno())
                os.replace(pending.name, path)
            finally:
                if os.path.exists(pending.name):
                    os.unlink(pending.name)
        reserve.policy = policy
        return current()
