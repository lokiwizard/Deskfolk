"""Deterministic transaction and compatibility checks. Live adapters are tested in examples/."""
import asyncio
import json
import os
import signal
import sys
import tempfile
import threading
import unittest
from pathlib import Path
from unittest.mock import patch

from agents import Result, Transport
from workroom import Store


class WorkroomTests(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        discovery = patch("workroom.discover", return_value=[])
        discovery.start()
        self.addCleanup(discovery.stop)
        self.store = Store(self.root)
        self.addCleanup(self.store.close)
        self.profile = self.store.profile({"provider":"codex","model":"model-a"})
        self.reviewer = self.store.profile({"provider":"codex","model":"model-b"})

    def identity(self, key: str, name: str) -> dict:
        return {"profile":key,"name":name,"avatar":"anime:03","role_title":"Researcher","role_prompt":"Act as "+name}

    def room(self, name: str, goal: str="") -> int:
        return self.store.create({"title":name,"language":"en","members":[self.identity(self.profile,"Writer"),self.identity(self.reviewer,"Checker")],"lead":self.profile,"goal":goal})

    def take(self) -> dict:
        job = self.store.claim()
        self.assertIsNotNone(job)
        return job

    @staticmethod
    def result(session: str, model: str, actions: list, message: str="Recorded") -> Result:
        return Result(json.dumps({"message":message,"actions":actions}), session, model)

    def test_cloned_model_profiles_and_room_identities(self) -> None:
        room = self.room("Design")
        self.store.profile({"id":self.profile,"provider":"codex","name":"Writer v2","model":"model-c","avatar":"portrait:05"})
        self.store.remove_profile(self.reviewer)
        data = self.store.snapshot(room)
        self.assertEqual([(m["name"],m["model"],m["avatar"]) for m in data["members"]],[("Writer","model-a","anime:03"),("Checker","model-b","anime:03")])
        self.assertEqual(len(data["room"]["faces"]),2)
        with self.assertRaises(ValueError):
            self.store.create({"title":"Missing identity","members":[self.profile]})
        with self.assertRaises(ValueError):
            self.store.mutate(room,"members",{"agent":self.profile,"name":"Writer","model":"model-a","avatar":"anime:28"})
        self.assertEqual(len(self.store.snapshot(overview=True)["rooms"]),1)

    def test_chat_guidance_preserves_original_messages_and_markdown_deliverables(self) -> None:
        room = self.room("Editorial", "Review the draft")
        job = self.take()
        _, _, prompt = self.store.context(job)
        self.assertIn("群聊默认用普通文本", prompt)
        self.assertIn("Write all group messages, task titles and deliverables in English", prompt)
        note = "**Ready** for review."
        report = "# Results\n\n**Sample** `a ** b`\n"
        self.store.apply(job, self.result("formatting", "model-a", [
            {"type":"file", "name":"report.md", "content":report},
            {"type":"finish", "body":"The report is ready.", "files":["report.md"]},
        ], message=note))
        snapshot = self.store.snapshot(room)
        self.assertTrue(any(message["body"] == note for message in snapshot["messages"]))
        self.assertEqual(Path(snapshot["files"][0]["path"]).read_bytes(), report.encode())

    def test_file_versions_and_event_transaction(self) -> None:
        a,b = self.room("A","Draft"),self.room("B")
        self.store.mutate(a,"files",{"name":"spec.txt","content":"First"})
        self.store.mutate(a,"files",{"name":"spec.txt","content":"Second"})
        self.store.mutate(b,"files",{"name":"secret.txt","content":"Unrelated"})
        files = self.store.snapshot(a)["files"]
        self.assertEqual([Path(f["path"]).read_text() for f in files],["First","Second"])
        self.assertNotEqual(files[0]["sha"],files[1]["sha"])
        foreign=self.store.snapshot(b)["files"][0]["id"]
        job=self.take()
        actions=[{"type":"file","name":"rolled-back.txt","content":"Transient"},{"type":"handoff","body":"Share","to":self.reviewer,"files":[foreign]}]
        with self.assertRaises(ValueError):
            self.store.apply(job,self.result("owned","model-a",actions))
        state=self.store.snapshot(a)
        self.assertEqual(len(state["files"]),2)
        self.assertFalse(any(m["sender"]==self.profile for m in state["messages"]))
        self.assertFalse(list(Path(state["room"]["files_directory"]).glob("*/rolled-back.txt")))
        self.store.apply(job,self.result("owned","model-a",[{"type":"finish","body":"Submitted","files":[files[0]["id"]]}]))
        self.assertEqual(self.store.snapshot(a)["messages"][-1]["refs"],[files[0]["id"]])

    def test_reusable_configuration_and_private_role_per_room(self) -> None:
        a,b=self.room("First"),self.room("Second")
        self.assertEqual(self.profile,self.store.profile({"provider":"codex","model":"model-a"}))
        self.assertEqual(set(self.store.snapshot(overview=True)["profiles"][0]),{"id","provider","model"})
        self.store.mutate(a,"members",{"agent":self.profile,"name":"Publisher","role_prompt":"ALPHA ROLE"})
        self.store.mutate(b,"members",{"agent":self.profile,"name":"Planner","role_prompt":"BETA ROLE"})
        self.store.mutate(b,"members",{"agent":self.reviewer,"role_prompt":"PRIVATE REVIEW ROLE"})
        self.store.mutate(b,"message",{"to":self.profile,"body":"How should we proceed?"})
        job=self.take()
        _,_,prompt=self.store.context(job)
        self.assertIn("BETA ROLE",prompt)
        self.assertNotIn("ALPHA ROLE",prompt)
        self.assertNotIn("PRIVATE REVIEW ROLE",prompt)
        with self.assertRaisesRegex(ValueError,"当前回合"):
            self.store.mutate(b,"members",{"agent":self.profile,"role_prompt":"New brief"})
        self.store.apply(job,self.result("old-session","model-a",[]))
        self.store.mutate(b,"members",{"agent":self.profile,"name":"June","role_title":"Editor","role_prompt":"New brief"})
        reopened=Store(self.root)
        member=reopened.snapshot(b)["members"][0]
        self.assertEqual((member["name"],member["role_prompt"],member["session"]),("June","New brief",""))
        self.assertEqual(reopened.snapshot(a)["members"][0]["role_prompt"],"ALPHA ROLE")
        post=reopened.snapshot(b)["messages"][-1]
        self.assertEqual((post["author_name"],post["role_title"],post["model"]),("Planner","Researcher","model-a"))
        identity=self.identity(self.profile,"Guest")
        del identity["role_prompt"]
        with self.assertRaises(ValueError):
            reopened.create({"title":"Missing role","members":[identity]})
        pid=reopened.profile({"provider":"claude","model":""})
        with self.assertRaises(ValueError):
            reopened.mutate(b,"invite",{**identity,"profile":pid})
        self.assertEqual(len(reopened.snapshot(b)["members"]),2)

    def test_old_duplicate_profiles_preserve_group_speakers(self) -> None:
        room=self.room("Existing","First")
        self.store.apply(self.take(),self.result("historical-session","model-a",[]))
        with self.store.connect(True) as c:
            c.execute("ALTER TABLE members DROP COLUMN profile_id")
            c.execute("ALTER TABLE members DROP COLUMN role_prompt")
            c.execute("ALTER TABLE members DROP COLUMN role_title")
            c.execute("DROP TABLE profiles")
            c.execute("CREATE TABLE profiles(id TEXT PRIMARY KEY,provider TEXT,name TEXT UNIQUE,model TEXT,avatar TEXT)")
            c.executemany("INSERT INTO profiles VALUES(?,?,?,?,?)",[
                ("canonical","codex","Old alias","model-a","portrait:02"),
                (self.profile,"codex","Other alias","model-a","anime:08"),
                (self.reviewer,"codex","Reviewer","model-b","anime:01")])
        migrated=Store(self.root)
        snapshot=migrated.snapshot(room)
        self.assertEqual(len(snapshot["profiles"]),2)
        member=snapshot["members"][0]
        self.assertEqual((member["agent"],member["profile_id"],member["name"],member["avatar"],member["role_prompt"],member["session"]),
                         (self.profile,"canonical","Writer","anime:03","","historical-session"))
        self.assertEqual(snapshot["messages"][-1]["sender"],self.profile)
        with self.assertRaisesRegex(ValueError,"已加入"):
            migrated.mutate(room,"invite",self.identity("canonical","New alias"))
        self.assertEqual(Store(self.root).snapshot(room)["members"],snapshot["members"])

    def test_model_history_survives_edits_and_restart(self) -> None:
        r=self.room("Models","First")
        self.store.apply(self.take(),self.result("session-a","reported-a",[]))
        self.store.mutate(r,"members",{"agent":self.profile,"name":"Writer","model":"model-b","avatar":"portrait:07"})
        self.assertFalse(self.store.snapshot(r)["members"][0]["session"])
        self.store.mutate(r,"message",{"to":self.profile,"body":"Second"})
        self.store.apply(self.take(),self.result("session-b","reported-b",[]))
        reopened=Store(self.root).snapshot(r)
        self.assertEqual([p["model"] for p in reopened["messages"] if p["sender"]==self.profile],["reported-a","reported-b"])
        with self.store.connect(True) as c:
            c.execute("UPDATE jobs SET actual='changed-metadata' WHERE room=?",(r,))
        self.assertEqual([p["model"] for p in self.store.snapshot(r)["messages"] if p["sender"]==self.profile],["reported-a","reported-b"])

    def test_legacy_message_model_migration(self) -> None:
        r=self.room("Previous version","First")
        first=self.take()
        self.store.apply(first,self.result("session","recorded-model",[]))
        self.store.mutate(r,"message",{"to":self.profile,"body":"Second"})
        second=self.take()
        self.store.apply(second,self.result("session","other-model",[]))
        with self.store.connect(True) as c:
            c.execute("ALTER TABLE messages DROP COLUMN model")
            c.execute("INSERT INTO jobs(room,task,agent,message,status,actual) VALUES(?,?,?,?,?,?)",
                      (r,second["task"],self.profile,second["message"],"done","conflicting-model"))
        posts=[p for p in Store(self.root).snapshot(r)["messages"] if p["sender"]==self.profile]
        self.assertEqual([p["model"] for p in posts],["recorded-model",""])

    def test_session_reuse_across_groups_rolls_back(self) -> None:
        self.room("A","First")
        self.store.apply(self.take(),self.result("owned","model-a",[]))
        b=self.room("B","Second")
        with self.assertRaisesRegex(RuntimeError,"会话"):
            self.store.apply(self.take(),self.result("owned","model-a",[]))
        self.assertFalse(any(p["sender"]==self.profile for p in self.store.snapshot(b)["messages"]))

    def test_offline_mode_blocks_model_process_before_launch(self) -> None:
        import asyncio
        import os
        from agents import native_turn, list_models
        with patch.dict(os.environ, {"WRENHALL_OFFLINE_TEST": "1"}), patch("asyncio.create_subprocess_exec") as spawn:
            with self.assertRaisesRegex(RuntimeError, "disabled"):
                asyncio.run(native_turn("codex", "", "", "hello", self.root, lambda _: None))
            self.assertEqual(asyncio.run(list_models("codex", self.root)), [])
            spawn.assert_not_called()

    def test_retry_keeps_manual_queue_pause(self) -> None:
        room = self.room("Paused review", "Review the document")
        job = self.take()
        with self.store.connect(True) as db:
            db.execute("UPDATE jobs SET status='failed' WHERE id=?", (job["id"],))
            db.execute("DELETE FROM provider_slots WHERE ticket=?", (job["slot"],))
        self.store.mutate(room, "pause", {"paused": True})
        self.store.mutate(room, "retry", {"job": job["id"]})
        self.assertIsNone(self.store.claim())
        self.store.mutate(room, "pause", {"paused": False})
        self.assertEqual(self.take()["id"], job["id"])

    def test_avatar_collections_accept_all_27_and_reject_unknown_identifiers(self) -> None:
        from workroom import avatar
        for style in ("portrait", "anime", "story", "woodland", "pixel", "ghibli", "cel", "conan"):
            for index in range(1, 28):
                identifier = f"{style}:{index:02d}"
                self.assertEqual(avatar(identifier), identifier)
            with self.assertRaises(ValueError):
                avatar(f"{style}:28")
        room = self.room("Avatar choices")
        self.store.mutate(room, "members", {"agent": self.profile, "avatar": "conan:27"})
        self.store.set_human({"name":"Sam","avatar":"conan:09"})
        snapshot = self.store.snapshot(room)
        self.assertEqual(snapshot["members"][0]["avatar"], "conan:27")
        self.assertEqual(snapshot["human"]["avatar"], "conan:09")

    def test_pause_retry_reassign_and_human_acceptance(self) -> None:
        r=self.room("Planning","Draft")
        self.store.mutate(r,"pause",{"paused":True})
        self.assertIsNone(self.store.claim())
        task=self.store.snapshot(r)["tasks"][0]
        self.store.mutate(r,"reassign",{"task":task["id"],"to":self.reviewer})
        self.assertTrue(self.store.snapshot(r)["messages"][-1]["body"].startswith("Please take over"))
        self.store.mutate(r,"pause",{"paused":False})
        job=self.take()
        self.assertEqual(job["agent"],self.reviewer)
        restarted=Store(self.root)
        self.assertEqual(restarted.snapshot(r)["jobs"][-1]["status"],"failed")
        restarted.mutate(r,"retry",{"job":job["id"]})
        restarted.apply(restarted.claim(),self.result("resumed","model-b",[{"type":"finish","body":"Ready","files":[]}]))
        self.assertEqual(restarted.snapshot(r)["tasks"][0]["status"],"review")
        restarted.mutate(r,"accept",{"task":task["id"]})
        self.assertEqual(restarted.snapshot(r)["tasks"][0]["status"],"done")

    def test_disband_blocks_late_results_and_mutations(self) -> None:
        a=self.room("Archive","First")
        job=self.take()
        self.store.mutate(a,"message",{"to":self.profile,"body":"Second"})
        self.store.mutate(a,"disband",{})
        before=self.store.snapshot(a)
        self.store.apply(job,self.result("late","model-a",[]))
        after=self.store.snapshot(a)
        self.assertEqual(before["messages"],after["messages"])
        self.assertTrue(all(j["status"]=="cancelled" for j in after["jobs"]))
        with self.assertRaises(ValueError):
            self.store.mutate(a,"directory",{"cwd":str(self.root)})

    def test_context_uses_only_selected_shared_folder_and_history(self) -> None:
        first,second=self.room("First"),self.room("Second")
        self.store.mutate(first,"files",{"name":"private.txt","content":"ONLY_GROUP_ONE"})
        self.store.mutate(second,"message",{"to":self.profile,"body":"Work here"})
        job=self.take()
        _,cwd,prompt=self.store.context(job)
        self.assertIn("Work here",prompt)
        self.assertNotIn("ONLY_GROUP_ONE",prompt)
        self.assertNotEqual(cwd,Path(self.store.snapshot(first)["room"]["cwd"]))
        with self.assertRaisesRegex(ValueError,"原目录"):
            self.store.mutate(second,"directory",{"cwd":str(self.root)})

    def test_no_early_parent_submission(self) -> None:
        room=self.room("Parent","Start")
        action={"type":"assign","to":self.reviewer,"title":"Check","body":"Verify"}
        early={"type":"finish","body":"Ready","files":[]}
        job=self.take()
        with self.assertRaisesRegex(ValueError,"子任务"):
            self.store.apply(job,self.result("s","m",[action,early]))
        self.assertEqual(len(self.store.snapshot(room)["tasks"]),1)
        self.store.apply(job,self.result("s","m",[action]))
        self.assertEqual(len(self.store.snapshot(room)["tasks"]),2)

    def test_chat_intent_then_one_tracked_task(self) -> None:
        room=self.room("Chat")
        self.store.mutate(room,"message",{"body":"How is everyone?"})
        self.store.apply(self.take(),self.result("chat","model-a",[],"Doing well"))
        self.assertEqual(self.store.snapshot(room)["tasks"],[])
        self.store.mutate(room,"message",{"body":"Please deliver a detailed weekly report."})
        job=self.take()
        create={"type":"create_task","to":self.reviewer,"title":"Weekly report","body":"Prepare report.md"}
        self.store.apply(job,self.result("chat","model-a",[create,create]))
        checkpoint=self.store.snapshot(room)
        self.assertEqual(len(checkpoint["tasks"]),1)
        self.assertEqual(checkpoint["tasks"][0]["source_message"],job["message"])
        self.assertEqual(checkpoint["tasks"][0]["owner"],self.reviewer)
        self.assertEqual([j["status"] for j in checkpoint["jobs"]],["done","done","queued"])
        self.store.apply(self.take(),self.result("reviewer","model-b",[{"type":"finish","body":"Ready","files":[],"notify_user":True}]))
        snapshot=self.store.snapshot(room)
        self.assertEqual(snapshot["tasks"][0]["status"],"review")
        self.assertEqual(snapshot["messages"][-1]["kind"],"mention_notice")
        self.assertEqual(snapshot["alerts"][0]["id"],snapshot["messages"][-1]["reply"])

    def test_mentions_route_once_and_notifications_stay_in_the_origin(self) -> None:
        a,b=self.room("A"),self.room("B")
        self.store.set_human({"name":"Nova","avatar":"anime:08"})
        self.store.mutate(a,"message",{"body":"@Checker @Checker @Writer what do you think?"})
        state=self.store.snapshot(a)
        self.assertEqual([j["agent"] for j in state["jobs"]],[self.reviewer,self.profile])
        self.assertEqual(len(state["messages"]),1)
        self.assertEqual(state["messages"][0]["author_name"],"Nova")
        self.store.apply(self.take(),self.result("checker","m",[{"type":"mention","to":self.profile,"body":"Please comment."}]))
        self.store.apply(self.take(),self.result("writer","m",[]))
        self.store.apply(self.take(),self.result("writer","m",[],"@Nova Here are our notes."))
        state=self.store.snapshot(a)
        self.assertEqual(state["tasks"],[])
        note=state["alerts"][0]
        self.assertEqual(note["room"],a)
        self.assertFalse(self.store.snapshot(b)["messages"])
        with self.assertRaises(ValueError):self.store.mark_read(b,note["id"])
        self.store.mark_read(a,note["id"]);self.store.mark_read(a,note["id"])
        reopened=Store(self.root)
        self.assertEqual(reopened.snapshot(overview=True)["alerts"],[])
        self.assertEqual(reopened.snapshot(overview=True)["human"],{"name":"Nova","avatar":"anime:08"})

    def test_malformed_replies_cannot_resume_another_groups_session(self) -> None:
        self.store.set_provider_limits({"codex":2})
        a,b=self.room("A","First"),self.room("B","Second")
        first,second=self.take(),self.take()
        bad=Result("invalid JSON","one-session","model-a")
        with self.assertRaises(ValueError):self.store.apply(first,bad)
        with self.assertRaisesRegex(RuntimeError,"其他群"):self.store.apply(second,bad)
        self.store.mutate(a,"disband",{})
        self.store.apply(first,bad)
        self.assertFalse(self.store.reserve_session(first,bad.session))
        self.assertEqual(len(self.store.snapshot(b)["messages"]),1)

    def test_network_retry_restores_dispatch_budget_and_board(self) -> None:
        room=self.room("Reconnect","First")
        with self.store.connect(True) as c:c.execute("UPDATE rooms SET budget=1 WHERE id=?",(room,))
        async def disconnect(*args:object)->Result:
            self.store.stop.set()
            raise RuntimeError("connection reset")
        with patch("workroom.native_turn",disconnect):self.store.work()
        state=self.store.snapshot(room)
        self.assertEqual((state["jobs"][0]["status"],state["room"]["budget"],state["tasks"][0]["status"]),("queued",1,"todo"))
        self.store.stop.clear()
        self.assertIsNotNone(self.store.claim())

    def test_default_human_mention_and_names_shared_with_member(self) -> None:
        room=self.room("Names")
        with self.store.connect() as c:
            self.assertEqual(self.store.mentioned(c,room,self.profile,"@你 / @You"),["user"])
        self.store.set_human({"name":"Checker","avatar":""})
        with self.store.connect() as c:
            self.assertEqual(self.store.mentioned(c,room,"user","@Checker Hello"),[self.reviewer])
            self.assertEqual(self.store.mentioned(c,room,self.reviewer,"@Checker Hello"),["user"])

    def test_member_activity_follows_this_groups_jobs_and_tasks(self) -> None:
        room,other=self.room("Live"),self.room("Independent")
        def status(r:int,actor:str)->dict:
            return next(m["activity"] for m in self.store.snapshot(r)["members"] if m["agent"]==actor)
        self.assertEqual(status(room,self.profile),{"state":"idle"})
        self.store.mutate(room,"tasks",{"title":"Summarize","to":self.profile,"body":"Summarize the figures"})
        task=self.store.snapshot(room)["tasks"][0]["id"]
        self.assertEqual(status(room,self.profile),{"state":"queued","task":task})
        self.store.mutate(room,"pause",{"paused":True})
        self.assertEqual(status(room,self.profile)["state"],"paused")
        self.store.mutate(room,"pause",{"paused":False})
        job=self.take()
        self.assertEqual(status(room,self.profile)["state"],"running")
        self.assertEqual(status(other,self.profile)["state"],"idle")

        self.store.apply(job,self.result("writer","m",[{"type":"ask","to":self.reviewer,"body":"Which total?"}]))
        self.assertEqual(status(room,self.profile),{"state":"waiting","task":task})
        self.assertEqual(status(room,self.reviewer)["state"],"queued")
        self.store.apply(self.take(),self.result("reviewer","m",[{"type":"reply","body":"The final row."}]))
        self.store.apply(self.take(),self.result("writer","m",[{"type":"finish","body":"Ready","files":[]}]))
        self.assertEqual(status(room,self.profile),{"state":"review","task":task})
        self.store.mutate(room,"accept",{"task":task})
        self.assertEqual(status(room,self.profile)["state"],"idle")
        self.store.mutate(room,"disband",{})
        self.assertEqual(status(room,self.profile)["state"],"closed")
        self.assertEqual(status(other,self.profile)["state"],"idle")

    def test_edited_configuration_can_join_the_same_group(self) -> None:
        room=self.room("Planning")
        new=self.store.profile({"id":self.profile,"provider":"claude","model":"updated"})
        self.assertNotEqual(new,self.profile)
        self.store.mutate(room,"invite",self.identity(new,"Rowan"))
        former=self.store.profile({"provider":"codex","model":"model-a"})
        with self.assertRaisesRegex(ValueError,"已加入"):self.store.mutate(room,"invite",self.identity(former,"Duplicate"))
        members=self.store.snapshot(room)["members"]
        self.assertEqual([(m["name"],m["model"]) for m in members],[("Writer","model-a"),("Checker","model-b"),("Rowan","updated")])

    def test_stop_running_task_scopes_signal_and_rejects_late_output(self) -> None:
        self.store.set_provider_limits({"codex":3})
        room=self.room("Stop","Make a draft")
        other=self.room("Separate","Work independently")
        self.store.mutate(room,"files",{"name":"saved.md","content":"keep"})
        running=self.take()
        self.store.mutate(room,"tasks",{"title":"Next","body":"Independent job","to":self.reviewer})
        with self.assertRaises(ValueError):self.store.mutate(other,"stop",{"task":running["task"]})
        with self.assertRaises(ValueError):self.store.mutate(other,"stop",{"job":running["id"]})
        self.store.mutate(room,"stop",{"task":running["task"]})
        self.assertTrue(self.store.aborts[running["id"]].is_set())
        stopped=self.store.snapshot(room)
        self.assertEqual([t["status"] for t in stopped["tasks"]],["cancelled","todo"])
        self.assertEqual([j["status"] for j in stopped["jobs"]],["stopping","queued"])
        self.assertEqual(stopped["members"][0]["activity"]["state"],"stopping")
        self.store.apply(running,self.result("late","m",[{"type":"file","name":"late.md","content":"discard"}]))
        self.store.mutate(room,"stop",{"task":running["task"]})
        self.assertEqual(stopped["messages"],self.store.snapshot(room)["messages"])
        self.assertEqual([f["name"] for f in self.store.snapshot(room)["files"]],["saved.md"])
        self.assertEqual(self.take()["room"],other)
        independent=self.take()
        self.assertEqual((independent["room"],independent["agent"]),(room,self.reviewer))
        self.store.apply(independent,self.result("independent","m",[]))
        self.assertIsNone(self.store.claim())
        restarted=Store(self.root)
        self.assertEqual(restarted.snapshot(room)["jobs"][0]["status"],"cancelled")
        self.assertIsNone(restarted.claim())

    def test_queued_reply_stop_is_idempotent_and_preserves_other_recipient(self) -> None:
        room=self.room("Conversation")
        self.store.mutate(room,"message",{"body":"@Writer @Checker Hello!"})
        first,second=self.store.snapshot(room)["jobs"]
        self.store.mutate(room,"stop",{"job":first["id"]})
        self.store.mutate(room,"stop",{"job":first["id"]})
        snap=self.store.snapshot(room)
        self.assertEqual(snap["tasks"],[])
        self.assertEqual([j["status"] for j in snap["jobs"]],["cancelled","queued"])
        self.assertEqual(len([m for m in snap["messages"] if m["kind"]=="notice"]),1)
        self.assertEqual(self.take()["id"],second["id"])

    def test_stopping_one_reply_to_an_agent_preserves_the_other_delivery(self) -> None:
        room = self.room("Team")
        third = self.store.profile({"provider":"codex", "model":"coordinator"})
        self.store.mutate(room, "invite", self.identity(third, "Morgan"))
        with self.store.connect(True) as c:
            self.store.msg(c, room, None, third, self.profile, "mention", "Please check this",
                           mentions=[self.profile, self.reviewer])
        running = self.take()
        self.store.mutate(room, "stop", {"job":running["id"], "cancel_pending_replies":True})
        self.assertEqual([j["status"] for j in self.store.snapshot(room)["jobs"]], ["stopping", "queued"])

    def test_interruption_is_signalled_only_when_the_whole_stop_commits(self) -> None:
        room = self.room("Conversation")
        self.store.mutate(room, "message", {"body":"@Writer @Checker Hello"})
        running = self.take()
        event = self.store.aborts[running["id"]]
        original_msg = self.store.msg

        def fail_queue_notice(*args, **kwargs):
            if kwargs.get("reply") == running["message"]:
                raise OSError("Could not persist the stop notice")
            return original_msg(*args, **kwargs)

        with patch.object(self.store, "msg", side_effect=fail_queue_notice), self.assertRaises(OSError):
            self.store.mutate(room, "stop", {"job":running["id"]})
        state = self.store.snapshot(room)
        self.assertFalse(event.is_set())
        self.assertEqual([j["status"] for j in state["jobs"]], ["running", "queued"])
        self.assertFalse(any(m["kind"] == "notice" for m in state["messages"]))
        self.store.mutate(room, "stop", {"job":running["id"]})
        self.assertTrue(event.is_set())

    def test_cancelled_subtask_does_not_block_or_reactivate_parent(self) -> None:
        room=self.room("Project","Start")
        parent=self.take()
        self.store.apply(parent,self.result("lead","m",[{"type":"assign","to":self.reviewer,"title":"Optional check","body":"Check"}]))
        child=self.store.snapshot(room)["tasks"][1]["id"]
        self.store.mutate(room,"stop",{"task":child})
        self.assertEqual(self.store.snapshot(room)["jobs"][1]["status"],"cancelled")
        self.store.apply(self.take(),self.result("lead","m",[{"type":"finish","body":"Completed remaining scope","files":[]}]))
        self.assertEqual([t["status"] for t in self.store.snapshot(room)["tasks"]],["review","cancelled"])
        self.store.mutate(room,"message",{"task":child,"to":self.reviewer,"body":"Historical note"})
        with self.assertRaises(ValueError):self.store.mutate(room,"reassign",{"task":child,"to":self.profile})
        self.assertIsNone(self.store.claim())
        room=self.room("Parent stopped","Start")
        parent=self.take()
        self.store.apply(parent,self.result("lead-2","m",[{"type":"assign","to":self.reviewer,"title":"Independent file","body":"Write"}]))
        self.store.mutate(room,"stop",{"task":parent["task"]})
        self.store.apply(self.take(),self.result("child-2","m",[{"type":"finish","body":"Ready","files":[]}]))
        self.assertEqual([t["status"] for t in self.store.snapshot(room)["tasks"]],["cancelled","review"])
        self.assertIsNone(self.store.claim())

    def test_interrupt_reaps_an_independent_cli_process_group(self) -> None:
        async def check() -> None:
            child="import signal,time; signal.signal(signal.SIGTERM,signal.SIG_IGN); print('ready',flush=True); time.sleep(60)"
            wrapper="import subprocess,sys,time; subprocess.Popen([sys.executable,'-c',sys.argv[1]]); time.sleep(60)"
            proc=await asyncio.create_subprocess_exec(sys.executable,"-c",wrapper,child,start_new_session=True,
                stdin=asyncio.subprocess.PIPE,stdout=asyncio.subprocess.PIPE,stderr=asyncio.subprocess.PIPE)
            io=Transport(proc,"codex",lambda _:None)
            try:
                self.assertEqual(await asyncio.wait_for(proc.stdout.readline(),5),b"ready\n")
                await asyncio.wait_for(io.close(interrupt=True),6)
                for _ in range(50):
                    try:os.killpg(proc.pid,0)
                    except ProcessLookupError:return
                    await asyncio.sleep(.02)
                self.fail("a child survived interruption")
            finally:
                try:os.killpg(proc.pid,signal.SIGKILL)
                except ProcessLookupError:pass
        asyncio.run(check())

    def test_prompt_assistant_follows_configuration_and_restart(self) -> None:
        self.room("Existing")
        self.assertIsNone(self.store.snapshot(overview=True)["promptProfile"])
        with self.assertRaises(ValueError):self.store.set_prompt_profile("missing")
        self.store.set_prompt_profile(self.profile)
        changed=self.store.profile({"id":self.profile,"provider":"codex","model":"new-model"})
        self.assertNotEqual(changed,self.profile)
        reopened=Store(self.root)
        self.assertEqual(reopened.snapshot(overview=True)["promptProfile"],changed)
        reopened.remove_profile(changed)
        self.assertIsNone(reopened.snapshot(overview=True)["promptProfile"])
        self.assertEqual(reopened.snapshot()["members"][0]["model"],"model-a")

    def test_role_draft_isolated_and_does_not_create_room_activity(self) -> None:
        room=self.room("Private room","Unrelated project secret")
        before=self.store.snapshot(room)
        request={"title":"Reviewer","draft":"Preserve this instruction","language":"en"}
        with self.assertRaisesRegex(ValueError,"选择提示词助手"):
            asyncio.run(self.store.role_prompt(request,lambda:False))
        self.store.set_prompt_profile(self.reviewer)
        directories=[]
        async def generate(provider,model,session,prompt,cwd,progress,cancel):
            self.assertEqual((provider,model,session),("codex","model-b",""))
            self.assertIn("Preserve this instruction",prompt);self.assertIn("Reviewer",prompt)
            self.assertNotIn("Unrelated project secret",prompt)
            self.assertNotIn("Private room",prompt)
            self.assertEqual(list(cwd.iterdir()),[]);directories.append(cwd)
            return Result("  Check the numbers.  ","unused","model-b")
        with patch("workroom.native_turn",side_effect=generate):
            for _ in range(2):self.assertEqual(asyncio.run(self.store.role_prompt(request,lambda:False)),"Check the numbers.")
        self.assertNotEqual(*directories);self.assertTrue(all(not path.exists() for path in directories))
        after=self.store.snapshot(room)
        for key in ("messages","jobs","tasks","members","files"):self.assertEqual(before[key],after[key])

    def test_role_draft_disconnect_or_shutdown_interrupts(self) -> None:
        self.store.set_prompt_profile(self.profile)
        async def waiting(provider,model,session,prompt,cwd,progress,cancel):
            for _ in range(50):
                if cancel.is_set():raise asyncio.CancelledError()
                await asyncio.sleep(.01)
            self.fail("prompt CLI was not interrupted")
        with patch("workroom.native_turn",side_effect=waiting):
            with self.assertRaises(asyncio.CancelledError):asyncio.run(self.store.role_prompt({"title":"Reviewer"},lambda:True))
            self.store.stop.set()
            with self.assertRaises(asyncio.CancelledError):asyncio.run(self.store.role_prompt({"title":"Reviewer"},lambda:False))

    def test_snapshot_validators_track_changes_scope_and_scan(self) -> None:
        room=self.room("Scope A");other=self.room("Scope B")
        tag=lambda:self.store.state_tag(room,False,80)
        first=tag();self.store.snapshot(room,recent=80);self.assertEqual(tag(),first)
        with self.store.connect(True):pass
        self.assertEqual(tag(),first)
        self.assertNotEqual(first,self.store.state_tag(other,False,80))
        self.assertNotEqual(first,self.store.state_tag(room,True,80))
        self.assertNotEqual(first,self.store.state_tag(room,False,40))
        self.store.mutate(room,"message",{"body":"a note","post_only":True});self.assertNotEqual(first,tag())
        second=tag()
        with patch("workroom.discover",return_value=[{"agent":"codex","version":"1.2"}]):
            self.store.scan();self.assertNotEqual(second,tag());third=tag();self.store.scan();self.assertEqual(third,tag())

    def test_recent_history_paging_mentions_quotes_and_task_source(self) -> None:
        room=self.room("Large","Original assignment");other=self.room("Other")
        with self.store.connect(True) as c:
            question=self.store.msg(c,room,None,self.profile,self.reviewer,"ask","Original question",wake=False)
            for i in range(180):self.store.msg(c,room,None,"user","","talk",f"Line {i}",wake=False)
            foreign=self.store.msg(c,other,None,"user","","talk","Private",wake=False)
            reply=self.store.msg(c,room,None,self.reviewer,self.profile,"reply","Answer",reply=question,wake=False)
        state=self.store.snapshot(room,recent=80)
        self.assertEqual(len(state["messages"]),80);self.assertEqual(state["tasks"][0]["assignment"],"Original assignment")
        self.assertEqual((state["messages"][-1]["question_body"],state["messages"][-1]["id"]),("Original question",reply))
        posts=state["messages"]
        with self.store.connect() as c:
            page=self.store.message_page(c,room,80,posts[0]["id"])
            self.assertEqual(len(page["messages"]),80);self.assertEqual(page["messages"][-1]["id"],state["previousMessage"])
            older=self.store.message_page(c,room,80,page["messages"][0]["id"])
            self.assertIsNone(older["previousMessage"])
            all_ids=[p["id"] for p in older["messages"]+page["messages"]+posts]
            self.assertEqual(all_ids,[p["id"] for p in self.store.snapshot(room)["messages"]]);self.assertNotIn(foreign,all_ids)
            jump=self.store.message_page(c,room,80,around=question)
            self.assertIn(question,[p["id"] for p in jump["messages"]]);self.assertEqual(len(jump["messages"]),80)
            later=self.store.message_page(c,room,80,after=jump["messages"][-1]["id"])
            self.assertEqual(jump["nextMessage"],later["messages"][0]["id"])
            with self.assertRaises(ValueError):self.store.message_page(c,room,80,around=foreign)
            with self.assertRaises(ValueError):self.store.message_page(c,room,999)

    def test_calendar_dots_match_visible_days_in_each_group(self) -> None:
        room, other = self.room("Calendar"), self.room("Other calendar")
        # Unequal day lengths represent a daylight-saving transition.
        starts = [0, 86400, 169200, 255600, 342000, 428400]
        with self.store.connect(True) as c:
            def post(team: int, stamp: float, kind: str = "talk", reply: int | None = None) -> int:
                row = self.store.msg(c, team, None, self.profile, "", kind, "sample", reply=reply, wake=False)
                c.execute("UPDATE messages SET created=? WHERE id=?", (stamp, row))
                return row
            question = post(room, -1)
            post(room, starts[0])
            post(room, starts[1], reply=question)
            post(room, starts[3] - 0.25)
            post(room, starts[4], "ask", question)
            post(room, starts[-1])
            post(other, starts[3])
        for full in (True, False):
            indexed = set(self.store.calendar_days(room, starts, full)["days"])
            expected = {a for a, b in zip(starts, starts[1:]) if self.store.dated_messages(room, a, b, full=full)["messages"]}
            self.assertEqual(indexed, expected)
            self.assertEqual(indexed, {0, 169200, 342000} | ({86400} if full else set()))
        self.assertEqual(self.store.calendar_days(other, starts)["days"], [255600])
        self.assertEqual(self.store.calendar_days(self.room("Empty calendar"), starts)["days"], [])
        for invalid in ([], [0], [1, 1], [2, 1], [0, 200000], list(range(33))):
            with self.assertRaises(ValueError):
                self.store.calendar_days(room, invalid)
        with self.assertRaises(ValueError):
            self.store.calendar_days(999999, starts)

    def test_dated_history_is_room_scoped_and_pages_a_stable_time_range(self) -> None:
        room, other = self.room("Calendar"), self.room("Private")
        with self.store.connect(True) as c:
            def note(team: int, stamp: float) -> int:
                post = self.store.msg(c, team, None, "user", "", "talk", "note", wake=False)
                c.execute("UPDATE messages SET created=? WHERE id=?", (stamp, post))
                return post
            note(room, 99.95)
            expected = [note(room, 100) for _ in range(63)]
            latest = note(room, 199.99)
            earliest = note(room, 100.01)
            note(room, 200)
            foreign = note(other, 150)
        page = self.store.dated_messages(room, 100, 200)
        self.assertTrue(page["hasMore"])
        self.assertEqual((page["firstCreated"], page["lastCreated"]), (99.95, 200))
        with self.store.connect(True) as c:
            inserted = self.store.msg(c, room, None, "user", "", "talk", "backdated", wake=False)
            c.execute("UPDATE messages SET created=100 WHERE id=?", (inserted,))
        cursor = page["messages"][-1]["id"]
        rest = self.store.dated_messages(room, 100, 200, cursor, page["anchor"])
        self.assertFalse(rest["hasMore"])
        self.assertEqual([p["id"] for p in page["messages"]+rest["messages"]],
                         [latest, earliest] + list(reversed(expected)))
        self.assertEqual(self.store.dated_messages(room, 201, 202)["messages"], [])
        with self.assertRaises(ValueError):
            self.store.dated_messages(room, 100, 200, foreign, page["anchor"])
        with self.assertRaises(ValueError):
            self.store.dated_messages(room, 200, 100)
        empty = self.store.dated_messages(self.room("Empty"), 0, 200)
        self.assertIsNone(empty["firstCreated"])
        self.assertFalse(empty["hasMore"])

    def test_literal_search_scopes_hidden_posts_and_stable_pages(self) -> None:
        a=self.room("Search A");b=self.room("Search B")
        with self.store.connect(True) as c:
            root=self.store.msg(c,a,None,"user","","talk","root",wake=False)
            hidden=self.store.msg(c,a,None,self.profile,"","talk","same-needle",reply=root,wake=False)
            visible=self.store.msg(c,a,None,self.profile,"","ask","same-needle",reply=root,wake=False)
            for i in range(202):self.store.msg(c,a,None,"user","","talk",f"Case + 中文 50%_{i}",wake=False)
            self.store.msg(c,b,None,"user","","talk","Case + 中文 50%_private",wake=False)
            self.assertTrue(next(x for x in self.store.message_page(c,a,80,around=hidden)["messages"] if x["id"]==hidden)["superseded"])
        self.assertEqual(self.store.search_messages(a,"same-needle",False)["ids"],[visible])
        self.assertEqual(self.store.search_messages(a,"same-needle",True)["ids"],[visible,hidden])
        key="case + 中文 50%_"; page=self.store.search_messages(a,key,False)
        with self.store.connect(True) as c:self.store.msg(c,a,None,"user","","talk",key+"new",wake=False)
        other=self.store.search_messages(a,key,False,100,page["anchor"]);last=self.store.search_messages(a,key,False,200,page["anchor"])
        self.assertEqual(page["total"],202);self.assertEqual(len(page["ids"]),100)
        self.assertEqual(len(set(page["ids"]+other["ids"]+last["ids"])),202)
        self.assertEqual(self.store.search_messages(b,key,False)["total"],1)
        self.assertEqual(self.store.search_messages(a,"private",False)["ids"],[])
        self.assertEqual(self.store.search_messages(a,key,False)["total"],203)

    def test_idle_worker_skips_exhausted_rooms_and_wakes_for_new_work(self) -> None:
        first=self.room("Exhausted","First job");second=self.room("Next","Other job")
        with self.store.connect(True) as c:c.execute("UPDATE rooms SET budget=0 WHERE id=?",(first,))
        finished=threading.Event()
        async def reply(provider,model,session,prompt,cwd,progress,cancel):
            finished.set();return self.result("budget-test-session",model,[])
        with patch("workroom.native_turn",side_effect=reply):
            worker=threading.Thread(target=self.store.work);worker.start()
            try:self.assertTrue(finished.wait(2),"idle worker failed to advance")
            finally:self.store.stop.set();self.store.wake_workers();worker.join(3)
        self.assertFalse(worker.is_alive());self.assertEqual(self.store.snapshot(first)["room"]["paused"],1)
        self.assertEqual(self.store.snapshot(second)["jobs"][0]["status"],"done")

    def test_explicit_older_attachment_survives_catalog_window_and_missing_files(self) -> None:
        room=self.room("Files")
        with self.store.connect(True) as c:
            original=self.store.add_file(c,room,None,"user","old.txt","explicit version from the start")
            for i in range(45):last=self.store.add_file(c,room,None,"user",f"later-{i}.txt",f"version {i}")
            self.store.msg(c,room,None,"user",self.profile,"message","Read the older file",[original])
            item=self.store.one(c,"SELECT * FROM files WHERE id=?",last)
        self.store.file_path(item).unlink()
        job=self.take();_,_,prompt=self.store.context(job)
        self.assertIn("explicit version from the start",prompt);self.assertIn('"unavailable": true',prompt)
        seen=self.store.snapshot(room)["jobs"][0]["seen"]
        self.assertIn(original,seen);self.assertNotIn(last,seen)

    def test_group_directory_is_absolute_and_unaddressed_note_stays_quiet(self) -> None:
        with self.assertRaisesRegex(ValueError,"绝对目录"):
            self.store.create({"title":"Relative","cwd":".","members":[self.identity(self.profile,"Writer")]})
        room=self.room("Notes")
        self.store.mutate(room,"message",{"body":"Send tomorrow's notes to contact@Writer.example", "post_only":True})
        state=self.store.snapshot(room)
        self.assertEqual(state["messages"][0]["mentions"],[]);self.assertFalse(state["jobs"]);self.assertFalse(state["tasks"])

    def test_mentions_only_dispatches_each_named_member_once_even_with_one_slot(self) -> None:
        room=self.room("Notes")
        other=self.room("Other")
        self.store.mutate(room,"message",{"body":"＠Writer@Checker，@Writer 请各说一句", "post_only":True})
        state=self.store.snapshot(room)
        post,=state["messages"]
        self.assertEqual(post["mentions"],[self.profile,self.reviewer])
        self.assertEqual([j["agent"] for j in state["jobs"]],[self.profile,self.reviewer])
        for i,actor in enumerate(post["mentions"]):
            job=self.take()
            self.assertEqual((job["agent"],job["message"]),(actor,post["id"]))
            self.assertIsNone(self.store.claim())
            _,_,prompt=self.store.context(job)
            context=json.loads(prompt.split("工作上下文\n",1)[1])
            self.assertEqual(context["incoming"]["mentions"],post["mentions"])
            self.store.apply(job,self.result(f"session-{i}","model",[],f"Reply {i}"))
        state=self.store.snapshot(room)
        self.assertEqual([m["reply"] for m in state["messages"][1:]],[post["id"],post["id"]])
        self.assertEqual([j["status"] for j in state["jobs"]],["done","done"])
        self.assertEqual(state["tasks"],[])
        self.assertFalse(self.store.snapshot(other)["jobs"])

    def test_multiple_recipients_can_propose_the_same_tracked_deliverable(self) -> None:
        room=self.room("Project")
        self.store.set_provider_limits({"codex":2})
        self.store.mutate(room,"message",{"to":self.profile,"body":"@Checker Please prepare the report together."})
        lead,peer=self.take(),self.take()
        create={"type":"create_task","to":self.profile,"title":"Report","body":"Write report.md"}
        for job in [peer,lead]:
            self.store.apply(job,self.result(job["agent"],"model",[create]))
        state=self.store.snapshot(room)
        card,=state["tasks"]
        self.assertEqual((card["owner"],card["source_message"]),(self.profile,lead["message"]))
        self.assertEqual([j["status"] for j in state["jobs"]],["done","done","queued"])

if __name__=="__main__":
    unittest.main()
