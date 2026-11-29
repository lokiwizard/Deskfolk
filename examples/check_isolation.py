"""Exercise native session resumption, scoped assets and disbanding on a disposable database."""
from __future__ import annotations

import argparse
import base64
import json
import os
import secrets
import signal
import sqlite3
import struct
import subprocess
import tempfile
import time
import urllib.error
import urllib.request
import zlib
from concurrent.futures import ThreadPoolExecutor
from collections.abc import Callable
from pathlib import Path

def native_groups(service: int) -> set[int]:
    table=subprocess.check_output(["ps","-axo","pid=,ppid=,pgid="],text=True)
    processes=[tuple(map(int,line.split())) for line in table.splitlines() if line.strip()]
    descendants={service}
    while True:
        found={pid for pid,parent,_ in processes if parent in descendants}-descendants
        if not found:break
        descendants.update(found)
    return {group for pid,_,group in processes if pid in descendants and group in descendants and group!=service}


def check_interrupts(service: int, api: Callable, call: Callable, state: Callable, witness: int, codex: str) -> None:
    def until(check: Callable, seconds: float = 90):
        end=time.monotonic()+seconds
        while time.monotonic()<end:
            result=check()
            if result:return result
            time.sleep(.08)
        raise TimeoutError("Timed out waiting for "+check.__name__)

    def active(room: int) -> dict | None:
        jobs=state(room)["jobs"]
        for job in jobs:
            if job["status"]=="failed":raise RuntimeError(job["detail"])
        return next((j for j in jobs if j["status"]=="running" and j["detail"] in ("已开始处理","正在使用本机工具")),None)

    def group_exited(group: int) -> bool:
        try:os.killpg(group,0)
        except ProcessLookupError:return True
        return False

    providers=["codex","claude","antigravity"]
    results={}
    for index,provider in enumerate(providers):
        profile=codex if provider=="codex" else api("/api/profiles",{"provider":provider,"model":""})["profile"]
        partner=api("/api/profiles",{"provider":"claude" if provider=="codex" else "codex","model":""})["profile"]
        room=api("/api/rooms",{"title":"Interrupt "+provider,"members":[
            {"profile":profile,"name":"Editor","avatar":"portrait:01","role_title":"Editor","role_prompt":"Write requested documents."},
            {"profile":partner,"name":"Checker","avatar":"anime:02","role_title":"Checker","role_prompt":"Handle independent checks."}]})["room"]
        call(room,"files",{"name":"kept.md","content":"Already delivered."})
        before=native_groups(service)
        call(room,"tasks",{"title":"Draft manual","body":"编写六个章节的内部会议主持手册，逐章说明场景、主持问题和示例，生成 manual.md。","to":profile})
        job=until(lambda:active(room))
        groups=native_groups(service)-before
        assert groups, f"{provider} did not start a local process group"
        call(room,"tasks",{"title":"Discard in queue","body":"A cancelled checklist","to":profile})
        queued=state(room)["tasks"][-1]
        call(room,"stop",{"task":queued["id"]})
        if index==0:
            call(room,"tasks",{"title":"Independent check","body":"交付一行 confirmed 的 next.md，并完成这张卡。","to":partner})
            call(witness,"message",{"to":codex,"body":"请直接回答：彩虹有几种颜色？一句话即可。"})
        call(witness,"stop",{"job":job["id"]},400)
        start=time.monotonic()
        call(room,"stop",{"task":job["task"]})
        call(room,"stop",{"task":job["task"]})
        until(lambda:state(room)["jobs"][0]["status"]=="cancelled",10)
        until(lambda:all(group_exited(g) for g in groups),10)
        seconds=round(time.monotonic()-start,2)
        snapshot=state(room)
        assert snapshot["tasks"][0]["status"]==snapshot["tasks"][1]["status"]=="cancelled"
        assert snapshot["jobs"][1]["started"] is None
        assert not any(m["sender"]==profile and m["task"]==job["task"] for m in snapshot["messages"])
        assert [f["name"] for f in snapshot["files"] if f["task"] in (None,job["task"])]==["kept.md"]
        if index==0:
            until(lambda:any(t["title"]=="Independent check" and t["status"]=="review" for t in state(room)["tasks"]),150)
            assert any(f["name"]=="next.md" for f in state(room)["files"])
            until(lambda:any(m["sender"]==codex for m in state(witness)["messages"]),120)
        results[provider]={"process_groups_exited":len(groups),"stop_seconds":seconds}
    previous=len(state(witness)["jobs"])
    groups_before=native_groups(service)
    call(witness,"message",{"to":codex,"body":"我们闲聊一下。把你最喜欢的二十本书和阅读体验写在聊天里。"})
    turn=until(lambda:active(witness))
    groups=native_groups(service)-groups_before
    assert turn["task"] is None and groups
    call(witness,"stop",{"job":turn["id"]})
    until(lambda:state(witness)["jobs"][previous]["status"]=="cancelled" and all(group_exited(g) for g in groups),10)
    assert not state(witness)["tasks"]
    print(json.dumps({"native_interrupts":results,"queued_never_launched":True,"other_member_and_group_finished":True,
        "chat_stop_created_no_card":True,"existing_file_kept":True,"foreign_target_rejected":True},indent=2),flush=True)


