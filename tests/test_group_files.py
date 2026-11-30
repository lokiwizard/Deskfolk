import hashlib
import io
import json
import shutil
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from scripts.sample_record import materialize
from workroom import UPLOAD_LIMIT, Store


class GroupFileTests(unittest.TestCase):
    def setUp(self) -> None:
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.base = Path(temp.name).resolve()
        self.root = self.base / "data"
        discovery = patch("workroom.discover", return_value=[])
        discovery.start()
        self.addCleanup(discovery.stop)
        self.store = Store(self.root)
        self.addCleanup(self.store.close)
        profile = self.store.profile({"provider": "codex", "model": "one"})
        self.actor = {"profile": profile, "name": "Lee", "role_title": "Editor",
                      "role_prompt": "Review notes", "avatar": "anime:05"}

    def room(self, name: str, project: Path | None = None) -> int:
        return self.store.create({"title": name, "members": [self.actor], "cwd": str(project or "")})

    def folder(self, room: int) -> Path:
        return Path(self.store.snapshot(room)["room"]["files_directory"])

    def put(self, room: int, name: str, content: str) -> dict:
        self.store.mutate(room, "files", {"name": name, "content": content})
        return self.store.snapshot(room)["files"][-1]

    def test_upload_preserves_bytes_versions_and_room_context(self) -> None:
        room, peer = self.room("Planning"), self.room("Other")
        self.put(peer, "private.md", "another group's file")
        note = self.put(room, "notes.md", "# Meeting notes\n")
        fixtures = (b"%PDF-1.7\n" + b"ASCII PDF stream" * 18_000, b"%PDF-1.7\n\0\xff")
        name = "提案 + A&B.pdf"
        ids = [self.store.upload_file(room, name, io.BytesIO(data), len(data)) for data in fixtures]
        state = self.store.snapshot(room)
        self.assertFalse(state["jobs"])
        for fid, data in zip(ids, fixtures):
            file = next(f for f in state["files"] if f["id"] == fid)
            self.assertEqual((file["name"], file["size"], file["sha"]),
                             (name, len(data), hashlib.sha256(data).hexdigest()))
            self.assertEqual(Path(file["path"]).read_bytes(), data)
            self.assertTrue(any(m["kind"] == "upload" and m["refs"] == [fid] for m in state["messages"]))
        self.store.mutate(room, "message", {"body": "@Lee 请看附件", "to": ""})
        job = self.store.claim()
        self.assertIsNotNone(job)
        prompt = self.store.context(job)[2]
        catalog = {f["id"]: f for f in json.loads(prompt.split("\n工作上下文\n")[1])["shared_files"]}
        self.assertEqual(set(catalog), {*ids, note["id"]})
        self.assertEqual(catalog[note["id"]]["text"], "# Meeting notes\n")
        for fid in ids:
            self.assertEqual(catalog[fid]["media_type"], "application/pdf")
            self.assertNotIn("text", catalog[fid])
            self.assertNotIn("unavailable", catalog[fid])
        self.assertEqual(self.store.snapshot(room)["jobs"][0]["seen"], [note["id"]])
        self.store.delete_file(room, ids[1])
        reopened = Store(self.root)
        try:
            versions = [f for f in reopened.snapshot(room)["files"] if f["name"] == name]
            self.assertEqual([f["id"] for f in versions], [ids[0]])
            self.assertEqual(Path(versions[0]["path"]).read_bytes(), fixtures[0])
        finally:
            reopened.close()

    def test_upload_boundaries_and_interrupted_transactions(self) -> None:
        room = self.room("Intake")
        for bad_name, source, count in (("x", b"", UPLOAD_LIMIT+1), ("x", b"a", 2), ("../a", b"", 0)):
            with self.subTest(name=bad_name, size=count), self.assertRaises(ValueError):
                self.store.upload_file(room, bad_name, io.BytesIO(source), count)
        with patch.object(self.store, "msg", side_effect=ValueError("rollback")), self.assertRaises(ValueError):
            self.store.upload_file(room, "rollback.bin", io.BytesIO(b"data"), 4)
        self.assertFalse(any(self.folder(room).rglob("rollback.bin")))
        self.assertEqual(self.store.snapshot(room)["files"], [])
        for size in (0, UPLOAD_LIMIT):
            self.store.upload_file(room, "bytes.bin", io.BytesIO(b"\0"*size), size)
        self.assertEqual([f["size"] for f in self.store.snapshot(room)["files"]], [0, UPLOAD_LIMIT])
        store = self.store
        class ClosingSource(io.BytesIO):
            def read(self, size: int = -1) -> bytes:
                store.mutate(room, "disband", {})
                return super().read(size)
        with self.assertRaisesRegex(ValueError, "只读"):
            self.store.upload_file(room, "raced.bin", ClosingSource(b"x"), 1)
        self.assertFalse(any(self.folder(room).rglob("raced.bin")))

    def test_folder_names_collisions_and_external_directories(self) -> None:
        reserved = self.root / "rooms/Shared Files/Calendar"
        reserved.mkdir(parents=True)
        marker = reserved / "keep"
        marker.write_text("external")
        rooms = [self.room(name, self.base) for name in ("Calendar", "周会", "周会", "../A/b:c", ".", "Calendar", "é", "e\u0301")]
        folders = [self.folder(room) for room in rooms]
        self.assertEqual(folders[1].name, "周会")
        self.assertTrue(folders[2].name.startswith("周会 ("))
        self.assertEqual(len(set(folders)), len(folders))
        self.assertTrue(all(f.parent == reserved.parent and f.is_dir() for f in folders))
        for room, folder in zip(rooms, folders):
            artifact = self.put(room, "receipt.md", "room " + str(room))
            self.assertEqual(Path(artifact["path"]).parents[1], folder)
            self.store.mutate(room, "disband", {})
            self.store.delete_room(room)
            self.assertFalse(folder.exists())
        self.assertEqual(marker.read_text(), "external")

    def test_upgrade_moves_existing_versions_and_keeps_projects(self) -> None:
        project = self.base / "project"
        project.mkdir()
        marker = project / "keep.md"
        marker.write_text("user project")
        room = self.room("工单汇总", project)
        peer = self.room("工单汇总")
        versions = [self.put(room, "report.txt", content) for content in ("v1", "v2")]
        original = self.folder(room)
        legacy = self.root / "rooms" / str(room) / "files"
        legacy.parent.mkdir(parents=True, exist_ok=True)
        original.rename(legacy)
        self.folder(peer).rmdir()
        with self.store.connect(True) as db:
            db.execute("UPDATE rooms SET cwd=? WHERE id=?", (str(legacy), peer))
            db.execute("ALTER TABLE rooms DROP COLUMN files_folder")
            db.execute("ALTER TABLE files DROP COLUMN deleted")
        for _ in range(2):
            reopened = Store(self.root)
            try:
                state = reopened.snapshot(room)
                self.assertEqual(state["room"]["cwd"], str(project))
                self.assertEqual(reopened.snapshot(peer)["room"]["cwd"], str(original))
                self.assertEqual([v["id"] for v in state["files"]], [v["id"] for v in versions])
                self.assertEqual([Path(v["path"]).read_text() for v in state["files"]], ["v1", "v2"])
                self.assertEqual(Path(state["room"]["files_directory"]), original)
            finally:
                reopened.close()
        self.assertFalse(legacy.exists())
        self.assertEqual(marker.read_text(), "user project")

    def test_delete_only_requested_version_and_never_reuse_its_id(self) -> None:
        room, peer = self.room("Notes"), self.room("Other")
        first, second, older = [self.put(room, "notes.txt", content) for content in ("same", "same", "other")]
        foreign = self.put(peer, "notes.txt", "same")
        with self.store.connect(True) as db:
            message = self.store.msg(db, room, None, "user", "", "message", "See both versions", [first["id"],second["id"]], wake=False)
        with self.assertRaises(ValueError):
            self.store.mutate(room, "delete_file", {"file": foreign["id"]})
        for _ in range(2):
            self.store.mutate(room, "delete_file", {"file": first["id"]})
        state = self.store.snapshot(room)
        self.assertEqual(next(m for m in state["messages"] if m["id"] == message)["refs"], [second["id"]])
        self.assertEqual(Path(second["path"]).read_text(), "same")
        self.store.mutate(room, "delete_file", {"file": second["id"]})
        self.assertFalse(Path(second["path"]).exists())
        self.assertTrue(Path(older["path"]).is_file())
        self.assertEqual(Path(foreign["path"]).read_text(), "same")
        self.assertGreater(self.put(room, "notes.txt", "new")["id"], second["id"])
        with self.store.connect() as db:
            with self.assertRaises(ValueError):
                self.store.resolve_files(db, room, [second["id"]])

    def test_retry_after_disk_failure_and_case_equivalent_blobs(self) -> None:
        room = self.room("Reports")
        first = self.put(room, "Notes.txt", "result")
        second = self.put(room, "notes.txt", "result")
        self.store.mutate(room, "delete_file", {"file": first["id"]})
        self.assertEqual(Path(second["path"]).read_text(), "result")
        with patch.object(Path, "unlink", side_effect=OSError("busy")), self.assertRaises(OSError):
            self.store.mutate(room, "delete_file", {"file": second["id"]})
        self.assertEqual(self.store.snapshot(room)["files"], [])
        reopened = Store(self.root)
        reopened.close()
        self.assertFalse(Path(second["path"]).exists())

    def test_packaged_example_after_installation(self) -> None:
        for language, title in (("en","Weekly ticket review"),("zh-Hans","本周工单复盘")):
            seed = self.base / ("seed-" + language)
            materialize(seed, language)
            target = self.base / language
            shutil.copytree(seed, target)
            installed = Store(target)
            try:
                state = installed.snapshot()
                folder = Path(state["room"]["files_directory"])
                self.assertEqual(folder, target / "rooms/Shared Files" / title)
                self.assertEqual(len(state["files"]), 6)
                self.assertTrue(all(Path(f["path"]).is_relative_to(folder) and Path(f["path"]).is_file() for f in state["files"]))
                self.assertTrue(Path(state["room"]["cwd"]).is_relative_to(target))
            finally:
                installed.close()

    def test_missing_file_and_symlink_cannot_remove_an_external_file(self) -> None:
        room = self.room("Memos")
        doc = self.put(room, "memo.md", "private")
        path = Path(doc["path"])
        path.unlink()
        self.store.mutate(room, "delete_file", {"file": doc["id"]})
        other = self.put(room, "memo.md", "other")
        path = Path(other["path"])
        target = self.base / "external.txt"
        target.write_text("external")
        path.unlink()
        path.symlink_to(target)
        with self.assertRaisesRegex(ValueError, "符号链接"):
            self.store.mutate(room, "delete_file", {"file": other["id"]})
        self.assertEqual(target.read_text(), "external")
        path.unlink()
        self.store.mutate(room, "delete_file", {"file": other["id"]})

    def test_room_creation_cannot_follow_a_managed_directory_symlink(self) -> None:
        project = self.base / "external"
        project.mkdir()
        alias = self.root / "rooms" / "1"
        alias.parent.mkdir(exist_ok=True)
        alias.symlink_to(project, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, "符号链接"):
            self.room("Protected")
        self.assertEqual(list(project.iterdir()), [])
