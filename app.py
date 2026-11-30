from __future__ import annotations

import argparse
import asyncio
import fcntl
import json
import hmac
import os
import signal
import select
import shutil
import socket
import time
import sqlite3
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, quote, urlsplit

from workroom import BASE, UPLOAD_LIMIT, WORKER_LIMIT, Store, attachment_type, safe_error
from agents import PRODUCT_NAME, VERSION
from data_directory import migrate_default_directory


def serve(store:Store,port:int,endpoint:Path|None,parent:int)->None:
    token=os.environ.get("WORKROOM_TOKEN","")
    class Handler(BaseHTTPRequestHandler):
        server_version=PRODUCT_NAME+"/"+VERSION

        def response_headers(self,status:int,size:int,mime:str,extra:dict[str,str]|None=None)->None:
            self.send_response(status)
            self.send_header("Content-Type",mime)
            if status!=304:self.send_header("Content-Length",str(size))
            self.send_header("Cache-Control","no-store")
            self.send_header("X-Content-Type-Options","nosniff")
            self.send_header("Content-Security-Policy","default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data:; frame-ancestors 'none'; base-uri 'none'; form-action 'self'")
            for k,v in (extra or {}).items():self.send_header(k,v)
            self.end_headers()

        def output(self,status:int,body:bytes,mime:str,extra:dict[str,str]|None=None)->None:
            self.response_headers(status,len(body),mime,extra)
            if body:self.wfile.write(body)

        def obj(self,data:object,status:int=200)->None:
            self.output(status,json.dumps(data,ensure_ascii=False).encode(),"application/json; charset=utf-8")

        def local(self)->bool:
            return (self.headers.get("Host") in (f"127.0.0.1:{self.server.server_port}",f"localhost:{self.server.server_port}")
                    and (not token or hmac.compare_digest(self.headers.get("Authorization",""),"Bearer "+token)))

        def do_GET(self)->None:
            url=urlsplit(self.path)
            if not self.local():return self.obj({"error":"仅限本机访问"},403)
            try:
                if url.path=="/api/state":
                    params=parse_qs(url.query,keep_blank_values=True)
                    room=int(params.get("room",["0"])[0])
                    recent=int(params.get("recent",["0"])[0])
                    if not 0<=recent<=200:raise ValueError("消息范围无效")
                    overview="overview" in params
                    tag=store.state_tag(room,overview,recent)
                    headers={"ETag":tag}
                    if self.headers.get("If-None-Match")==tag:
                        return self.output(304,b"","application/json",headers)
                    state=store.snapshot(room,overview,recent)
                    return self.output(200,json.dumps(state,ensure_ascii=False,separators=(",",":")).encode(),"application/json; charset=utf-8",headers)
                if url.path.startswith("/api/models/"):
                    try:return self.obj({"models":store.models(url.path.rsplit("/",1)[1])})
                    except Exception as err:return self.obj({"error":str(err) or "模型目录暂不可用","models":[]},503)
                parts=url.path.strip("/").split("/")
                if len(parts)==4 and parts[:2]==["api","rooms"] and parts[3]=="calendar":
                    params=parse_qs(url.query)
                    boundaries=[int(stamp) for stamp in params.get("days",[""])[0].split(",")]
                    return self.obj(store.calendar_days(int(parts[2]), boundaries, params.get("full")==["1"]))
                if len(parts)==4 and parts[:2]==["api","rooms"] and parts[3]=="history":
                    params=parse_qs(url.query)
                    return self.obj(store.dated_messages(int(parts[2]), int(params.get("start",["0"])[0]),
                        int(params.get("end",["0"])[0]), int(params.get("before",["0"])[0]),
                        int(params.get("anchor",["0"])[0]), params.get("full")==["1"]))
                if len(parts)==4 and parts[:2]==["api","rooms"] and parts[3]=="search":
                    params=parse_qs(url.query)
                    return self.obj(store.search_messages(int(parts[2]),params.get("q",[""])[0],params.get("full")==["1"],
                        int(params.get("offset",["0"])[0]),int(params.get("anchor",["0"])[0])))
                if len(parts)==4 and parts[:2]==["api","rooms"] and parts[3]=="messages":
                    params=parse_qs(url.query)
                    with store.connect() as c:
                        page=store.message_page(c,int(parts[2]),int(params.get("limit",["80"])[0]),
                            int(params.get("before",["0"])[0]),int(params.get("after",["0"])[0]),int(params.get("around",["0"])[0]))
                    return self.obj(page)
                if len(parts)==5 and parts[:2]==["api","rooms"] and parts[3]=="files":
                    room,fid=int(parts[2]),int(parts[4])
                    with store.connect() as c:
                        f=store.one(c,"SELECT f.*,r.files_folder FROM files f JOIN rooms r ON r.id=f.room WHERE f.room=? AND f.id=? AND f.deleted=0",room,fid)
                        source=store.file_path(f,f["files_folder"]).open("rb")
                    with source:
                        mime=attachment_type(f["name"])
                        headers={"Content-Disposition":"attachment; filename*=UTF-8''"+quote(f["name"],safe="")}
                        self.response_headers(200,os.fstat(source.fileno()).st_size,mime,headers)
                        try:shutil.copyfileobj(source,self.wfile,length=128*1024)
                        except (BrokenPipeError,ConnectionResetError):pass
                    return
                self.obj({"error":"未找到"},404)
            except (OSError,ValueError) as err:self.obj({"error":str(err)},404)

        def do_POST(self)->None:
            if not self.local() or self.headers.get("Origin","http://"+self.headers.get("Host",""))!="http://"+self.headers.get("Host",""):
                return self.obj({"error":"来源不匹配"},403)
            try:
                url=urlsplit(self.path)
                parts=url.path.strip("/").split("/")
                size=int(self.headers.get("Content-Length","-1"))
                if self.headers.get_content_type()=="application/octet-stream" and len(parts)==4 and parts[:2]==["api","rooms"] and parts[3]=="files":
                    if not 0<=size<=UPLOAD_LIMIT:return self.obj({"error":"每个附件最多 25 MiB"},413)
                    names=parse_qs(url.query,keep_blank_values=True).get("name",[])
                    if len(names)!=1:raise ValueError("需要普通文件名")
                    fid=store.upload_file(int(parts[2]),names[0],self.rfile,size)
                    return self.obj({"ok":True,"file":fid},201)
                if self.headers.get_content_type()!="application/json":return self.obj({"error":"需要 JSON"},415)
                if not 0<size<=1_500_000:return self.obj({"error":"请求大小无效"},413)
                data=json.loads(self.rfile.read(size))
                if not isinstance(data,dict):raise ValueError("需要 JSON 对象")
                if parts==["api","rooms"]:return self.obj({"room":store.create(data)},201)
                if parts==["api","profiles"]:return self.obj({"profile":store.profile(data)},201)
                if parts==["api","preferences","prompt-profile"]:
                    store.set_prompt_profile(data["profile"]);return self.obj({"ok":True})
                if parts==["api","preferences","provider-limits"]:
                    store.set_provider_limits(data);return self.obj({"ok":True})
                if parts==["api","role-prompt"]:
                    def disconnected()->bool:
                        try:
                            ready,_,_=select.select([self.connection],[],[],0)
                            return bool(ready) and not self.connection.recv(1,socket.MSG_PEEK)
                        except BlockingIOError:return False
                        except (OSError,ValueError):return True
                    try:result=asyncio.run(store.role_prompt(data,disconnected))
                    except asyncio.CancelledError:return
                    except (RuntimeError,TimeoutError) as err:return self.obj({"error":safe_error(err)},502)
                    return self.obj({"prompt":result})
                if parts==["api","human"]:
                    store.set_human(data);return self.obj({"ok":True})
                if parts==["api","alerts","read"]:
                    store.mark_read(int(data["room"]),int(data["message"]));return self.obj({"ok":True})
                if parts==["api","profiles","remove"]:
                    store.remove_profile(data.get("id"))
                    return self.obj({"ok":True})
                if parts==["api","discovery"]:
                    return self.obj({"providers":store.scan()})
                if len(parts)==4 and parts[:2]==["api","rooms"]:
                    store.mutate(int(parts[2]),parts[3],data)
                    return self.obj({"ok":True})
                self.obj({"error":"未找到"},404)
            except (BrokenPipeError,ConnectionResetError):return
            except sqlite3.IntegrityError:self.obj({"error":"名称或成员重复，请检查后重试"},409)
            except (ValueError,TypeError,KeyError,OSError,AttributeError) as err:self.obj({"error":str(err)},400)

        def log_message(self,format:str,*args:object)->None:
            pass

    with ThreadingHTTPServer(("127.0.0.1",port),Handler) as httpd:
        workers=[threading.Thread(target=store.work,name=f"room-worker-{i}",daemon=True) for i in range(WORKER_LIMIT)]
        for worker in workers:worker.start()
        threading.Thread(target=store.scan,name="cli-versions",daemon=True).start()
        url=f"http://127.0.0.1:{httpd.server_port}"
        print(f"{PRODUCT_NAME}  {url}\n工作数据  {store.root}",flush=True)
        if endpoint:
            tmp=endpoint.with_suffix(".part")
            tmp.write_text(url)
            os.replace(tmp,endpoint)
        if parent:
            def monitor()->None:
                while not store.stop.wait(2):
                    try:os.kill(parent,0)
                    except ProcessLookupError:
                        httpd.shutdown()
                        return
            threading.Thread(target=monitor,daemon=True).start()
        try:httpd.serve_forever()
        finally:
            store.stop.set()
            with store.connect(True):
                for event in tuple(store.aborts.values()):event.set()
            store.wake_workers()
            deadline=time.monotonic()+8
            for worker in workers:worker.join(max(0,deadline-time.monotonic()))
            store.stop_prompts(max(0,deadline-time.monotonic()))
            store.close()


