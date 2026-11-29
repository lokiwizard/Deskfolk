"""Measure the two installed helpers against the same disposable conversation history."""
from __future__ import annotations

import argparse
import http.client
import json
import os
import shutil
import sqlite3
import statistics
import subprocess
import sys
import tempfile
import time
import uuid
from pathlib import Path
from urllib.parse import urlsplit

sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from workroom import Store


def seed(path:Path)->None:
    store=Store(path)
    profile=store.profile({"provider":"codex","model":"benchmark"})
    identity={"profile":profile,"name":"编辑","avatar":"anime:01","role_title":"编辑","role_prompt":"核对文字。"}
    for group in range(12):
        room=store.create({"title":f"Group {group+1}","members":[identity]})
        with store.connect(True) as c:
            c.executemany("INSERT INTO messages(room,sender,recipient,kind,body,refs,created,model,mentions) VALUES(?,'user','','talk',?,'[]',?,'','[]')",
                ((room,f"第 {i} 条讨论。"+"请核对文档、记录决定，再向组内同步。"*6,i+1) for i in range(2000)))
            c.executemany("INSERT INTO tasks(room,owner,title,status,created) VALUES(?,?,?,'done',?)",
                ((room,profile,f"Task {i}",i) for i in range(100)))
    with sqlite3.connect(store.db) as db:db.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    store.close()


def measure(helper:Path,root:Path,original:Path,recent:bool,iteration:int)->dict:
    root.mkdir()
    shutil.copy2(original,root/original.name)
    marker=root/'endpoint'
    token=uuid.uuid4().hex
    start=time.perf_counter()
    service=subprocess.Popen([str(helper.resolve()),'--data',str(root),'--port','0','--endpoint-file',str(marker)],
        env={**os.environ,'WORKROOM_TOKEN':token},stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    try:
        while not marker.exists():
            if service.poll() is not None or time.perf_counter()-start>25:raise RuntimeError("helper failed to start")
            time.sleep(.005)
        url=urlsplit(marker.read_text());startup=1000*(time.perf_counter()-start)
        def fetch(room:int,tag:str|None=None)->tuple[float,int,bytes,str|None]:
            conn=http.client.HTTPConnection('127.0.0.1',url.port,timeout=15)
            headers={'Authorization':'Bearer '+token}
            if tag:headers['If-None-Match']=tag
            begin=time.perf_counter();conn.request('GET',f'/api/state?room={room}'+('&recent=80' if recent else ''),headers=headers)
            response=conn.getresponse();payload=response.read();elapsed=1000*(time.perf_counter()-begin);conn.close()
            return elapsed,response.status,payload,response.getheader('ETag')
        # Both variants use the same warm-up and rotating room order. Allow discovery to settle before idle samples.
        for _ in range(30):
            _,_,body,_=fetch(1)
            if all(not p['installed'] or p['version'] for p in json.loads(body)['providers']):break
            time.sleep(.12)
        switches=[];sizes=[]
        for room in [(i+iteration)%12+1 for i in range(12)]:
            elapsed,status,payload,_=fetch(room);assert status==200
            record=json.loads(payload);assert record['room']['id']==room and len(record['messages'])==(80 if recent else 2000)
            switches.append(elapsed);sizes.append(len(payload))
        _,_,_,tag=fetch(1);idle=[];byte_count=0;unchanged=0
        for _ in range(20):
            elapsed,status,payload,tag=fetch(1,tag);idle.append(elapsed);byte_count+=len(payload);unchanged+=int(status==304)
        with sqlite3.connect(root/original.name) as write:
            write.execute("INSERT INTO messages(room,sender,recipient,kind,body,refs,created,model,mentions) VALUES(1,'user','','talk','new note','[]',3000,'','[]')")
        _,status,new,_=fetch(1,tag);assert status==200 and json.loads(new)['messages'][-1]['body']=='new note'
        return {'startup_ms':startup,'switch_ms':switches,'size':sizes,'idle_ms':idle,'idle_body_bytes':byte_count,'idle_304':unchanged}
    finally:
        service.terminate();service.wait(timeout=15)


def main()->None:
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('before',type=Path);parser.add_argument('after',type=Path)
    args=parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='wrenhall-benchmark-') as scratch:
        base=Path(scratch);seed(base/'seed');rows={'before':[],'after':[]}
        for i in range(3):
            for label in (('before','after') if i%2==0 else ('after','before')):
                rows[label].append(measure(getattr(args,label),base/f'{label}{i}',base/'seed/workroom.sqlite3',label=='after',i))
        result={}
        for k,entries in rows.items():
            result[k]={'startup_median_ms':round(statistics.median(r['startup_ms'] for r in entries),2),
                'switch_median_ms':round(statistics.median(v for r in entries for v in r['switch_ms']),2),
                'switch_median_bytes':statistics.median(v for r in entries for v in r['size']),
                'idle_median_ms':round(statistics.median(v for r in entries for v in r['idle_ms']),2),
                'idle_body_bytes_60_polls':sum(r['idle_body_bytes'] for r in entries),'http_304':sum(r['idle_304'] for r in entries)}
        print(json.dumps(result,indent=2))

if __name__=='__main__':main()
