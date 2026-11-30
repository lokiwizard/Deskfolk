"""Native CLI transports. Only final assistant text enters the group ledger."""
from __future__ import annotations

import asyncio
import contextlib
import json
import os
import shutil
import signal
import atexit
import threading
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable

from discovery import PROVIDERS, executable_path
PRODUCT_NAME = "Deskfolk"
VERSION = "0.3.13"
Json = dict[str, Any]
processes: set[int] = set()


@atexit.register
def stop_children() -> None:
    for pid in processes.copy():
        try:os.killpg(pid,signal.SIGTERM)
        except ProcessLookupError:continue
        except PermissionError:
            with contextlib.suppress(ProcessLookupError,PermissionError):os.kill(pid,signal.SIGTERM)


def child_environment() -> dict[str,str]:
    env=os.environ.copy()
    env.pop("WORKROOM_TOKEN",None)
    env["PATH"]=executable_path()
    for name in ("PYTHONHOME","PYTHONPATH","DYLD_LIBRARY_PATH","LD_LIBRARY_PATH"):
        if name+"_ORIG" in env:env[name]=env.pop(name+"_ORIG")
    return env


@dataclass
class Result:
    text: str
    session: str
    model: str


class Transport:
    def __init__(self, process: asyncio.subprocess.Process, provider: str, progress: Callable[[str], None]):
        self.process = process
        self.provider = provider
        self.progress = progress
        self.seq = 0
        self.stderr = bytearray()
        self.text = ""
        self.delta = ""
        self.stderr_task = asyncio.create_task(self.drain_stderr())

    async def drain_stderr(self) -> None:
        assert self.process.stderr
        while chunk := await self.process.stderr.read(8192):
            self.stderr.extend(chunk)
            del self.stderr[:-4000]

    async def send(self, value: Json) -> None:
        assert self.process.stdin
        self.process.stdin.write((json.dumps(value, ensure_ascii=False) + "\n").encode())
        await self.process.stdin.drain()

    async def receive(self) -> Json:
        assert self.process.stdout
        while line := await self.process.stdout.readline():
            try:
                event = json.loads(line)
            except (UnicodeError, ValueError):
                continue
            if isinstance(event, dict):
                return event
        await self.stderr_task
        tail = self.stderr.decode(errors="replace").strip()
        raise RuntimeError(tail[-1500:] or f"{self.provider} 在回合结束前断开")

    async def event(self, frame: Json) -> None:
        method, params = frame.get("method", ""), frame.get("params", {})
        if "id" in frame and method:
            if method == "session/request_permission":
                reject = next((o for o in params.get("options", []) if o.get("kind") == "reject_once"), None)
                outcome = {"outcome":"selected", "optionId":reject["optionId"]} if reject else {"outcome":"cancelled"}
                await self.send({"jsonrpc":"2.0", "id":frame["id"],"result":{"outcome":outcome}})
            else:
                answer = {"id":frame["id"], "error":{"code":-32601, "message":"This local client does not grant this capability"}}
                if self.provider in ("antigravity","opencode"):
                    answer["jsonrpc"] = "2.0"
                await self.send(answer)
            return
        if method == "item/agentMessage/delta":
            self.delta += params.get("delta", "")
        if method == "item/completed":
            item = params.get("item", {})
            if item.get("type") == "agentMessage":
                self.text = item.get("text", "") or self.text
        if method == "session/update":
            update = params.get("update", {})
            if update.get("sessionUpdate") == "agent_message_chunk":
                self.delta += update.get("content", {}).get("text", "")
            if update.get("sessionUpdate") == "tool_call":
                self.progress("正在使用本机工具")
        if method == "item/started" and params.get("item", {}).get("type") in ("commandExecution", "fileChange", "mcpToolCall"):
            self.progress("正在使用本机工具")

    async def rpc(self, method: str, params: Json) -> Json:
        self.seq += 1
        ident = self.seq
        request: Json = {"id":ident, "method":method,"params":params}
        if self.provider in ("antigravity","opencode"):
            request["jsonrpc"] = "2.0"
        await self.send(request)
        while True:
            frame = await self.receive()
            if frame.get("id") == ident and "method" not in frame:
                if "error" in frame:
                    detail = frame["error"]
                    raise RuntimeError(str(detail.get("message", detail)) + (" · " + str(detail["data"])[:450] if detail.get("data") else ""))
                return frame.get("result", {})
            await self.event(frame)

    async def close(self, interrupt: bool = False) -> None:
        if self.process.stdin:
            self.process.stdin.close()
        async def drain_stdout() -> None:
            if self.process.stdout:
                while await self.process.stdout.read(65536):
                    pass
        drain=asyncio.create_task(drain_stdout())
        def signal_group(sig: int) -> bool:
            try:
                os.killpg(self.process.pid,sig)
                return True
            except ProcessLookupError:
                return False
            except PermissionError:
                # Some macOS sandbox helpers deny group signals. Their owning CLI is still our child.
                if self.process.returncode is not None:return False
                if sig:
                    with contextlib.suppress(ProcessLookupError,PermissionError):self.process.send_signal(sig)
                return self.process.returncode is None
        try:
            if not interrupt:
                try:
                    await asyncio.wait_for(self.process.wait(),0.8)
                    return
                except TimeoutError:
                    pass
            # Each CLI starts its own session. A wrapper may exit before its child tools.
            if signal_group(signal.SIGTERM):
                deadline=asyncio.get_running_loop().time()+1.5
                while signal_group(0) and asyncio.get_running_loop().time()<deadline:
                    await asyncio.sleep(0.05)
                if signal_group(0):signal_group(signal.SIGKILL)
            await self.process.wait()
        finally:
            # Wait for both EOF notifications before closing this worker's short-lived event loop.
            _,open_pipes=await asyncio.wait((drain,self.stderr_task),timeout=2)
            for reader in open_pipes:reader.cancel()
            await asyncio.gather(drain,self.stderr_task,return_exceptions=True)
            if self.process.stdin:
                with contextlib.suppress(ConnectionError,OSError,TimeoutError):
                    await asyncio.wait_for(self.process.stdin.wait_closed(),1)