def main()->None:
    cli=argparse.ArgumentParser(description=PRODUCT_NAME+" · 本机 CLI 协作工作台")
    cli.add_argument("--port",type=int,default=8765)
    cli.add_argument("--data",type=Path,default=BASE/"local-data")
    cli.add_argument("--endpoint-file",type=Path)
    cli.add_argument("--parent-pid",type=int,default=0)
    cli.add_argument("--migrate-data",action="store_true")
    args=cli.parse_args()
    if args.migrate_data:
        try:migrate_default_directory(args.data)
        except BlockingIOError:cli.exit(2)
        except FileExistsError:cli.exit(3)
        except (OSError,ValueError,sqlite3.Error) as err:cli.exit(1,str(err)+"\n")
        return
    args.data.mkdir(parents=True,exist_ok=True)
    with (args.data/"server.lock").open("a+") as lock:
        try:fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError:cli.exit(1,"这份工作数据已有运行中的工作台。\n")
        def end(_sig:int,_frame:object)->None:raise KeyboardInterrupt
        signal.signal(signal.SIGTERM,end)
        try:serve(Store(args.data),args.port,args.endpoint_file,args.parent_pid)
        except OSError as err:cli.exit(1,str(err)+"\n")
        except KeyboardInterrupt:pass


if __name__=="__main__":main()
