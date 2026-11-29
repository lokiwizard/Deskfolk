import fcntl
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from data_directory import MIGRATION_MARKER, migrate_default_directory
from workroom import Store


class DataDirectoryTests(unittest.TestCase):
    def setUp(self) -> None:
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name).resolve()
        self.target = self.base / "Deskfolk"

    def seed(self, old: Path) -> tuple[int, int, Path]:
        store = Store(old)
        try:
            profile = store.profile({"provider": "codex", "model": "test"})
            member = {"profile": profile, "name": "June", "avatar": "ghibli:27",
                      "role_title": "Editor", "role_prompt": "Review files"}
            local = store.create({"title": "Local", "members": [member]})
            external = self.base / (old.name + "-external")
            external.mkdir()
            peer = store.create({"title": "Peer", "cwd": str(external), "members": [member]})
            store.mutate(local, "files", {"name": "keep.txt", "content": "local file"})
            store.mutate(peer, "message", {"body": "peer history", "post_only": True})
            with store.connect(True) as db:
                db.execute("UPDATE members SET session='previous',actual='test'")
            return local, peer, external
        finally:
            store.close()

    def test_atomic_move_and_rebase_for_both_previous_names(self) -> None:
        for name in ("同事间", "Wrenhall"):
            with self.subTest(name=name):
                support = self.base / ("upgrade-" + name)
                old = support / name
                target = support / "Deskfolk"
                local, peer, external = self.seed(old)
                before = (old / "workroom.sqlite3").stat().st_ino
                migrate_default_directory(target)
                migrate_default_directory(target)
                self.assertFalse(old.exists())
                self.assertEqual((target / "workroom.sqlite3").stat().st_ino, before)
                store = Store(target)
                try:
                    local_state, peer_state = store.snapshot(local), store.snapshot(peer)
                    self.assertTrue(Path(local_state["room"]["cwd"]).is_relative_to(target))
                    self.assertEqual(Path(local_state["files"][0]["path"]).read_text(), "local file")
                    self.assertEqual(local_state["members"][0]["session"], "")
                    self.assertEqual(peer_state["room"]["cwd"], str(external))
                    self.assertEqual(peer_state["members"][0]["session"], "previous")
                    self.assertEqual(peer_state["messages"][-1]["body"], "peer history")
                    self.assertFalse(peer_state["files"])
                finally:
                    store.close()

    def test_uncheckpointed_history_survives_directory_rename(self) -> None:
        old = self.base / "同事间"
        _, peer, _ = self.seed(old)
        # Force a committed WAL frame with no clean writer shutdown.
        writer = """
import os, sqlite3, sys
db = sqlite3.connect(sys.argv[1])
db.execute('PRAGMA journal_mode=WAL')
db.execute('PRAGMA wal_autocheckpoint=0')
db.execute("UPDATE messages SET body='wal-only' WHERE room=?", (int(sys.argv[2]),))
db.commit()
os._exit(0)
"""
        subprocess.run([sys.executable, "-c", writer, str(old / "workroom.sqlite3"), str(peer)], check=True)
        self.assertGreater((old / "workroom.sqlite3-wal").stat().st_size, 32)
        migrate_default_directory(self.target)
        with sqlite3.connect(self.target / "workroom.sqlite3") as db:
            self.assertEqual(db.execute("SELECT body FROM messages WHERE room=?", (peer,)).fetchone()[0], "wal-only")

    def test_busy_source_and_unrelated_destination_stay_intact(self) -> None:
        old = self.base / "同事间"
        self.seed(old)
        with (old / "server.lock").open("a+") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            with self.assertRaises(BlockingIOError):
                migrate_default_directory(self.target)
        self.assertFalse(self.target.exists())
        self.target.mkdir()
        (self.target / "keep").write_text("user file")
        with self.assertRaises(FileExistsError):
            migrate_default_directory(self.target)
        self.assertEqual((self.target / "keep").read_text(), "user file")
        self.assertTrue((old / "workroom.sqlite3").is_file())

    def test_interrupted_rebase_retries_after_rename(self) -> None:
        old = self.base / "Wrenhall"
        local, _, _ = self.seed(old)
        with patch("data_directory.sqlite3.connect", side_effect=sqlite3.OperationalError("interrupted")):
            with self.assertRaises(sqlite3.OperationalError):
                migrate_default_directory(self.target)
        self.assertTrue((self.target / MIGRATION_MARKER).is_file())
        migrate_default_directory(self.target)
        with sqlite3.connect(self.target / "workroom.sqlite3") as db:
            path = db.execute("SELECT cwd FROM rooms WHERE id=?", (local,)).fetchone()[0]
        self.assertTrue(Path(path).is_relative_to(self.target))
        self.assertFalse((self.target / MIGRATION_MARKER).exists())

    def test_independent_databases_are_not_overwritten(self) -> None:
        old = self.base / "同事间"
        self.seed(old)
        self.seed(self.target)
        for folder in (old, self.target):
            (folder / "owner").write_text(folder.name)
        migrate_default_directory(self.target)
        for folder in (old, self.target):
            self.assertEqual((folder / "owner").read_text(), folder.name)
