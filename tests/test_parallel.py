import asyncio
import json
import tempfile
import threading
import time
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from unittest.mock import patch

from agents import Result
from workroom import Store, WORKER_LIMIT


class ParallelWorkTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name) / "data"
        self.store = Store(self.root)
        self.addCleanup(self.store.close)
        self.people = [self.store.profile({"provider": "codex", "model": name}) for name in ("A", "B", "C", "D")]

    def room(self, title: str = "Lab", **options) -> int:
        members = [{"profile": person, "name": name, "avatar": "anime:01", "role_title": "Editor",
                    "role_prompt": "Review the group documents."} for person, name in zip(self.people, ("A","B","C","D"))]
        return self.store.create({"title": title, "members": members, **options})

    def task(self, room: int, agent: str = "", title: str = "Review") -> None:
        self.store.mutate(room, "tasks", {"to": agent, "title": title, "body": "Review the input"})

    def apply(self, job: dict, session: str, actions: list | None = None) -> None:
        self.store.apply(job, Result(json.dumps({"message": "Recorded", "actions": actions or []}),session,"A"))

    def set_limit(self, limit: int) -> None:
        self.store.set_provider_limits({"codex":limit})

    def exercise_busy_recipient(self, request: str, capacity: int) -> None:
        a = self.people[0]
        b = self.store.profile({"provider":"claude", "model":"B"})
        members = [{"profile":agent,"name":name,"role_title":"Editor","role_prompt":"Check totals",
                    "avatar":"anime:01"} for agent, name in ((a,"A"), (b,"B"))]
        room = self.store.create({"title":"Busy recipient", "members":members})
        self.store.set_provider_limits({"claude":capacity})
        self.task(room, b, "B's original task")
        self.task(room, a, "A's original task")
        b_task, a_task = [task["id"] for task in self.store.snapshot(room)["tasks"]]
        b_started, release_b = threading.Event(), threading.Event()
        response_kind = "reply" if request == "ask" else "deliver"

        async def turn(provider, model, session, prompt, cwd, progress, cancel):
            context = json.loads(prompt.rsplit("\n工作上下文\n", 1)[1])
            message, actor = context["incoming"], context["you"]
            if actor == b and context["current_task"] == b_task:
                b_started.set()
                if not release_b.wait(8):
                    raise RuntimeError("B's original task was never released")
                action = {"type":"finish","body":"Original work complete"}
            elif actor == a and message["kind"] == "assign":
                if not b_started.wait(8):
                    raise RuntimeError("A did not overlap B's original task")
                action = {"type":request,"to":b,"title":"Check the total","body":"Check the total"}
            elif actor == b and message["kind"] == request and message["sender"] == a:
                action = {"type":"reply" if request == "ask" else "finish","body":"Total is 12"}
            elif actor == a and message["kind"] == response_kind and context["current_task"] == a_task:
                self.assertEqual(session, f"{a}/{a_task}")
                self.assertIn("Total is 12", message["body"])
                action = {"type":"finish","body":"Confirmed total"}
            else:
                raise RuntimeError(f"Unexpected delivery to {actor}: {message}")
            return Result(json.dumps({"message":"","actions":[action]}),
                          session or f"{actor}/{context['current_task']}", model)

        def wait_for(predicate):
            deadline = time.monotonic() + 5
            while True:
                state = self.store.snapshot(room)
                self.assertFalse([job["detail"] for job in state["jobs"] if job["status"] == "failed"])
                if predicate(state):
                    return state
                if time.monotonic() >= deadline:
                    self.fail(f"Timed out waiting for jobs: {state['jobs']}")
                time.sleep(0.01)

        with patch("workroom.native_turn", side_effect=turn), ThreadPoolExecutor(max_workers=2) as pool:
            workers = [pool.submit(self.store.work) for _ in range(2)]
            try:
                if capacity == 1:
                    state = wait_for(lambda s: len(s["jobs"]) == 3 and s["jobs"][2]["status"] == "queued")
                    self.assertEqual([job["status"] for job in state["jobs"]], ["running","done","queued"])
                    self.assertEqual([task["status"] for task in state["tasks"][:2]], ["running","waiting"])
                    self.assertIsNone(self.store.claim())
                else:
                    state = wait_for(lambda s: s["tasks"][1]["status"] == "review")
                    self.assertEqual(state["jobs"][0]["status"], "running")
                    self.assertNotEqual(state["jobs"][0]["stream"], state["jobs"][2]["stream"])
                release_b.set()
                final = wait_for(lambda s: all(t["status"] == "review" for t in s["tasks"]))
                self.assertEqual([job["agent"] for job in final["jobs"]], [b,a,b,a])
                self.assertTrue(all(job["status"] == "done" and job["attempt"] == 1 for job in final["jobs"]))
                self.assertEqual(len(final["tasks"]), 2 if request == "ask" else 3)
                if capacity == 1:
                    self.assertGreaterEqual(final["jobs"][2]["started"], final["jobs"][0]["ended"])
            finally:
                release_b.set()
                self.store.stop.set()
                self.store.wake_workers()
                for worker in workers:
                    worker.result(timeout=5)

    def test_question_queues_behind_busy_recipient_and_wakes_asker(self) -> None:
        self.exercise_busy_recipient("ask", 1)

    def test_delegated_task_queues_behind_busy_recipient_and_wakes_parent(self) -> None:
        self.exercise_busy_recipient("assign", 1)

    def test_busy_recipient_can_answer_question_on_spare_slot(self) -> None:
        self.exercise_busy_recipient("ask", 2)

    def test_busy_recipient_can_run_delegated_task_on_spare_slot(self) -> None:
        self.exercise_busy_recipient("assign", 2)

    def test_stopped_mention_then_identical_resend_runs_only_the_new_deliveries(self) -> None:
        self.set_limit(1)
        room = self.room()
        a, b = self.people[:2]
        message = {"body": "@A @B Please check the plan"}
        self.store.mutate(room, "message", message)
        original, _ = self.store.snapshot(room)["jobs"]
        entered, allow_exit = threading.Event(), threading.Event()
        calls = []

        async def turn(provider, model, session, prompt, cwd, progress, cancel):
            context = json.loads(prompt.rsplit("\n工作上下文\n", 1)[1])
            actor, mid = context["you"], context["incoming"]["id"]
            calls.append((actor, mid))
            if (actor, mid) == (a, original["message"]):
                entered.set()
                if not allow_exit.wait(5):
                    raise TimeoutError("test did not release interrupted turn")
                reply = "late reply to the stopped request"
            else:
                reply = "completed turn"
                if actor == b and mid != original["message"]:
                    self.store.stop.set()
            return Result(json.dumps({"message": reply, "actions": []}), session or actor, model)

        with patch("workroom.native_turn", side_effect=turn), ThreadPoolExecutor(max_workers=1) as pool:
            worker = pool.submit(self.store.work)
            try:
                self.assertTrue(entered.wait(5))
                self.store.mutate(room, "stop", {"job": original["id"]})
                self.store.mutate(room, "message", message)
                self.store.mutate(room, "stop", {"job": original["id"]})
                second = self.store.snapshot(room)["jobs"][-1]["message"]
                self.assertNotEqual(second, original["message"])
                self.assertIsNone(self.store.claim(), "a stopping process still owns its slot")
                allow_exit.set()
                worker.result(timeout=5)
            finally:
                allow_exit.set()
                self.store.stop.set()
                self.store.wake_workers()
        self.assertEqual(calls, [(a, original["message"]), (a, second), (b, second)])
        final = self.store.snapshot(room)
        self.assertEqual([(j["status"], j["attempt"]) for j in final["jobs"]],
                         [("cancelled", 1), ("cancelled", 0), ("done", 1), ("done", 1)])
        self.assertGreaterEqual(final["jobs"][2]["started"], final["jobs"][0]["ended"])
        self.assertEqual([(m["sender"], m["reply"]) for m in final["messages"] if m["kind"] == "talk"],
                         [(a, second), (b, second)])
        self.assertEqual([m["reply"] for m in final["messages"] if m["kind"] == "notice" and m["reply"]],
                         [original["message"]])
        self.assertFalse(final["tasks"])
        reopened = Store(self.root)
        self.addCleanup(reopened.close)
        self.assertIsNone(reopened.claim())

    def test_stopping_a_mention_only_clears_queued_siblings_of_that_message(self) -> None:
        self.set_limit(2)
        room, peer = self.room(), self.room("Other group")
        message = {"body": "@A @B @C Please check"}
        self.store.mutate(room, "message", message)
        first, second = self.store.claim(), self.store.claim()
        self.store.mutate(room, "message", message)
        self.task(room, self.people[2], "Independent review")
        self.store.mutate(peer, "message", message)
        self.store.mutate(room, "stop", {"job": first["id"]})
        self.assertTrue(self.store.aborts[first["id"]].is_set())
        self.assertFalse(self.store.aborts[second["id"]].is_set())
        self.apply(second, "still-running")
        statuses = [j["status"] for j in self.store.snapshot(room)["jobs"]]
        self.assertEqual(statuses, ["stopping", "done", "cancelled"] + ["queued"] * 4)
        self.assertEqual([j["status"] for j in self.store.snapshot(peer)["jobs"]], ["queued"] * 3)

    def test_individual_stop_keeps_its_scope_when_the_selected_reply_starts(self) -> None:
        self.set_limit(1)
        room = self.room()
        self.store.mutate(room, "message", {"body":"@A @B @C Please reply"})
        running = self.store.claim()
        queued = self.store.snapshot(room)["jobs"][1]
        self.assertEqual(queued["status"], "queued")
        self.apply(running, "first")
        claimed = self.store.claim()
        self.assertEqual(queued["id"], claimed["id"])
        self.store.mutate(room, "stop", {"job":queued["id"], "cancel_pending_replies":False})
        self.assertEqual([j["status"] for j in self.store.snapshot(room)["jobs"]], ["done", "stopping", "queued"])

    def test_stopping_a_derived_task_cancels_its_unstarted_original_recipient(self) -> None:
        room = self.room()
        a = self.people[0]
        b = self.store.profile({"provider":"claude", "model":"held"})
        self.store.mutate(room, "invite", {"profile":b, "name":"Lee", "avatar":"anime:02",
                                           "role_title":"Editor", "role_prompt":"Review the plan"})
        self.store.set_provider_limits({"claude":1, "codex":1})
        self.task(room, b, "Other work")
        occupied = self.store.claim()
        self.store.mutate(room, "message", {"body":"@A @Lee Deliver the plan"})
        proposal = self.store.claim()
        self.assertEqual(proposal["agent"], a)
        self.apply(proposal, "proposer", [{"type":"create_task", "to":a, "title":"Plan", "body":"Write the plan"}])
        active = self.store.claim()
        self.assertEqual(active["agent"], a)
        self.assertEqual(self.store.snapshot(room)["tasks"][-1]["source_message"], proposal["message"])
        self.store.mutate(room, "stop", {"task":active["task"]})
        self.assertFalse(self.store.aborts[occupied["id"]].is_set())
        self.apply(occupied, "independent", [{"type":"finish", "body":"Other work is ready"}])
        final = self.store.snapshot(room)
        self.assertEqual([j["status"] for j in final["jobs"]], ["done", "done", "cancelled", "stopping"])
        self.assertEqual([t["status"] for t in final["tasks"]], ["review", "cancelled"])
        self.assertIsNone(self.store.claim())

    def test_global_provider_slots_across_rooms_and_models(self) -> None:
        room, peer = self.room(), self.room("Peer")
        claude = self.store.profile({"provider": "claude", "model": "mock"})
        self.store.mutate(peer, "invite", {"profile": claude, "name": "Rue", "avatar": "anime:27",
                                          "role_title": "Editor", "role_prompt": "Check notes"})
        self.task(room, self.people[0])
        self.task(peer, self.people[1])
        self.task(peer, claude)
        with ThreadPoolExecutor(max_workers=4) as pool:
            claimed = [job for job in pool.map(lambda _: self.store.claim(), range(4)) if job]
        self.assertEqual({job["agent"] for job in claimed}, {self.people[0], claude})
        self.store.set_prompt_profile(self.people[1])
        with patch("workroom.native_turn") as native:
            with self.assertRaisesRegex(ValueError, "名额已满"):
                asyncio.run(self.store.role_prompt({"title": "Editor"}, lambda: False))
            native.assert_not_called()
        self.store.mutate(room, "disband", {})
        self.assertIsNone(self.store.claim())  # A terminating child still occupies its provider slot.
        self.set_limit(2)
        self.assertEqual(self.store.claim()["agent"], self.people[1])
        self.set_limit(1)
        self.task(peer, self.people[2])
        self.assertIsNone(self.store.claim())
        limits = self.store.snapshot(overview=True)["providerLimits"]
        self.assertEqual(limits["codex"], 1)
        with self.assertRaises(ValueError):
            self.store.set_provider_limits({"codex": 6, "unknown": 2})
        self.assertEqual(self.store.snapshot(overview=True)["providerLimits"], limits)

    def test_role_draft_occupies_a_slot_until_its_cli_returns(self) -> None:
        room = self.room()
        self.store.set_prompt_profile(self.people[0])
        self.task(room, self.people[1])
        async def generate(*_args):
            self.assertIsNone(self.store.claim())
            return Result("Draft", "temp", "mock")
        with patch("workroom.native_turn", side_effect=generate):
            self.assertEqual(asyncio.run(self.store.role_prompt({"title":"Writer"}, lambda:False)), "Draft")
        self.assertEqual(self.store.claim()["agent"], self.people[1])

    def test_atomic_load_balancing_and_concurrent_global_claims(self) -> None:
        self.set_limit(WORKER_LIMIT)
        room, other = self.room(), self.room("Second")
        with ThreadPoolExecutor(max_workers=12) as pool:
            list(pool.map(lambda _: self.task(room), range(12)))
            self.task(other,self.people[0]); self.task(other,self.people[1]); self.task(other,self.people[2])
            jobs = [j for j in pool.map(lambda _:self.store.claim(), range(16)) if j]
        owners = [t["owner"] for t in self.store.snapshot(room)["tasks"]]
        self.assertEqual([owners.count(person) for person in self.people], [3,3,3,3])
        self.assertEqual(len(jobs),WORKER_LIMIT)
        self.assertEqual(len({j["id"] for j in jobs}),WORKER_LIMIT)
        self.assertEqual(len({(j["room"],j["agent"],j["stream"]) for j in jobs}),WORKER_LIMIT)

    def test_session_pinning_limit_changes_and_independent_stops(self) -> None:
        room = self.room()
        actor = self.people[0]
        self.task(room,actor,"Existing")
        old = self.store.claim()
        self.apply(old,"legacy-main")
        self.set_limit(2)
        self.store.mutate(room,"message",{"to":actor,"task":old["task"],"body":"Continue"})
        self.task(room,actor,"Independent")
        main, independent = self.store.claim(),self.store.claim()
        self.assertEqual(self.store.context(main)[0]["session"],"legacy-main")
        self.assertEqual(self.store.context(independent)[0]["session"],"")
        self.assertEqual((main["stream"],independent["stream"]),(0,independent["task"]))
        with self.assertRaisesRegex(RuntimeError,"会话"):self.store.reserve_session(independent,"legacy-main")
        self.store.mutate(room,"message",{"to":actor,"task":independent["task"],"body":"Follow up"})
        self.set_limit(1)
        self.assertIsNone(self.store.claim())
        self.store.mutate(room,"stop",{"task":main["task"]})
        self.assertTrue(self.store.aborts[main["id"]].is_set())
        self.assertFalse(self.store.aborts[independent["id"]].is_set())
        self.apply(independent,"task-only")
        self.assertIsNone(self.store.claim())  # A stopping native process still occupies its slot.
        reopened=Store(self.root);self.addCleanup(reopened.close)
        following=reopened.claim()
        self.assertEqual(reopened.context(following)[0]["session"],"task-only")
        self.assertEqual(reopened.snapshot(room)["providerLimits"]["codex"],1)
        for value in (0,WORKER_LIMIT+1,True,"2",2.5):
            with self.assertRaises(ValueError):self.set_limit(value)

    def test_chat_and_each_task_remain_ordered_at_limit_four(self) -> None:
        room=self.room(); who=self.people[0];self.set_limit(4)
        for text in ("First","Second"):self.store.mutate(room,"message",{"to":who,"body":text})
        self.task(room,who)
        tid=self.store.snapshot(room)["tasks"][0]["id"]
        self.store.mutate(room,"message",{"to":who,"task":tid,"body":"Next step"})
        chat,task=self.store.claim(),self.store.claim()
        self.assertEqual((chat["task"],task["task"]),(None,tid))
        self.assertIsNone(self.store.claim())
        self.apply(task,"task");next_task=self.store.claim()
        self.assertEqual(self.store.context(next_task)[0]["session"],"task")
        self.apply(chat,"chat");next_chat=self.store.claim()
        self.assertEqual(self.store.context(next_chat)[0]["session"],"chat")
        self.assertNotEqual(next_chat["stream"],next_task["stream"])

    def test_three_simultaneous_deliveries_wake_parent_once_with_exact_file_versions(self) -> None:
        self.set_limit(3)
        room=self.room(); self.task(room,self.people[0])
        parent=self.store.claim()
        self.apply(parent,"lead",[{"type":"assign","title":"Review "+str(i),"body":"Return your version"} for i in range(3)])
        children=[self.store.claim() for _ in range(3)]
        barrier=threading.Barrier(3)
        def deliver(job:dict) -> None:
            barrier.wait(3)
            self.apply(job,job["agent"],[{"type":"file","name":"notes.txt","content":job["agent"]},
                {"type":"finish","body":"My notes","files":["notes.txt"]}])
        with ThreadPoolExecutor(max_workers=3) as pool:list(pool.map(deliver,children))
        state=self.store.snapshot(room)
        receipts=[p for p in state["messages"] if p["kind"]=="deliver"]
        files={f["id"]:f for f in state["files"]}
        self.assertEqual(len(receipts),3)
        for receipt in receipts:self.assertEqual(Path(files[receipt["refs"][0]]["path"]).read_text(),receipt["sender"])
        resume=self.store.claim()
        self.assertEqual(resume["task"],parent["task"]);self.assertIsNone(self.store.claim())
        self.store.context(resume)
        self.assertEqual(set(self.store.snapshot(room)["jobs"][-1]["seen"]),set(files))
        with self.assertRaisesRegex(ValueError,"版本"):self.apply(resume,"lead",[{"type":"finish","body":"Unclear","files":["notes.txt"]}])
        self.apply(resume,"lead",[{"type":"finish","body":"Combined","files":list(files)}])
        self.apply(resume,"lead",[{"type":"file","name":"late.txt","content":"late"}])
        self.assertTrue(all(t["status"]=="review" for t in self.store.snapshot(room)["tasks"]))
        self.assertEqual(len(self.store.snapshot(room)["files"]),3)

    def test_stale_file_revision_and_stale_run_attempt_are_rejected(self) -> None:
        self.set_limit(2)
        room=self.room();self.store.mutate(room,"files",{"name":"shared.txt","content":"base"})
        old=self.store.snapshot(room)["files"][0]["id"]
        for person in self.people[:2]:self.task(room,person)
        first,second=self.store.claim(),self.store.claim()
        for j in (first,second):self.store.context(j)
        change={"type":"file","name":"shared.txt","content":"updated","base_version":old}
        self.apply(first,"first",[change])
        with self.assertRaisesRegex(ValueError,"新版本"):self.apply(second,"second",[change])
        self.apply(second,"second",[{"type":"finish","body":"The version I read","files":["shared.txt"]}])
        self.assertEqual(self.store.snapshot(room)["messages"][-1]["refs"],[old])
        self.task(room,self.people[2])
        stale=self.store.claim()
        with self.store.connect(True) as c:c.execute("UPDATE jobs SET status='failed' WHERE id=?",(stale["id"],))
        self.store.mutate(room,"retry",{"job":stale["id"]});fresh=self.store.claim()
        self.assertEqual(fresh["attempt"],stale["attempt"]+1)
        self.apply(stale,"discard");self.assertFalse(self.store.reserve_session(stale,"discard"))
        self.apply(fresh,"fresh")
        self.assertEqual(self.store.snapshot(room)["jobs"][-1]["session"],"fresh")

    def test_no_delegation_after_finish_and_no_self_wakeup(self) -> None:
        room=self.room();self.task(room,self.people[0]);job=self.store.claim()
        delegate={"type":"assign","to":self.people[1],"title":"Late","body":"Late child"}
        finish={"type":"finish","body":"Ready"}
        with self.assertRaisesRegex(ValueError,"不能再分派"):self.apply(job,"mine",[finish,delegate])
        for dest in (self.people[0],"missing"):
            with self.assertRaises(ValueError):self.apply(job,"mine",[{"type":"mention","to":dest,"body":"Loop"}])
        self.assertEqual(len(self.store.snapshot(room)["jobs"]),1)
        self.apply(job,"mine",[finish])
        self.store.mutate(room,"message",{"task":job["task"],"to":self.people[0],"body":"Explain the handoff."})
        followup=self.store.claim()
        with self.assertRaisesRegex(ValueError,"不能再分派"):self.apply(followup,"mine",[delegate])
        self.assertEqual(len(self.store.snapshot(room)["tasks"]),1)

    def test_failed_child_wakes_its_parent_without_passing_acceptance(self) -> None:
        room=self.room();self.task(room,self.people[0])
        parent=self.store.claim()
        self.apply(parent,"lead",[{"type":"assign","to":self.people[1],"title":"Count","body":"Count the input"}])
        async def broken(*_args):
            self.store.stop.set()
            raise RuntimeError("provider unavailable")
        with patch("workroom.native_turn",side_effect=broken):self.store.work()
        self.store.stop.clear()
        notice=self.store.claim()
        self.assertEqual((notice["agent"],notice["task"]),(parent["agent"],parent["task"]))
        with self.assertRaisesRegex(ValueError,"子任务尚未提交"):
            self.apply(notice,"lead",[{"type":"finish","body":"Premature"}])
        self.apply(notice,"lead",[])
        self.assertEqual([t["status"] for t in self.store.snapshot(room)["tasks"]],["waiting","failed"])

    def test_empty_budget_yields_to_next_room_in_same_claim_and_boolean_is_not_a_file(self) -> None:
        blocked,other=self.room(),self.room()
        self.task(blocked,self.people[0]);self.task(other,self.people[0])
        self.store.mutate(other,"files",{"name":"one.txt","content":"first version"})
        with self.store.connect(True) as c:c.execute("UPDATE rooms SET budget=0 WHERE id=?",(blocked,))
        job=self.store.claim()
        self.assertEqual(job["room"],other)
        self.assertEqual(self.store.snapshot(blocked)["room"]["paused"],1)
        with self.assertRaisesRegex(ValueError,"版本"):self.apply(job,"s",[{"type":"finish","body":"Bad reference","files":[True]}])

    def test_permanent_deletion_is_scoped_retriable_and_restart_safe(self) -> None:
        project=Path(self.temp.name)/"project";project.mkdir()
        sentinel=project/"user.txt";sentinel.write_text("external")
        kept=self.room("Keep",cwd=str(project));gone=self.room("Delete",cwd=str(project))
        self.store.mutate(gone,"files",{"name":"private.txt","content":"private"})
        self.store.mutate(kept,"files",{"name":"private.txt","content":"keep"})
        self.store.mutate(gone,"message",{"to":self.people[0],"body":"Please work"})
        with self.assertRaisesRegex(ValueError,"先解散"):self.store.mutate(gone,"delete",{})
        folder=Path(self.store.snapshot(gone)["room"]["files_directory"])
        (folder/"external-link").symlink_to(project,target_is_directory=True)
        self.store.mutate(gone,"disband",{})
        with patch("workroom.shutil.rmtree",side_effect=OSError("busy")),self.assertRaises(OSError):self.store.delete_room(gone)
        with self.assertRaisesRegex(ValueError,"正在删除"):
            self.store.mutate(kept,"directory",{"cwd":str(folder)})
        reopened=Store(self.root);self.addCleanup(reopened.close)
        self.assertFalse(folder.exists());self.assertEqual(sentinel.read_text(),"external")
        self.assertEqual([r["id"] for r in reopened.snapshot(overview=True)["rooms"]],[kept])
        reopened.delete_room(gone)
        with reopened.connect() as c:
            for table in ("members","tasks","messages","files","jobs","user_alerts","task_sessions","session_owners","pending_room_deletions"):
                self.assertEqual(c.execute(f"SELECT COUNT(*) FROM {table} WHERE room=?",(gone,)).fetchone()[0],0)
            self.assertEqual(c.execute("PRAGMA foreign_key_check").fetchall(),[])
        self.assertEqual(Path(reopened.snapshot(kept)["files"][0]["path"]).read_text(),"keep")
        self.assertGreater(self.room("New"),gone)

    def test_deleting_a_default_workspace_shared_by_another_group_requires_relocation(self) -> None:
        first=self.room();folder=Path(self.store.snapshot(first)["room"]["cwd"])
        other=self.room("Using shared folder",cwd=str(folder))
        self.store.mutate(first,"disband",{})
        with self.assertRaisesRegex(ValueError,"其他群仍在使用"):self.store.delete_room(first)
        self.assertTrue(folder.is_dir())
        self.store.mutate(other,"directory",{"cwd":self.temp.name})
        self.store.delete_room(first)
        self.assertFalse(folder.exists())

    def test_idle_delete_clears_old_message_from_database_and_wal(self) -> None:
        room=self.room()
        self.store.state_tag(room,False,80)
        private="private-record-32c6e505f8e2"
        self.store.mutate(room,"message",{"body":private,"post_only":True})
        wal=Path(str(self.store.db)+"-wal")
        self.assertIn(private.encode(),wal.read_bytes())
        self.store.mutate(room,"disband",{});self.store.delete_room(room)
        for file in (self.store.db,wal):
            if file.exists():self.assertNotIn(private.encode(),file.read_bytes())