def check_parallel_member(api:Callable,call:Callable,state:Callable,room:int,peer:int,actor:str,root:Path,project:Path)->None:
    def until(predicate:Callable,seconds:float=180)->dict:
        deadline=time.monotonic()+seconds
        while time.monotonic()<deadline:
            snapshot=state(room)
            if errors:=[j["detail"] for j in snapshot["jobs"] if j["status"]=="failed"]:raise RuntimeError(str(errors))
            if predicate(snapshot):return snapshot
            time.sleep(0.07)
        raise TimeoutError("Timed out waiting for parallel member work")
    marker=project/"human.txt";marker.write_text("external project")
    api("/api/preferences/provider-limits",{"codex":2})
    call(room,"pause",{"paused":True})
    tokens=[secrets.token_hex(8) for _ in range(3)]
    for index,token in enumerate(tokens):
        call(room,"tasks",{"to":actor,"title":f"登记 {index+1}","body":f"用 file 动作生成 receipt.txt，文件正文只写 {token}。然后用 finish 动作在本卡交付这个文件。"})
    call(room,"pause",{"paused":False})
    until(lambda s:s["members"][0]["active_count"]==2 and s["jobs"][2]["status"]=="queued")
    finished=until(lambda s:all(t["status"]=="review" for t in s["tasks"]))
    tasks=finished["tasks"];runs=finished["jobs"]
    assert len({j["session"] for j in runs})==3 and all(j["session"] for j in runs)
    overlap=min(runs[0]["ended"],runs[1]["ended"])-max(runs[0]["started"],runs[1]["started"])
    assert overlap>0 and runs[2]["started"]>=min(runs[0]["ended"],runs[1]["ended"])
    for task,token in zip(tasks,tokens):
        file=next(f for f in finished["files"] if f["task"]==task["id"])
        assert file["name"]=="receipt.txt" and Path(file["path"]).read_text().strip()==token
        assert any(m["task"]==task["id"] and m["kind"]=="deliver" and m["refs"]==[file["id"]] for m in finished["messages"])
    call(room,"pause",{"paused":True})
    for task,body in zip(tasks,("在聊天中详细写出二十种会议复核方法及适用场景。","直接在群里给我三条简短的会议复核建议。")):
        call(room,"message",{"task":task["id"],"to":actor,"body":body+" 只用 message 回复，不新增或交付任务。"})
    call(room,"pause",{"paused":False})
    dual=until(lambda s:all(j["status"]=="running" and j["detail"] in ("已开始处理","正在使用本机工具") for j in s["jobs"][-2:]))
    call(room,"stop",{"job":dual["jobs"][-2]["id"]})
    after=until(lambda s:[j["status"] for j in s["jobs"][-2:]]==["cancelled","done"])
    assert after["jobs"][-1]["session"]==runs[1]["session"]
    call(room,"delete",{},400)
    call(room,"message",{"to":actor,"body":"请在群里逐条讲解二十种常见工单分类与例子，无须建卡。"})
    until(lambda s:s["jobs"][-1]["status"]=="running" and s["jobs"][-1]["detail"] in ("已开始处理","正在使用本机工具"))
    call(room,"disband",{});call(room,"delete",{});call(room,"delete",{})
    assert not Path(finished["room"]["files_directory"]).exists()
    assert not (root/"rooms"/str(room)).exists() and marker.read_text()=="external project" and state(peer)["room"]["id"]==peer
    with sqlite3.connect(root/"workroom.sqlite3") as db:
        for table in ("members","messages","files","tasks","jobs","user_alerts","task_sessions","session_owners","pending_room_deletions"):
            assert db.execute(f"SELECT COUNT(*) FROM {table} WHERE room=?",(room,)).fetchone()[0]==0
    print(json.dumps({"same_member_limit":2,"peak_active":2,"two_task_overlap_seconds":round(overlap,2),"third_task_queued":True,
        "distinct_sessions":3,"same_filename_correct_versions":3,"stopped_one_other_resumed":True,"deleted_while_process_exited":True,"permanent_delete_scoped":True},indent=2),flush=True)


