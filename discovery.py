"""Local discovery only. Version checks never send a model prompt."""
from __future__ import annotations

import os
import re
import shutil
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

PROVIDERS = {"codex":("Codex","codex"), "claude":("Claude Code","claude"), "antigravity":("Antigravity","agy"), "opencode":("OpenCode","opencode")}
RECOGNIZED = {**PROVIDERS, "gemini":("Gemini CLI","gemini"),"copilot":("GitHub Copilot CLI","copilot"),
              "cursor":("Cursor Agent","cursor-agent"),"aider":("Aider","aider"),"kimi":("Kimi CLI","kimi"),"qwen":("Qwen Code","qwen"),"droid":("Droid","droid"),"goose":("Goose","goose")}

def executable_path()->str:
    home=Path.home()
    folders=[os.environ.get("PATH",""),str(home/".local/bin"),str(home/".opencode/bin"),str(home/".volta/bin"),str(home/".bun/bin"),str(home/".npm-global/bin"),str(home/".cargo/bin"),"/opt/homebrew/bin","/usr/local/bin","/usr/bin","/bin"]
    for head,pattern in ((home/".nvm/versions/node","*/bin"),(home/".local/share/fnm/node-versions","*/installation/bin")):
        if head.is_dir():folders.extend(str(p) for p in sorted(head.glob(pattern),reverse=True))
    return os.pathsep.join(dict.fromkeys(v for group in folders for v in group.split(os.pathsep) if v))

def discover(with_versions:bool=True)->list[dict]:
    path=executable_path()
    def check(entry:tuple[str,tuple[str,str]])->dict:
        key,(name,command)=entry
        binary=shutil.which(command,path=path)
        version=""
        if binary and with_versions:
            try:
                run=subprocess.run([binary,"--version"],capture_output=True,timeout=3,text=True,errors="replace",env={**os.environ,"PATH":path},stdin=subprocess.DEVNULL)
                match=re.search(r"(?<!\d)\d+\.\d+(?:\.\d+)?(?:[-+][a-zA-Z0-9.-]+)?",run.stdout+" "+run.stderr)
                if run.returncode==0 and match:version=match[0]
            except (OSError,subprocess.TimeoutExpired):pass
        return {"agent":key,"name":name,"command":command,"path":binary or "","installed":bool(binary),"version":version,"supported":key in PROVIDERS}
    if not with_versions:
        return [check(entry) for entry in RECOGNIZED.items()]
    with ThreadPoolExecutor(max_workers=6) as pool:
        return list(pool.map(check,RECOGNIZED.items()))
