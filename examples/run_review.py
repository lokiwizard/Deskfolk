"""Start or verify a real four-member review through the same API as the macOS app."""
from __future__ import annotations

import argparse
import csv
import io
import json
import os
import time
import urllib.request
from collections import Counter
from pathlib import Path

def main()->None:
    parser=argparse.ArgumentParser()
    parser.add_argument("--url",default="http://127.0.0.1:8765")
    parser.add_argument("--verify",type=int,metavar="ROOM")
    parser.add_argument("--wait",action="store_true",help="创建群后等待全部交付并核验文件")
    parser.add_argument("--language",choices=["en","zh-Hans"],default="zh-Hans")
    parser.add_argument("--live", action="store_true", help="Allow the local agents to use model quota for this example")
    args=parser.parse_args()
    if args.verify is None and not args.live:
        parser.error("Creating a live review uses model quota. Pass --live to explicitly start it.")
    started_here=args.verify is None
    headers={"Content-Type":"application/json"}
    if token:=os.environ.get("WORKROOM_TOKEN"):headers["Authorization"]="Bearer "+token
    def api(path:str,data:dict|None=None)->dict:
        raw=json.dumps(data,ensure_ascii=False).encode() if data is not None else None
        req=urllib.request.Request(args.url+path,raw,headers=headers)
        with urllib.request.urlopen(req,timeout=45) as resp:return json.load(resp)
    if not args.verify:
        models=[v["id"] for v in api("/api/models/codex")["models"]]
        if len(models)<2:raise RuntimeError("本次双模型对照需要至少两种可选的 Codex 模型")
        english=args.language=="en"
        names=("Maya","Rowan","Theo","Iris") if english else ("沈禾","周予","林澈","许棠")
        titles=("Project editor","Independent reviewer","Ticket analyst","Policy reviewer") if english else ("项目主笔","独立复算","工单分析","口径复核")
        profiles=[]
        for provider,model in [("codex",models[0]),("codex",models[1]),("claude",""),("antigravity","")]:
            profiles.append(api("/api/profiles",{"provider":provider,"model":model})["profile"])
        goal="""请组织本周工单复盘，你是项目主笔。请在首轮对另外三位成员各建一张子任务卡，然后等结果。工单分析依据 tickets.csv 统计各主题唯一工单数，先在群里向口径复核提一个具体问题，收到其定向答复后交付 counts.csv。口径复核查阅 policy.md，形成 rules.md 交给你，并在被问到时直接回复。独立复算单独计算并交付 check.md，供主笔交叉核对。请在子任务说明中写清同事的成员 ID 与交接要求。你收齐三份实际文件并核对一致后才交付 brief.md，写出三个主题的计数、唯一客户工单总数和数量最多的主题。"""
        if english:
            goal="Lead the weekly ticket review in English. First assign three child tasks, one to each teammate. The Ticket analyst must ask the Policy reviewer a concrete question using ask, wait for the directed reply, then count the unique customer tickets and submit counts.csv. The Policy reviewer must submit rules.md and respond directly to the analyst. The Independent reviewer must independently recompute the counts and submit check.md. Assign the real member IDs and identify recipients. Wait for all three file handoffs. Cross-check them, then submit brief.md with all three counts, their total and the top topic. Do not finish before the three deliverables arrive."
        roles=(("Coordinate the review, delegate the three checks and write the final brief.",
                "Independently recompute the ticket totals and document the cross-check.",
                "Ask the policy reviewer about the counting rule before producing counts.csv.",
                "Interpret policy.md, deliver rules.md and answer the analyst's question.")
               if english else ("负责项目分工、交付验收与最终简报。","独立复算工单数量，交付交叉核对记录。",
                                "负责工单统计，先向口径复核询问计数规则，再交付 counts.csv。","解读 policy.md，交付规则并回答分析成员的提问。"))
        members=[{"profile":p,"name":n,"role_title":title,"role_prompt":role,"avatar":portrait}
                 for p,n,title,role,portrait in zip(profiles,names,titles,roles,("portrait:01","anime:05","portrait:02","portrait:06"))]
        created=api("/api/rooms",{"title":"Weekly ticket review" if english else "本周工单复盘","language":args.language,"members":members,"lead":profiles[0],"example":True,"goal":goal})
        print(created,flush=True)
        if not args.wait:return
        args.verify=created["room"]
    if args.wait:
        deadline=time.monotonic()+900
        while time.monotonic()<deadline:
            current=api("/api/state?room="+str(args.verify))
            if all(j["status"] not in ("running","stopping","queued") for j in current["jobs"]):break
            time.sleep(2)
        else:raise TimeoutError("15 分钟内未完成，可用 --verify 继续核验此群")
    state=api("/api/state?room="+str(args.verify))
    byid={m["agent"]:m for m in state["members"]}
    sent={m["id"]:m for m in state["messages"]}
    checks={}
    runs=[j for j in state["jobs"] if j["status"]=="done"]
    checks["all_turns_completed"]=bool(runs) and len(runs)==len(state["jobs"])
    checks["three_real_clis"]={byid[j["agent"]]["provider"] for j in runs}=={"codex","claude","antigravity"}
    codex=[m for m in byid.values() if m["provider"]=="codex" and m["session"]]
    checks["distinct_codex_sessions_and_models"]=len({m["session"] for m in codex})>=2 and len({m["actual"] for m in codex if m["actual"]})>=2
    checks["agent_assigned_three_tasks"]=len({m["recipient"] for m in sent.values() if m["sender"] in byid and m["kind"]=="assign"})>=3
    checks["addressed_question_and_answer"]=any(m["kind"]=="reply" and (q:=sent.get(m["reply"],{})).get("kind")=="ask" and m["recipient"]==q["sender"] and m["sender"]==q["recipient"] for m in sent.values())
    files={f["name"]:f for f in state["files"]}
    parent=state["tasks"][0]
    deliveries=[m for m in sent.values() if m["recipient"]==parent["owner"] and m["task"]==parent["id"] and m["kind"] in ("deliver","handoff")]
    checks["counted_files_handed_to_lead"]=all(name in files and any(files[name]["id"] in m["refs"] for m in deliveries)
        and any(j["agent"]==parent["owner"] and j["task"]==parent["id"] and files[name]["id"] in j["seen"] for j in runs)
        for name in ("counts.csv","rules.md","check.md"))
    if started_here:
        checks["different_members_overlapped"]=any(a["agent"]!=b["agent"] and a["started"]<b["ended"] and b["started"]<a["ended"]
            for i,a in enumerate(runs) for b in runs[i+1:])
    source=list(csv.DictReader((Path(__file__).parent/("ticket-review-en" if state["room"].get("language")=="en" else "ticket-review")/"tickets.csv").open()))
    expected=Counter(topic for _,topic in {(r["ticket_id"],r["topic"]) for r in source if r["account_type"]=="customer"})
    if "counts.csv" in files:
        request=urllib.request.Request(f"{args.url}/api/rooms/{args.verify}/files/{files['counts.csv']['id']}",headers=headers)
        with urllib.request.urlopen(request) as response:
            observed={r["topic"]:int(r["unique_tickets"]) for r in csv.DictReader(io.StringIO(response.read().decode("utf-8-sig")))}
        checks["csv_verified"]=dict(expected)==observed
    else:checks["csv_verified"]=False
    checks["ready_for_acceptance"]=len(state["tasks"])>=4 and all(t["status"] in ("review","done") for t in state["tasks"]) and "brief.md" in files
    print(json.dumps({"room":args.verify,"checks":checks,"expected_counts":dict(expected),"jobs":len(runs)},ensure_ascii=False,indent=2))
    if not all(checks.values()):raise SystemExit(1)

if __name__=="__main__":main()
