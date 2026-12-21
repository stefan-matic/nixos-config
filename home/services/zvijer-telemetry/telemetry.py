"""Read-only PC telemetry for the ZVIJER Home Assistant webhook. Python 3.11+."""
import argparse
from datetime import datetime, timezone
from http.client import HTTPSConnection, HTTPException
import json
import math
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import time

CACHE = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "AiOverviewControl"
HOST = "homeassistant.home.matic.ba"
UTC = timezone.utc


def command(*argv):
    try:
        return subprocess.check_output(
            argv, text=True, stderr=subprocess.DEVNULL, timeout=2,
            env={**os.environ, "LC_ALL": "C"},
        ).strip()
    except (OSError, subprocess.SubprocessError):
        return ""


def number(value, minimum=0, maximum=100):
    try:
        n = float(value)
        if not isinstance(value, bool) and math.isfinite(n) and minimum <= n <= maximum:
            return round(n, 1)
    except (ValueError, TypeError, OverflowError):
        pass
    return None


def cpu_ticks():
    # Linux already includes guest time in the first two fields.
    fields = [int(x) for x in Path("/proc/stat").read_text().splitlines()[0].split()[1:9]]
    return sum(fields), fields[3] + fields[4]


def temperature():
    for hw in Path("/sys/class/hwmon").glob("hwmon*"):
        try:
            if (hw / "name").read_text().strip() == "k10temp":
                for label in hw.glob("temp*_label"):
                    if label.read_text().strip() == "Tctl":
                        raw = int(label.with_name(label.name.replace("_label", "_input")).read_text())
                        return number(raw / 1000, 1, 130)
        except (ValueError, OSError):
            continue
    return None


def gpu():
    out = command("nvidia-smi", "--id=0", "--query-gpu=utilization.gpu,temperature.gpu",
                  "--format=csv,noheader,nounits").split(",")
    return (number(out[0]), number(out[1], 1, 130)) if len(out) == 2 else (None, None)


def audio(device):
    text = command("wpctl", "get-volume", "@DEFAULT_AUDIO_" + device + "@")
    match = re.fullmatch(r"Volume:\s+(\d+(?:\.\d+)?)(?:\s+(\[MUTED\]))?", text)
    if not match:
        return None, None
    return number(float(match[1]) * 100, 0, 1000), bool(match[2])


def stamp(value):
    if isinstance(value, str):
        try:
            dt = datetime.fromisoformat(value)
            if dt.tzinfo is not None:
                return int(dt.timestamp())
        except (ValueError, OverflowError, OSError):
            pass
    return None


def read_cache(path):
    try:
        with path.open("rb") as f:
            data = json.loads(f.read(256 * 1024))
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError, RecursionError):
        return {}


def quotas(cache, now):
    # Only numeric readings leave the machine. Never forward a cache or provider record.
    data = {"claude": None, "codex": None, "resets": None, "expires": None}
    doc = read_cache(cache / "dash-snapshot.json")
    updated = stamp(doc.get("updatedAt"))
    if (doc.get("version") != 1 or not isinstance(doc.get("items"), list)
            or updated is None or not -30 <= now - updated <= 600):
        return data
    for row in doc["items"]:
        if not isinstance(row, dict) or row.get("id") not in ("claude", "codex"):
            continue
        if row.get("error") is not False or row.get("balance") is not None:
            continue
        # 'remaining' only affects the plugin UI. The file always contains usedPercent.
        used, minutes, reset = number(row.get("percent")), row.get("windowMinutes"), stamp(row.get("resetsAt"))
        if (used is None or type(minutes) is not int or minutes < 1
                or (reset is not None and reset <= now)):
            continue
        name = row["id"]
        data[name] = used
        data[name + "_minutes"] = minutes
        data[name + "_reset"] = reset
        data[name + "_updated"] = updated

    if data["codex"] is None:
        return data
    # The compact snapshot has no free reset count. Extract only count and earliest expiry.
    extra = read_cache(cache / "codex-usage.json")
    if type(extra.get("cached_at")) not in (int, float) or not -30 <= now - extra["cached_at"] <= 600:
        return data
    provider = extra.get("data")
    if not isinstance(provider, dict) or provider.get("provider") != "codex":
        return data
    resets = provider.get("limitResets")
    if not isinstance(resets, dict) or resets.get("supported") is not True:
        return data
    count = resets.get("available")
    if type(count) is int and 0 <= count <= 1000:
        data["resets"] = count
        items = resets.get("items")
        if count and isinstance(items, list):
            data["expires"] = min((t for i in items if isinstance(i, dict)
                                   and (t := stamp(i.get("expiresAt"))) and t > now), default=None)
    return data


def sample():
    total0, idle0 = cpu_ticks()
    time.sleep(0.6)
    total1, idle1 = cpu_ticks()
    load = number(100 * (1 - (idle1 - idle0) / (total1 - total0))) if total1 > total0 else None
    mem = {line.split(":")[0]: int(line.split()[1]) for line in Path("/proc/meminfo").read_text().splitlines()
           if line.startswith(("MemTotal:", "MemAvailable:"))}
    ram = number(100 * (1 - mem["MemAvailable"] / mem["MemTotal"]))
    usage, degrees = gpu()
    volume, muted = audio("SINK")
    _, mic = audio("SOURCE")
    return dict(v=1, cpu=load, cpu_temp=temperature(), ram=ram, gpu=usage, gpu_temp=degrees,
                volume=volume, speaker_muted=muted, mic_muted=mic,
                **quotas(CACHE, time.time()))


def post(key, payload):
    # No redirects, proxies, server commands or URL logging. TLS uses the system CA store.
    conn = HTTPSConnection(HOST, timeout=5)
    try:
        conn.request("POST", "/api/webhook/" + key, json.dumps(payload, allow_nan=False),
                     {"Content-Type": "application/json"})
        response = conn.getresponse()
        if response.status != 200 or response.read(4096).lstrip().lower().startswith(b"<"):
            raise ValueError("Webhook response")
    finally:
        conn.close()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--key-file", type=Path, help="Private webhook ID file. Without this, print a local sample.")
    parser.add_argument("--once", action="store_true")
    args = parser.parse_args()
    if not args.key_file:
        print(json.dumps(sample(), indent=2, allow_nan=False))
        return
    info = args.key_file.stat()
    if info.st_uid != os.getuid() or not stat.S_ISREG(info.st_mode) or info.st_mode & 0o077:
        sys.exit("Use a private, owner-only webhook ID file")
    key = args.key_file.read_text().strip()
    if not re.fullmatch("[0-9a-f]{64}", key):
        sys.exit("Invalid webhook ID format")
    failures = 0
    while True:
        start = time.monotonic()
        try:
            post(key, sample())
            if failures:
                print("Home Assistant connection restored", flush=True)
            failures = 0
        except (OSError, HTTPException, ValueError) as exc:
            failures = min(failures + 1, 4)
            if failures == 1:
                print("Telemetry unavailable:", type(exc).__name__, file=sys.stderr)
        if args.once:
            sys.exit(int(bool(failures)))
        period = min(60, 10 * 2 ** max(0, failures - 1))
        time.sleep(max(1, period - (time.monotonic() - start)))


if __name__ == "__main__":
    main()