async def native_turn(provider: str, model: str, session: str, prompt: str, cwd: Path, progress: Callable[[str], None], cancel: threading.Event | None = None) -> Result:
    if os.environ.get("DESKFOLK_OFFLINE_TEST") == "1" or os.environ.get("WRENHALL_OFFLINE_TEST") == "1":
        raise RuntimeError("Live model calls are disabled in offline tests")

    if cancel and cancel.is_set():raise asyncio.CancelledError()
    exe = shutil.which(PROVIDERS[provider][1],path=executable_path())
    if not exe:
        raise RuntimeError(f"找不到本机命令 {PROVIDERS[provider][1]}")
    if provider == "codex":
        args = ["app-server", "--stdio"]
    elif provider == "antigravity":
        args = ["acp", "--sandbox"]
    elif provider == "opencode":
        args = ["acp","--cwd",str(cwd)]
    else:
        args = ["-p","--input-format","stream-json","--output-format","stream-json","--verbose",
                "--tools","Read,Glob,Grep","--permission-mode","plan","--strict-mcp-config","--mcp-config",'{"mcpServers":{}}']
        if session:
            args.extend(["--resume",session])
        if model:
            args.extend(["--model",model])
    proc = await asyncio.create_subprocess_exec(exe,*args,cwd=cwd,stdin=asyncio.subprocess.PIPE,
        stdout=asyncio.subprocess.PIPE,stderr=asyncio.subprocess.PIPE,start_new_session=True,limit=8*1024*1024,env=child_environment())
    processes.add(proc.pid)
    io = Transport(proc,provider,progress)
    expected=session
    turn_id=""
    interrupt=False
    running=asyncio.current_task()
    async def observe_cancel()->None:
        while cancel and not cancel.is_set():await asyncio.sleep(0.12)
        if cancel and running:running.cancel()
    watcher=asyncio.create_task(observe_cancel()) if cancel else None
    try:
        async with asyncio.timeout(240):
            if provider == "claude":
                await io.send({"type":"user","message":{"role":"user","content":prompt},"parent_tool_use_id":None,"session_id":""})
                assert proc.stdin
                proc.stdin.close()
                detected = model
                while True:
                    frame = await io.receive()
                    if frame.get("type") == "system" and frame.get("subtype") == "init":
                        session = frame.get("session_id", session)
                        if expected and session!=expected:raise RuntimeError("Claude Code 未恢复指定群会话")
                        detected = frame.get("model", detected)
                        progress("已开始处理")
                    if frame.get("type") == "result":
                        if frame.get("is_error") or frame.get("subtype") != "success":
                            raise RuntimeError(str(frame.get("result") or frame.get("errors") or frame.get("subtype")))
                        returned=frame.get("session_id",session)
                        if expected and returned!=expected:raise RuntimeError("Claude Code 返回的会话与群不符")
                        return Result(str(frame.get("result","")),returned,detected)
            if provider == "codex":
                await io.rpc("initialize",{"clientInfo":{"name":PRODUCT_NAME.lower(),"title":PRODUCT_NAME,"version":VERSION},"capabilities":{}})
                await io.send({"method":"initialized"})
                config: Json = {"cwd":str(cwd),"approvalPolicy":"never","sandbox":"read-only"}
                if model:
                    config["model"] = model
                if session:
                    config["threadId"] = session
                meta = await io.rpc("thread/resume" if session else "thread/start",config)
                session = meta["thread"]["id"]
                if expected and session!=expected:raise RuntimeError("Codex 未恢复指定群会话")
                started = await io.rpc("turn/start",{"threadId":session,"input":[{"type":"text","text":prompt}]})
                turn_id = started["turn"]["id"]
                progress("已开始处理")
                while True:
                    frame = await io.receive()
                    await io.event(frame)
                    if frame.get("method") == "turn/completed":
                        turn = frame["params"]["turn"]
                        if turn["id"] != turn_id:
                            continue
                        if turn.get("status") != "completed":
                            raise RuntimeError(str((turn.get("error") or {}).get("message") or turn.get("status")))
                        return Result(io.text or io.delta,session,str(meta.get("model") or model))
            await io.rpc("initialize",{"protocolVersion":1,"clientInfo":{"name":PRODUCT_NAME.lower(),"version":VERSION},"clientCapabilities":{}})
            config = {"cwd":str(cwd),"mcpServers":[]}
            if session:
                config["sessionId"] = session
            meta = await io.rpc("session/load" if session else "session/new",config)
            session = meta.get("sessionId",session)
            if expected and session!=expected:raise RuntimeError("ACP 未恢复指定群会话")
            option = next((v for v in meta.get("configOptions",[]) if v.get("category")=="model" or v.get("id")=="model"),{})
            detected = (meta.get("models") or {}).get("currentModelId") or option.get("currentValue") or ""
            if model and model != detected:
                if option:
                    await io.rpc("session/set_config_option",{"sessionId":session,"configId":option["id"],"value":model})
                else:
                    await io.rpc("session/set_model",{"sessionId":session,"modelId":model})
                detected = model
            io.delta = ""  # session/load may replay old messages before returning.
            progress("已开始处理")
            end = await io.rpc("session/prompt",{"sessionId":session,"prompt":[{"type":"text","text":prompt}]})
            if end.get("stopReason") != "end_turn":
                raise RuntimeError(PROVIDERS[provider][0]+" 结束原因 " + str(end.get("stopReason")))
            return Result(io.delta,session,str(detected))
    except asyncio.CancelledError:
        interrupt=True
        with contextlib.suppress(TimeoutError,ConnectionError,OSError):
            async with asyncio.timeout(0.2):
                if provider=="codex" and turn_id:
                    await io.send({"id":io.seq+1,"method":"turn/interrupt","params":{"threadId":session,"turnId":turn_id}})
                elif provider in ("antigravity","opencode") and session:
                    await io.send({"jsonrpc":"2.0","method":"session/cancel","params":{"sessionId":session}})
        raise
    except TimeoutError as err:
        interrupt=True
        raise RuntimeError("本轮超过 240 秒，可在看板重试") from err
    finally:
        if watcher:watcher.cancel()
        try:await io.close(interrupt=interrupt)
        finally:processes.discard(proc.pid)


