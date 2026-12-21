"""Send only the current MPRIS track while the HA Desk player is visible."""
import base64
from concurrent.futures import ThreadPoolExecutor
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import socket
import stat
import subprocess
import time

HOME = Path.home()
BUS = "org.mpris.MediaPlayer2."
PLAYER = BUS+"Player"
OBJECT = "/org/mpris/MediaPlayer2"
METHODS = {"Previous":"CanGoPrevious","Next":"CanGoNext","Play":"CanPlay","Pause":"CanPause"}
PROVIDERS = ["betterlyrics","unison","lyricsplus","kugou","lrclib","youtubemusic"]


def bus(*args):
    return subprocess.check_output(["busctl","--user","--timeout=1",*args], timeout=1.8,
                                   stderr=subprocess.DEVNULL, text=True)


def digest(text):
    return hashlib.sha256(text.encode()).hexdigest()


def active():
    players = [line.split()[0] for line in bus("list","--no-legend","--no-pager").splitlines()
               if line.startswith(BUS) and re.fullmatch(r"org\.mpris\.MediaPlayer2\.[A-Za-z0-9_.-]+",line.split()[0])]
    paused = None
    for player in players[:10]:
        try:
            raw = bus("--json=short", "call",player,OBJECT,"org.freedesktop.DBus.Properties","GetAll","s",PLAYER)
            props = {k:v["data"] for k,v in json.loads(raw)["data"][0].items()}
            meta = {k:v["data"] for k,v in props["Metadata"].items()}
            title = str(meta.get("xesam:title","")).strip()[:160]
            artist = ", ".join(meta.get("xesam:artist") or []).strip()[:160]
            album = str(meta.get("xesam:album",""))[:160]
            duration = round(meta.get("mpris:length",0) / 1e6,2)
            status = props["PlaybackStatus"]
            if not title or not artist or status not in ("Playing","Paused") or not 0<duration<=86400:
                continue
            ident = digest(json.dumps([player,title,artist,album,meta.get("mpris:trackid"),duration]))[:24]
            app = player[len(BUS):].split(".")[0].capitalize()
            app = {"Chromium":"Chrome","Google-chrome":"Chrome"}.get(app,app)
            track = dict(id=ident,title=title,artist=artist,album=album,app=app,duration=duration)
            state = dict(id=ident,playing=status=="Playing",time=time.time(),position=props["Position"]/1e6,
                         rate=props.get("Rate",1),can=[k for k,v in METHODS.items() if props.get(v)])
            result = player,track,state,meta.get("mpris:artUrl","")
            if state["playing"]:
                return result
            if not paused:
                paused = result
        except (ValueError,KeyError,IndexError,TypeError,subprocess.SubprocessError):
            continue
    return paused


def cover(url):
    # Only tiny, owner-only Chrome artwork files. Never fetch arbitrary URLs or send file paths.
    if not re.fullmatch(r"file:///tmp/\.com\.google\.Chrome\.[a-zA-Z0-9]+",url):
        return ""
    try:
        with os.fdopen(os.open(url[7:],os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK),"rb") as stream:
            info = os.fstat(stream.fileno())
            if info.st_uid!=os.getuid() or not stat.S_ISREG(info.st_mode) or info.st_size>155000:
                return ""
            raw = stream.read(155001)
        kind = "png" if raw.startswith(b"\x89PNG\r\n\x1a\n") else "jpeg" if raw.startswith(b"\xff\xd8\xff") else ""
        if kind and len(raw)<=155000:
            return "data:image/"+kind+";base64,"+base64.b64encode(raw).decode("ascii")
    except OSError:
        pass
    return ""


