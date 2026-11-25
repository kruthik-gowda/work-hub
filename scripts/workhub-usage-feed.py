#!/usr/bin/env python3
"""Official read-only Codex RPC or Claude status-line input -> allowlisted metadata.
No session files, auth files, Keychain entries, prompt text or transcript paths read.
Run manually for Codex; configure as a Claude statusLine command explicitly.
"""
import datetime
import json
import math
import os
import pathlib
import selectors
import signal
import subprocess
import sys
import tempfile
import time


def now_iso():
    return datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")


def number(value):
    return value if type(value) in (int, float) and math.isfinite(value) else None


def count(value):
    return value if type(value) is int and value >= 0 else None


def window(label, used, reset):
    used = number(used)
    if used is None or not 0 <= used <= 100:
        return None
    reset = number(reset)
    if reset is not None and reset <= time.time():
        return None
    result = {"label": label[:100], "usedPercent": used}
    if reset is not None:
        result["resetsAt"] = datetime.datetime.fromtimestamp(reset, datetime.timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")
    return result


def snapshot(provider):
    return {"schemaVersion": 1, "provider": provider, "recordedAt": now_iso(), "windows": [], "source": "Codex account RPC" if provider == "codex" else "Claude Code status-line (one session)"}


def claude(data):
    result = snapshot("claude")
    limits = data.get("rate_limits") or {}
    for key, label in (("five_hour", "5-hour allowance"), ("seven_day", "7-day allowance")):
        value = limits.get(key) or {}
        item = window(label, value.get("used_percentage"), value.get("resets_at"))
        if item:
            result["windows"].append(item)
    context = data.get("context_window") or {}
    for source, target in (("total_input_tokens", "inputTokens"), ("total_output_tokens", "outputTokens")):
        value = count(context.get(source))
        if value is not None:
            result[target] = value
    return result


def codex(executable):
    # CLI-owned sign-in is deliberately used only by this explicit user action.
    # Do not forward API keys, custom credential profiles, or cloud provider env.
    env = {k: os.environ[k] for k in ("HOME", "PATH", "USER", "TMPDIR", "LANG") if k in os.environ}
    proc = subprocess.Popen([executable, "app-server", "--listen", "stdio://"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=env, start_new_session=True)
    selector = selectors.DefaultSelector()
    selector.register(proc.stdout, selectors.EVENT_READ)
    buffer = bytearray()
    total = 0

    def send(method, request_id=None, params=None):
        body = {"method": method}
        if request_id is not None:
            body["id"] = request_id
        if params is not None:
            body["params"] = params
        proc.stdin.write(json.dumps(body).encode() + b"\n")
        proc.stdin.flush()

    def receive(request_id):
        nonlocal total
        deadline = time.monotonic() + 25
        while time.monotonic() < deadline:
            if b"\n" in buffer:
                line, _, rest = buffer.partition(b"\n")
                buffer[:] = rest
                item = json.loads(line)
                if item.get("id") == request_id:
                    return item
                continue
            if not selector.select(max(0, deadline - time.monotonic())):
                break
            chunk = os.read(proc.stdout.fileno(), 8192)
            total += len(chunk)
            if not chunk or total > 2_000_000:
                break
            buffer.extend(chunk)
        raise RuntimeError("Codex usage read timed out or exceeded its response limit.")

    try:
        send("initialize", 1, {"clientInfo": {"name": "workhub_usage", "title": "Work Hub Usage", "version": "0.4.0"}})
        if "error" in receive(1):
            raise RuntimeError("This Codex CLI does not support the required handshake.")
        send("initialized")
        send("account/rateLimits/read", 2)
        reply = receive(2)
        if "error" in reply:
            raise RuntimeError("Codex usage is unavailable. Sign in using Codex itself, then retry. No account was changed.")
        result = snapshot("codex")
        payload = reply.get("result") or {}
        buckets = payload.get("rateLimitsByLimitId") or {"codex": payload.get("rateLimits") or {}}
        for key, bucket in buckets.items():
            for field, suffix in (("primary", "primary"), ("secondary", "secondary")):
                value = bucket.get(field) or {}
                label = str(bucket.get("limitName") or key) + " · " + suffix
                minutes = count(value.get("windowDurationMins"))
                if minutes:
                    label += " (" + str(minutes) + " min)"
                item = window(label, value.get("usedPercent"), value.get("resetsAt"))
                if item and len(result["windows"]) < 8:
                    result["windows"].append(item)
        send("account/usage/read", 3)
        usage = receive(3).get("result") or {}
        lifetime = count((usage.get("summary") or {}).get("lifetimeTokens"))
        if lifetime is not None:
            result["lifetimeTokens"] = lifetime
        return result
    finally:
        selector.close()
        try:
            os.killpg(proc.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        try:
            proc.wait(timeout=3)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            proc.wait()
        proc.stdin.close()
        proc.stdout.close()


def save(result):
    folder = pathlib.Path.home() / "Library/Application Support/WorkHub"
    if folder.is_symlink():
        raise RuntimeError("Refusing a linked usage directory.")
    folder.mkdir(parents=True, exist_ok=True, mode=0o700)
    folder.chmod(0o700)
    target = folder / ("usage-" + result["provider"] + ".json")
    if target.is_symlink():
        raise RuntimeError("Refusing a linked usage file.")
    fd, temporary = tempfile.mkstemp(dir=folder, prefix=".usage-")
    try:
        with os.fdopen(fd, "w") as stream:
            json.dump(result, stream)
        os.replace(temporary, target)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


if __name__ == "__main__":
    def terminate(signum, frame):
        raise SystemExit(128 + signum)
    signal.signal(signal.SIGTERM, terminate)
    try:
        if len(sys.argv) == 3 and sys.argv[1] == "--codex":
            value = codex(sys.argv[2])
        elif len(sys.argv) == 1:
            raw = sys.stdin.buffer.read(1_000_001)
            if len(raw) > 1_000_000:
                raise RuntimeError("Status-line payload too large.")
            value = claude(json.loads(raw))
        else:
            raise RuntimeError("Usage: workhub-usage-feed.py [--codex /absolute/path/to/codex]")
        save(value)
        # Intentionally no model/account identity, source text or provider errors.
        print("Work Hub usage updated")
    except Exception:
        print("Work Hub usage unavailable; check the supported CLI sign-in/setup.", file=sys.stderr)
        sys.exit(1)