async def list_models(provider:str,cwd:Path)->list[dict[str,str]]:
    if os.environ.get("DESKFOLK_OFFLINE_TEST") == "1" or os.environ.get("WRENHALL_OFFLINE_TEST") == "1":
        return []

    """Ask the installed binary for the identifiers its current account advertises."""
    exe=shutil.which(PROVIDERS[provider][1],path=executable_path())
    if not exe:raise RuntimeError("本机未安装此 CLI")
    args={"codex":["app-server","--stdio"],"claude":["-p","--input-format","stream-json","--output-format","stream-json","--verbose","--no-session-persistence","--strict-mcp-config","--mcp-config",'{"mcpServers":{}}'],"antigravity":["acp","--sandbox"],"opencode":["acp","--cwd",str(cwd)]}[provider]
    proc=await asyncio.create_subprocess_exec(exe,*args,cwd=cwd,stdin=asyncio.subprocess.PIPE,stdout=asyncio.subprocess.PIPE,stderr=asyncio.subprocess.PIPE,start_new_session=True,limit=4*1024*1024,env=child_environment())
    processes.add(proc.pid)
    io=Transport(proc,provider,lambda _:None)
    try:
        async with asyncio.timeout(16):
            if provider=="codex":
                await io.rpc("initialize",{"clientInfo":{"name":PRODUCT_NAME.lower(),"version":VERSION},"capabilities":{}})
                await io.send({"method":"initialized"})
                out=[]; cursor=None
                while True:
                    page=await io.rpc("model/list",{"limit":100,"cursor":cursor})
                    for m in page.get("data",[]):
                        key=m.get("model") or m.get("id")
                        if key:out.append({"id":key,"name":m.get("displayName") or key})
                    cursor=page.get("nextCursor")
                    if not cursor:return out
            if provider=="claude":
                await io.send({"type":"control_request","request_id":"models","request":{"subtype":"initialize"}})
                while True:
                    frame=await io.receive()
                    response=frame.get("response") or {}
                    if frame.get("type")=="control_response" and response.get("request_id")=="models":
                        if response.get("subtype")!="success":raise RuntimeError("Claude Code 未能读取模型目录")
                        values=(response.get("response") or {}).get("models",[])
                        return [{"id":m["value"],"name":m.get("displayName") or m["value"]} for m in values if isinstance(m,dict) and m.get("value") and m["value"]!="default"]
            await io.rpc("initialize",{"protocolVersion":1,"clientInfo":{"name":PRODUCT_NAME.lower(),"version":VERSION},"clientCapabilities":{}})
            info=await io.rpc("session/new",{"cwd":str(cwd),"mcpServers":[]})
            models=(info.get("models") or {}).get("availableModels",[])
            if models:return [{"id":m["modelId"],"name":m.get("name") or m["modelId"]} for m in models]
            option=next((v for v in info.get("configOptions",[]) if v.get("category")=="model" or v.get("id")=="model"),{})
            def flatten(items:list[Json])->list[Json]:
                result=[]
                for item in items:
                    if "options" in item:result.extend(flatten(item["options"]))
                    elif item.get("value"):result.append({"id":item["value"],"name":item.get("name") or item["value"]})
                return result
            return flatten(option.get("options",[]))
    finally:
        await io.close()
        processes.discard(proc.pid)