def lyrics(track):
    runtime = Path(os.environ.get("XDG_RUNTIME_DIR",f"/run/user/{os.getuid()}"))
    params = {k:track[k] for k in ("artist","title","album")}
    params["duration"] = round(track["duration"])
    try:
        config = json.loads((HOME/".config/dms/settings.json").read_bytes())
        saved = config.get("mediaLyricsProviders")
        enabled = [s["id"] for s in saved if s.get("enabled") and s.get("id") in PROVIDERS] if isinstance(saved,list) else PROVIDERS
        params["providers"] = enabled
        for path in sorted(runtime.glob("dms-*.sock"),key=lambda p:p.stat().st_mtime,reverse=True):
            if not path.is_socket() or path.stat().st_uid!=os.getuid():
                continue
            with socket.socket(socket.AF_UNIX,socket.SOCK_STREAM) as conn:
                conn.settimeout(10)
                conn.connect(str(path))
                with conn.makefile("rb") as f:
                    banner = json.loads(f.readline(256000))
                    if "lyrics" not in banner.get("capabilities",[]):
                        continue
                    for network in ([False,True] if enabled else [False]):
                        params["allowNetwork"] = network
                        conn.sendall((json.dumps(dict(id=1+int(network),method="lyrics.get",params=params))+"\n").encode())
                        result = json.loads(f.readline(2500000)).get("result") or {}
                        if not result.get("found"):
                            continue
                        lines = [[round(row["t"],3),row["x"][:320]] for row in (result.get("synced") or [])[:650]
                                 if isinstance(row.get("t"),(int,float)) and row["t"]>=0 and isinstance(row.get("x"),str)]
                        while len(json.dumps(lines,ensure_ascii=False).encode())>110000:
                            lines=lines[:-40]
                        return dict(lines=sorted(lines,key=lambda row:row[0]),source=(result.get("attribution") or {}).get("name",""),
                                    instrumental=bool(result.get("instrumental")),
                                    plain="" if lines else (result.get("plain") or "")[:11000])
    except (OSError,ValueError,TypeError,AttributeError,KeyError):
        pass
    return {"lines":[]}


def control(action, ident):
    if action not in METHODS:
        return
    current = active()
    if current and current[1]["id"]==ident and action in current[2]["can"]:
        bus("call",current[0],OBJECT,PLAYER,action)


def post(hook,payload):
    conn=http.client.HTTPSConnection("homeassistant.home.matic.ba",timeout=4)
    try:
        conn.request("POST","/api/webhook/"+hook,json.dumps(payload,allow_nan=False,ensure_ascii=False).encode(),
                     {"Content-Type":"application/json"})
        response=conn.getresponse()
        obj=json.loads(response.read(2048))
        if response.status!=200 or type(obj.get("watch")) is not bool:
            raise ValueError("No player response")
        return obj
    finally:
        conn.close()


def main():
    keypath=HOME/".config/zvijer-telemetry/webhook-id"
    if keypath.stat().st_mode & 0o077 or keypath.stat().st_uid!=os.getuid():
        raise ValueError("Private key file required")
    hook=digest("desk-music-v1:"+keypath.read_text().strip())
    song=job=None
    reply={}
    with ThreadPoolExecutor(max_workers=1) as pool:
        while True:
            try:
                watch=reply.get("watch",False)
                payload={}
                if watch:
                    current=active()
                    payload["state"]=current[2] if current else None
                    if current:
                        _,track,_,image=current
                        if not song or song["id"]!=track["id"]:
                            if job:
                                job.cancel()
                            job=pool.submit(lyrics,track)
                            song=dict(track,cover=cover(image),pending=True,version=track["id"]+"a")
                        if job and job.done():
                            song.update(job.result(),pending=False,version=track["id"]+"b")
                            job=None
                        if reply.get("version")!=song["version"]:
                            payload["song"]=song
                    else:
                        song=None
                reply=post(hook,payload)
                if reply.get("command"):
                    control(reply["command"],reply.get("track"))
                    time.sleep(0.15)
                elif not reply["watch"]:
                    song=None
                    time.sleep(3)
                elif watch:
                    time.sleep(1)
            except Exception:
                # URLs contain the webhook ID. Never log exception text or metadata.
                reply={}
                time.sleep(5)


if __name__=="__main__":
    main()
