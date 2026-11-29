"""Export only the artificial ticket fixture, or materialize its portable first-launch history."""
from __future__ import annotations

import argparse
import hashlib
import json
import sqlite3
import sys
from pathlib import Path

BASE=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(BASE))
from workroom import Store

def recording(language:str)->Path:
    return BASE/"examples"/("verified-review-en.json" if language=="en" else "verified-review.json")
TABLES=("members","tasks","messages","files","jobs")

def export(source:Path,room:int,language:str)->None:
    with sqlite3.connect(f"file:{source/'workroom.sqlite3'}?mode=ro",uri=True) as c:
        c.row_factory=sqlite3.Row
        record={t:[dict(r) for r in c.execute(f"SELECT * FROM {t} WHERE room=? ORDER BY rowid",(room,))] for t in TABLES}
        record["files"]=[f for f in record["files"] if not f.get("deleted")]
        group=dict(c.execute("SELECT * FROM rooms WHERE id=?",(room,)).fetchone())
    if group["title"]!=("Weekly ticket review" if language=="en" else "本周工单复盘") or len(record["members"])!=4 or any(x["status"]!="done" for x in record["jobs"]):
        raise ValueError("只能导出已验证的四成员工单示例")
    group.update(cwd="",closed=0,paused=0)
    record["room"]=group
    for r in record["members"]+record["jobs"]:r["session"]=""
    allowed={"tickets.csv","policy.md","brief.md","counts.csv","rules.md","check.md"}
    for f in record["files"]:
        if f["name"] not in allowed:raise ValueError("包含非示例文件")
        directory=(source/"rooms"/"Shared Files"/group["files_folder"] if group.get("files_folder")
                   else source/"rooms"/str(room)/"files")
        raw=(directory/f["sha"]/f["name"]).read_bytes()
        assert hashlib.sha256(raw).hexdigest()==f["sha"]
        if f["author"]=="user":assert raw==(BASE/"examples"/("ticket-review-en" if language=="en" else "ticket-review")/f["name"]).read_bytes()
        f["content"]=raw.decode()
    document=json.dumps(record,ensure_ascii=False,indent=2)+"\n"
    if str(Path.home()) in document:raise ValueError("归档中仍有本机路径")
    recording(language).write_text(document)

def materialize(destination:Path,language:str)->None:
    record=json.loads(recording(language).read_text())
    destination.mkdir(parents=True,exist_ok=True)
    if (destination/"workroom.sqlite3").exists():raise ValueError("示例输出目录必须是新的")
    store=Store(destination)
    def insert(c:sqlite3.Connection,table:str,row:dict)->None:
        keys=list(row)
        allowed={v[1] for v in c.execute(f"PRAGMA table_info({table})")}
        if not set(keys)<=allowed:raise ValueError("示例字段无效")
        c.execute(f"INSERT INTO {table} ({','.join(keys)}) VALUES ({','.join('?' for _ in keys)})",tuple(row.values()))
    with store.connect(True) as c:
        record["room"].setdefault("lead",record["tasks"][0]["owner"])
        record["room"].pop("files_folder",None)
        insert(c,"rooms",record["room"])
        folder=store.assign_files_folder(c,record["room"]["id"],record["room"]["title"])
        for m in record["members"]:
            portraits={"项目主笔":"01","独立复算":"05","工单分析":"02","口径复核":"06","Project editor":"01","Independent reviewer":"05","Ticket analyst":"02","Policy reviewer":"06"}
            if m["name"] in portraits:
                m["avatar"]=("anime:" if m["name"] in ("独立复算","Independent reviewer") else "portrait:")+portraits[m["name"]]
            m["profile_id"]=m["agent"]
            insert(c,"profiles",{"id":m["agent"],"provider":m["provider"],"model":m["model"]})
        for t in TABLES:
            for r in record[t]:
                if t=="files":
                    raw=r.pop("content").encode()
                    assert hashlib.sha256(raw).hexdigest()==r["sha"]
                    path=store.file_path(r,folder);path.parent.mkdir(parents=True,exist_ok=True);path.write_bytes(raw)
                insert(c,t,r)

if __name__=="__main__":
    p=argparse.ArgumentParser();p.add_argument("mode",choices=["export","build"]);p.add_argument("directory",type=Path);p.add_argument("--room",type=int,default=1);p.add_argument("--language",choices=["zh-Hans","en"],default="zh-Hans");args=p.parse_args()
    export(args.directory,args.room,args.language) if args.mode=="export" else materialize(args.directory,args.language)
