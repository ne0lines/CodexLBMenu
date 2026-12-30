"""Refuse incomplete profiles without replacing credentials or touching the live profile."""
from pathlib import Path
import sys
import tempfile

sys.path.insert(0, sys.prefix)
from menu_engine import configure, prepare_profile

with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    configure(root, 12455)
    prepare_profile(root)
    key = root / "encryption.key"
    db = root / "store.db"
    original = key.read_bytes()

    def rejected():
        before = {p.name: p.read_bytes() for p in root.iterdir()}
        try:
            prepare_profile(root)
        except Exception:
            pass
        else:
            raise AssertionError("Incomplete profile accepted")
        assert {p.name: p.read_bytes() for p in root.iterdir()} == before

    rejected()  # key only
    key.unlink()
    db.write_bytes(b"damaged database")
    rejected()  # database only
    key.write_bytes(original)
    rejected()
    key.write_bytes(b"invalid")
    rejected()
    db.unlink()
    key.unlink()
    (root / "store.db-wal").touch()
    rejected()
    print("PASS empty directory, partial and corrupt profile protection")
