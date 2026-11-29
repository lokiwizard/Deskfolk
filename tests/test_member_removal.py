import json
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from agents import Result
from workroom import Store


class MemberRemovalTests(unittest.TestCase):
    def setUp(self) -> None:
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.store = Store(Path(folder.name))
        self.addCleanup(self.store.close)
        self.lead, self.peer = [self.store.profile({"provider": "codex", "model": m}) for m in ("A", "B")]

    @staticmethod
    def identity(profile: str, name: str) -> dict:
        return {"profile": profile, "name": name, "role_title": "Editor", "role_prompt": "Review files.", "avatar": "anime:01"}

    def room(self, single: bool = False) -> int:
        members = [self.identity(self.lead, "June")]
        if not single:
            members.append(self.identity(self.peer, "Rowan"))
        return self.store.create({"title": "Test", "members": members, "language": "en"})

    def assign(self, room: int, to: str) -> None:
        self.store.mutate(room, "tasks", {"to": to, "title": "Review", "body": "Review the test file."})

    def remove(self, room: int, agent: str) -> None:
        self.store.mutate(room, "remove-member", {"agent": agent})

    def deliver(self, job: dict, session: str, actions: list | None = None) -> None:
        self.store.apply(job, Result(json.dumps({"message": "Test reply", "actions": actions or []}), session, "A"))

    def test_speaker_colors_are_stable_for_history_and_scoped_by_room(self) -> None:
        first, second = self.room(), self.room()
        with self.store.connect(True) as db:
            for room, speakers in ((first,[self.peer,self.lead]),(second,[self.lead,self.peer])):
                for speaker in speakers:
                    self.store.msg(db,room,None,speaker,"","talk","Recorded",wake=False)
        self.store.mutate(first,"members",{"agent":self.peer,"name":"Renamed"})
        self.remove(first,self.peer)
        self.store.mutate(first,"invite",self.identity(self.peer,"Rejoined"))
        newcomer=self.store.snapshot(first)["members"][-1]["agent"]
        with self.store.connect(True) as db:
            self.store.msg(db,first,None,newcomer,"","talk","New identity",wake=False)
        reopened=Store(self.store.root)
        self.addCleanup(reopened.close)
        self.assertEqual(reopened.snapshot(first,recent=1)["speakerOrder"],[self.peer,self.lead,newcomer])
        self.assertEqual(reopened.snapshot(second,recent=1)["speakerOrder"],[self.lead,self.peer])

    def test_removal_stops_running_job_reassigns_work_and_rejects_stale_receipts(self) -> None:
        self.store.set_provider_limits({"codex":3})
        room, other = self.room(), self.room()
        self.assign(room, self.lead)
        self.assign(other, self.lead)
        self.assign(room, self.lead)
        running, untouched = self.store.claim(), self.store.claim()
        self.remove(room, self.lead)
        self.assertTrue(self.store.aborts[running["id"]].is_set())
        self.assertFalse(self.store.aborts[untouched["id"]].is_set())
        self.deliver(running, "late", [{"type": "file", "name": "wrong.txt", "content": "stale"}])
        data = self.store.snapshot(room)
        self.assertEqual(data["files"], [])
        self.assertEqual(data["room"]["lead"], self.peer)
        self.assertEqual([m["agent"] for m in data["members"]], [self.peer])
        self.assertEqual([(t["owner"], t["status"]) for t in data["tasks"]], [(self.peer, "todo")] * 2)
        self.assertEqual([j["status"] for j in data["jobs"] if j["agent"] == self.lead], ["stopping", "cancelled"])
        takeover = self.store.claim()
        self.assertEqual((takeover["room"], takeover["agent"]), (room, self.peer))
        self.assertNotEqual(takeover["task"], running["task"])
        with self.assertRaises(ValueError):
            self.store.mutate(room, "message", {"to": self.lead, "body": "Old target"})
        self.assertEqual(self.store.snapshot(other)["room"]["lead"], self.lead)

    def test_last_member_history_and_fresh_membership_after_reinvite(self) -> None:
        room = self.room(single=True)
        self.assign(room, self.lead)
        done = self.store.claim()
        self.deliver(done, "old-native", [{"type": "file", "name": "receipt.txt", "content": "keep"},
            {"type": "finish", "body": "Submitted", "files": ["receipt.txt"]}])
        self.assign(room, self.lead)
        with ThreadPoolExecutor(2) as pool:
            list(pool.map(lambda _: self.remove(room, self.lead), range(2)))
        empty = self.store.snapshot(room)
        self.assertEqual(empty["room"]["lead"], "")
        self.assertEqual([(t["owner"], t["status"]) for t in empty["tasks"]], [(self.lead, "review"), ("", "todo")])
        self.assertEqual(empty["formerMembers"], [{"agent": self.lead, "name": "June", "provider": "codex", "avatar": "anime:01"}])
        self.assertEqual(Path(empty["files"][0]["path"]).read_text(), "keep")
        self.assertTrue(any(p["author_name"] == "June" and p["sender"] == self.lead for p in empty["messages"]))
        self.store.mutate(room, "message", {"body": "Leave a note in the empty group."})
        self.assertIsNone(self.store.claim())
        self.store.mutate(room, "invite", self.identity(self.lead, "June"))
        active = self.store.snapshot(room)
        fresh = active["members"][0]["agent"]
        self.assertNotEqual(fresh, self.lead)
        self.assertEqual(active["room"]["lead"], fresh)
        self.assertEqual(active["members"][0]["session"], "")
        self.store.mutate(room, "reassign", {"task": empty["tasks"][1]["id"], "to": fresh})
        job = self.store.claim()
        self.assertEqual(self.store.context(job)[0]["session"], "")
        with self.assertRaisesRegex(RuntimeError, "会话"):
            self.store.reserve_session(job, "old-native")
        self.deliver(job, "new-native")

    def test_pending_questions_and_child_barrier_survive_removal(self) -> None:
        room = self.room()
        self.assign(room, self.lead)
        parent = self.store.claim()
        self.deliver(parent, "lead-native", [{"type": "assign", "to": self.peer, "title": "Subtask", "body": "Inspect"},
                                             {"type": "ask", "to": self.peer, "body": "Which policy?"}])
        child = self.store.claim()
        self.remove(room, self.lead)
        self.deliver(child, "peer-native", [{"type": "finish", "body": "Ready"}])
        question = self.store.claim()
        self.deliver(question, "peer-native", [{"type": "reply", "body": "Historical answer"}])
        peer = self.store.claim()
        self.assertEqual((peer["task"], peer["agent"]), (parent["task"], self.peer))
        self.deliver(peer, "peer-native", [{"type": "finish", "body": "Combined"}])
        data = self.store.snapshot(room)
        self.assertEqual([t["status"] for t in data["tasks"]], ["review", "review"])
        self.assertTrue(any(m["body"] == "Historical answer" and m["recipient"] == "" for m in data["messages"]))
        self.assertIsNone(self.store.claim())

    def test_unanswered_questions_notify_requester_without_waking_departed_member(self) -> None:
        room = self.room()
        self.assign(room, self.peer)
        job = self.store.claim()
        self.deliver(job, "peer-native", [{"type": "ask", "to": self.lead, "body": "Which policy?"}])
        self.remove(room, self.lead)
        notice = self.store.claim()
        self.assertEqual((notice["agent"], notice["task"]), (self.peer, job["task"]))
        self.assertIn("left before answering", self.store.context(notice)[2])
        self.assertFalse(any(j["status"] == "queued" and j["agent"] == self.lead for j in self.store.snapshot(room)["jobs"]))

    def test_archive_purge_clears_former_identity_only_in_deleted_group(self) -> None:
        room, other = self.room(), self.room()
        for group in (room, other):
            self.remove(group, self.lead)
        self.store.mutate(room, "disband", {})
        with self.assertRaisesRegex(ValueError, "只读"):
            self.remove(room, self.peer)
        self.store.delete_room(room)
        with self.store.connect() as db:
            self.assertEqual(db.execute("SELECT room FROM former_members").fetchone()[0], other)
            self.assertEqual(db.execute("PRAGMA foreign_key_check").fetchall(), [])

    def test_unanswered_question_records_notice_for_delivered_cards_and_wakes_open_chat(self) -> None:
        for mode in ("review", "done", "chat"):
            with self.subTest(mode=mode):
                room = self.room()
                chat = mode == "chat"
                if chat:
                    self.store.mutate(room, "message", {"to": self.peer, "body": "Discuss the review"})
                else:
                    self.assign(room, self.peer)
                job = self.store.claim()
                actions = [{"type": "ask", "to": self.lead, "body": "Any final notes?"}]
                if not chat:
                    actions.append({"type": "finish", "body": "Results are ready."})
                self.deliver(job, f"native-{room}", actions)
                if mode == "done":
                    self.store.mutate(room, "accept", {"task": job["task"]})
                self.remove(room, self.lead)
                state = self.store.snapshot(room)
                self.assertTrue(any(m["kind"] == "notice" and "left before answering" in m["body"] for m in state["messages"]))
                self.assertEqual([j["agent"] for j in state["jobs"] if j["status"] == "queued"], [self.peer] if chat else [])

    def test_shared_file_from_removed_member_deletes_without_changing_sibling_group(self) -> None:
        room, other = self.room(), self.room()
        for group in (room, other):
            self.assign(group, self.lead)
            job = self.store.claim()
            self.deliver(job, f"session-{group}", [
                {"type": "file", "name": "report.md", "content": "A shared report"},
                {"type": "finish", "body": "Report submitted", "files": ["report.md"]},
            ])
        self.remove(room, self.lead)
        doc = self.store.snapshot(room)["files"][0]
        sibling = self.store.snapshot(other)["files"][0]
        self.assertNotEqual(doc["path"], sibling["path"])
        self.store.mutate(room, "delete_file", {"file": doc["id"]})
        after = self.store.snapshot(room)
        self.assertEqual(after["files"], [])
        self.assertEqual(after["formerMembers"][0]["name"], "June")
        self.assertTrue(any(m["kind"] == "deliver" and not m["refs"] and m["author_name"] == "June" for m in after["messages"]))
        self.assertFalse(Path(doc["path"]).exists())
        self.assertEqual(Path(sibling["path"]).read_text(), "A shared report")
        self.assertEqual(len(self.store.snapshot(other)["members"]), 2)