def main()->None:
    parser=argparse.ArgumentParser()
    parser.add_argument("--service",type=Path,required=True)
    parser.add_argument("--interrupt-only",action="store_true",help="Exercise process interruption on the three installed CLIs")
    parser.add_argument("--parallel-only",action="store_true",help="Verify simultaneous native sessions for a single member, cancellation and permanent deletion")
    parser.add_argument("--live", action="store_true", required=True, help="Allow these integration scenarios to use live model quota")
    args=parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="workroom-scope-") as tmp:
        directory=Path(tmp);endpoint=directory/"endpoint";token=secrets.token_hex(24)
        p=subprocess.Popen([str(args.service.resolve()),"--port","0","--data",str(directory/"store"),"--endpoint-file",str(endpoint),"--parent-pid",str(os.getpid())],env={**os.environ,"WORKROOM_TOKEN":token},stdout=subprocess.DEVNULL,start_new_session=True)
        try:
            for _ in range(160):
                if endpoint.is_file():break
                if p.poll() is not None:raise RuntimeError("安装版调度器启动失败")
                time.sleep(.125)
            url=endpoint.read_text()
            def api(path:str,data:dict|None=None,expected:int=200)->dict:
                request=urllib.request.Request(url+path,data=json.dumps(data).encode() if data is not None else None,headers={"Authorization":"Bearer "+token,"Content-Type":"application/json"})
                try:
                    with urllib.request.urlopen(request,timeout=30) as res:
                        if expected>=400:raise AssertionError("错误的跨群操作获准")
                        return json.load(res)
                except urllib.error.HTTPError as err:
                    if err.code!=expected:raise RuntimeError(f"{path}: {err.code} {err.read().decode()[:280]}") from err
                    return {}
            models=list(dict.fromkeys(m["id"] for m in api("/api/models/codex")["models"]))
            if len(models)<2:raise RuntimeError("切换模型的验证需要两个已安装 CLI 可用的 Codex 模型")
            realmodel,othermodel=models[:2]
            pid=api("/api/profiles",{"provider":"codex","model":realmodel})["profile"]
            shared=directory/"project";shared.mkdir()
            def create(label:str,icon:str,signature:str)->int:
                return api("/api/rooms",{"title":label,"cwd":str(shared),"members":[{"profile":pid,"name":label+"同事","avatar":"symbol:"+icon,
                    "role_title":label+"档案员","role_prompt":"你是本群档案员。有人询问你的角色签名时，原样回复 "+signature+"。"}]})["room"]
            api("/api/rooms",{"title":"缺少本群身份","members":[pid]},400)
            signature_a,signature_b=secrets.token_hex(9),secrets.token_hex(9)
            a,b=create("甲群","book",signature_a),create("乙群","leaf",signature_b)
            def call(r:int,op:str,data:dict,expected:int=200)->dict:return api(f"/api/rooms/{r}/{op}",data,expected)
            def state(r:int)->dict:return api(f"/api/state?room={r}")
            def wait(r:int,minjobs:int,running:bool=False)->dict:
                deadline=time.monotonic()+300
                while time.monotonic()<deadline:
                    st=state(r);jobs=st["jobs"]
                    failed=[j["detail"] for j in jobs if j["status"]=="failed"]
                    if failed:raise RuntimeError(str(failed))
                    if len(jobs)>=minjobs:
                        if running and any(j["status"]=="running" for j in jobs):return st
                        if not running and all(j["status"]=="done" for j in jobs):return st
                    time.sleep(.25)
                raise TimeoutError("等待本机 CLI 超时")
            if args.interrupt_only:
                check_interrupts(p.pid,api,call,state,b,pid)
                return
            if args.parallel_only:
                check_parallel_member(api,call,state,a,b,pid,directory/"store",shared)
                return
            markers={r:secrets.token_hex(12) for r in (a,b)}
            for r in (a,b):
                call(r,"files",{"name":"交接号.txt","content":markers[r]})
                call(r,"tasks",{"title":"登记本群编号","body":"请阅读本群交接号.txt，只回复已登记，不复述编号，不完成任务，等待后续发问。","to":pid})
            with ThreadPoolExecutor(max_workers=2) as ex: initial=list(ex.map(lambda r:wait(r,1),(a,b)))
            sessions=[s["members"][0]["session"] for s in initial]
            assert all(sessions) and sessions[0]!=sessions[1]
            for i,r in enumerate((a,b)):
                other=initial[1-i]
                api(f"/api/rooms/{r}/files/{other['files'][0]['id']}",expected=404)
                call(r,"message",{"task":other["tasks"][0]["id"],"to":pid,"body":"跨群任务引用"},400)
            def chunk(kind:bytes,body:bytes)->bytes:
                return struct.pack(">I",len(body))+kind+body+struct.pack(">I",zlib.crc32(kind+body))
            png=b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",1,1,8,6,0,0,0))+chunk(b"IDAT",zlib.compress(b"\0\x20\x66\xa0\xff"))+chunk(b"IEND",b"")
            photo="photo:"+base64.b64encode(png).decode()
            call(a,"members",{"agent":pid,"name":"甲群新名字","avatar":photo,"model":realmodel})
            assert state(a)["members"][0]["avatar"]==photo and state(b)["members"][0]["avatar"]=="symbol:leaf"
            assert state(b)["members"][0]["name"]=="乙群同事" and next(v for v in state(a)["profiles"] if v["id"]==pid)=={"id":pid,"provider":"codex","model":realmodel}
            invited=api("/api/profiles",{"provider":"claude","model":""})["profile"]
            call(b,"invite",{"profile":invited},400)
            call(b,"invite",{"profile":invited,"name":"乙群新同事","avatar":"symbol:pencil"},400)
            call(b,"invite",{"profile":invited,"name":"乙群新同事","avatar":"symbol:pencil","role_title":"助理","role_prompt":"整理归档材料。"})
            assert not any(m["name"]=="乙群新同事" for m in state(a)["members"])
            for r in (a,b):call(r,"message",{"to":pid,"body":"请报出本群保存的完整交接编号和你在本群的角色签名，两者都写到群消息，actions 为空。"})
            with ThreadPoolExecutor(max_workers=2) as ex: actual=list(ex.map(lambda r:wait(r,2),(a,b)))
            for i,r in enumerate((a,b)):
                st=actual[i]; other=(b,a)[i]
                talks=[m["body"] for m in st["messages"] if m["sender"]==pid and m["kind"]=="talk"]
                assert markers[r] in talks[-1] and markers[other] not in json.dumps(st["messages"],ensure_ascii=False)
                assert (signature_a,signature_b)[i] in talks[-1] and (signature_b,signature_a)[i] not in json.dumps(st["messages"],ensure_ascii=False)
                assert {j["session"] for j in st["jobs"]}=={sessions[i]}
            call(a,"message",{"to":pid,"body":"请在回复中逐条说明本群工单统计的索引设计。"})
            running=wait(a,3,True)
            assert next(m for m in running["members"] if m["agent"]==pid)["activity"]["state"]=="running"
            call(a,"message",{"to":pid,"body":"随后复核交接编号。"})
            call(a,"disband",{})
            shut=state(a); assert shut["room"]["closed"]==1 and [j["status"] for j in shut["jobs"][-2:]]==["cancelled","cancelled"]
            assert all(m["activity"]["state"]=="closed" for m in shut["members"]) and state(b)["members"][0]["activity"]["state"]!="closed"
            call(a,"message",{"to":pid,"body":"解散后发言"},400)
            call(a,"members",{"agent":pid,"name":"更名","model":realmodel},400)
            call(b,"message",{"to":pid,"body":"请再次报出本群的交接编号，actions 为空。"})
            live=wait(b,3)
            assert markers[b] in live["messages"][-1]["body"]
            assert live["room"]["closed"]==0 and state(a)["messages"]==shut["messages"]
            target=directory/"新的工作目录";target.mkdir()
            location=secrets.token_hex(10)
            (target/"location-check.txt").write_text(location)
            call(b,"directory",{"cwd":str(target)})
            moved=state(b)
            assert Path(moved["room"]["cwd"]).samefile(target) and not moved["members"][0]["session"]
            assert moved["messages"][:-1]==live["messages"] and Path(state(a)["room"]["cwd"]).samefile(shared)
            call(b,"message",{"to":pid,"body":"请读取当前工作目录中的 location-check.txt。返回文件内的完整编号作为群消息，actions 为空。"})
            checked=wait(b,4)
            assert location in checked["messages"][-1]["body"] and checked["members"][0]["session"]!=sessions[1]
            old_posts={m["id"]:m["model"] for m in checked["messages"] if m["sender"]==pid}
            assert set(old_posts.values())=={realmodel}
            call(b,"members",{"agent":pid,"name":"乙群同事","avatar":"portrait:03","model":othermodel})
            switched=next(m for m in state(b)["members"] if m["agent"]==pid)
            assert switched["avatar"]=="portrait:03" and not switched["session"] and state(a)["members"][0]["avatar"]==photo
            call(b,"message",{"to":pid,"body":"读取 location-check.txt 并报出本群工作目录的完整编号，actions 为空。"})
            after=wait(b,5)
            last=next(m for m in reversed(after["messages"]) if m["sender"]==pid and m["kind"]=="talk")
            assert last["model"]==othermodel and location in last["body"]
            assert {m["id"]:m["model"] for m in after["messages"] if m["id"] in old_posts}==old_posts
            assert after["jobs"][-1]["session"]!=checked["jobs"][-1]["session"]
            api("/api/human",{"name":"洛基","avatar":"anime:08"})
            chat=api("/api/rooms",{"title":"群聊与任务验收","members":[
                {"profile":pid,"name":"沈禾","avatar":"portrait:01","role_title":"协调员","role_prompt":"协调讨论，需要交付时安排和跟进。"},
                {"profile":invited,"name":"林澈","avatar":"anime:05","role_title":"记录员","role_prompt":"参与讨论并整理会议记录。"}]})["room"]
            call(chat,"message",{"body":"早上好，今天你觉得线上开会用文字还是语音更方便？"})
            greeting=wait(chat,1)
            assert not greeting["tasks"] and any(m["sender"]==pid and m["kind"]=="talk" for m in greeting["messages"])
            call(chat,"message",{"body":"@林澈 请通过群里的提及功能给沈禾捎一句问候，告诉她下午碰面。这是一条聊天口信。"})
            conversation=wait(chat,3)
            assert not conversation["tasks"] and any(m["sender"]==invited and pid in m["mentions"] for m in conversation["messages"])
            call(chat,"message",{"body":"请把已经确定的两件事整理成一份 meeting.md 交付给我：周三上午十点碰面，议题是周报。完成时在群内提及我，附上文件。"})
            done=wait(chat,len(conversation["jobs"])+2)
            assert len(done["tasks"])==1 and done["tasks"][0]["source_message"] and done["tasks"][0]["status"]=="review"
            assert next(m for m in done["members"] if m["agent"]==done["tasks"][0]["owner"])["activity"]=={"state":"review","task":done["tasks"][0]["id"]}
            assert any(f["name"]=="meeting.md" for f in done["files"])
            alert=next(n for n in done["alerts"] if n["room"]==chat)
            assert any(m["kind"]=="mention_notice" and m["reply"]==alert["id"] for m in done["messages"])
            assert not any(m["kind"]=="mention_notice" for m in state(a)["messages"])
            api("/api/alerts/read",{"room":a,"message":alert["id"]},400)
            api("/api/alerts/read",{"room":chat,"message":alert["id"]})
            assert all(n["id"]!=alert["id"] for n in state(chat)["alerts"])
            assert done["human"]=={"name":"洛基","avatar":"anime:08"}
            assert all(m["author_name"] and m["role_title"] and m["model"] for m in done["messages"] if m["sender"] in (pid,invited))
            print(json.dumps({"packaged_service":True,"model":realmodel,"second_model":othermodel,"historical_sender_models_verified":True,"same_profile_and_same_project_folder":True,
                "independent_resumed_sessions":True,"distinct_random_markers_verified":True,"foreign_file_and_task_rejected":True,
                "ordinary_chat_and_peer_mentions_created_zero_cards":True,"deliverable_detected_created_one_card":True,"human_profile_and_completion_mention_verified":True,
                "live_activity_running_review_and_closed_verified":True,
                "independent_group_name_and_photo":True,"group_role_signatures_verified_by_live_codex":True,"explicit_identity_required_on_create_and_invite":True,
                "running_and_queued_turns_cancelled":True,"no_late_message_after_disband":True,"other_room_kept_running":True,
                "changed_workspace_read_real_file":True,"workspace_switch_preserved_group_history":True,"portrait_is_group_local":True},ensure_ascii=False,indent=2),flush=True)
        finally:
            if p.poll() is None:
                p.send_signal(signal.SIGTERM)
                try:p.wait(timeout=10)
                except subprocess.TimeoutExpired:p.kill();p.wait()

if __name__=="__main__":main()
