"""Move the original macOS application data as a unit, including SQLite's WAL."""
from __future__ import annotations

import fcntl
import os
import sqlite3
from contextlib import closing
from pathlib import Path


MIGRATION_MARKER = ".deskfolk-relocating"
LEGACY_NAMES = ("Wrenhall", "同事间")


def migrate_default_directory(target: Path) -> None:
    target = target.parent.resolve() / target.name
    if target.name != "Deskfolk":
        raise ValueError("Expected the Deskfolk application data directory")
    database = "workroom.sqlite3"
    marker = target / MIGRATION_MARKER
    if target.is_symlink() or marker.is_symlink():
        raise ValueError("The application data directory is a symbolic link")
    if marker.is_file():
        name = marker.read_text(encoding="utf-8")
        if name not in LEGACY_NAMES:
            raise ValueError("Unknown source directory in migration marker")
        old = target.with_name(name)
        source = target
    else:
        if (target / database).is_file():
            return
        old = next((target.with_name(name) for name in LEGACY_NAMES
                    if (target.with_name(name) / database).is_file()), None)
        if old is None:
            return
        if old.is_symlink():
            raise ValueError("The original data directory is a symbolic link")
        source = old

    lock_fd = os.open(source / "server.lock", os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
    with os.fdopen(lock_fd, "r+") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if source == old and (target / database).is_file():
            return
        if (source / MIGRATION_MARKER).is_symlink() or any(
            (source / (database + suffix)).is_symlink() for suffix in ("", "-wal", "-shm", "-journal")
        ):
            raise ValueError("A migration file is a symbolic link")
        if source == old:
            if target.exists() and (not target.is_dir() or any(target.iterdir())):
                raise FileExistsError(target)
            # The marker follows the atomic rename. A crash before the SQL commit can be retried.
            (old / MIGRATION_MARKER).write_text(old.name, encoding="utf-8")
            old.rename(target)

        uri = (target / database).as_uri() + "?mode=rw"
        with closing(sqlite3.connect(uri, uri=True)) as db, db:
            db.execute("BEGIN IMMEDIATE")
            has_task_sessions = db.execute(
                "SELECT 1 FROM sqlite_master WHERE type='table' AND name='task_sessions'"
            ).fetchone()
            for room, cwd in db.execute("SELECT id,cwd FROM rooms").fetchall():
                path = Path(cwd)
                if not path.is_relative_to(old):
                    continue
                db.execute("UPDATE rooms SET cwd=? WHERE id=?", (str(target / path.relative_to(old)), room))
                # Native CLI sessions can be bound to their original working directory.
                db.execute("UPDATE members SET session='',actual='' WHERE room=?", (room,))
                if has_task_sessions:
                    db.execute("UPDATE task_sessions SET session='' WHERE room=?", (room,))
        (target / MIGRATION_MARKER).unlink()
