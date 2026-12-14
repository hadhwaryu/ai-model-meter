"""Fetch quota windows and daily usage through the signed-in Codex app server."""
import json
import os
from pathlib import Path
import queue
import stat
import subprocess
import sys
import threading
import time


def safe_permissions(path):
    info = path.stat()
    # macOS wheel and admin manage system and Homebrew directories.
    return (info.st_uid in (0, os.getuid()) and not info.st_mode & stat.S_IWOTH
            and (not info.st_mode & stat.S_IWGRP or info.st_gid in (0, 80)))


def trusted_executable(candidate, prefix):
    try:
        if not prefix.is_absolute() or prefix.resolve(strict=True) != prefix:
            return None
        target = candidate.resolve(strict=True)
        target.relative_to(prefix)
        if not target.is_file() or not os.access(target, os.X_OK):
            return None
        current = target
        while True:
            if not safe_permissions(current):
                return None
            if current == prefix:
                return target
            current = current.parent
    except (OSError, RuntimeError, ValueError):
        return None


def find_codex():
    bundle = Path("/Applications/ChatGPT.app")
    for prefix, relative in (
        (bundle, "Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"),
        (Path("/opt/homebrew"), "bin/codex"),
        (Path("/usr/local"), "bin/codex"),
    ):
        target = trusted_executable(prefix / relative, prefix)
        if target and all(safe_permissions(parent) for parent in prefix.parents):
            return target
    return None


def cli_environment():
    env = {key: os.environ[key] for key in ("HOME", "USER", "LANG", "TMPDIR", "CODEX_HOME")
           if key in os.environ}
    env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
    return env


def codex_plan(limits):
    meter = (limits.get("rateLimitsByLimitId") or {}).get("codex") or {}
    default = limits.get("rateLimits") or {}
    plan = meter.get("planType") if meter.get("limitId") in (None, "codex") else None
    if not plan and default.get("limitId") in (None, "codex"):
        plan = default.get("planType")
    if isinstance(plan, str) and 0 < len(plan) <= 48 and plan.isascii() and plan.replace("_", "").isalnum():
        return plan.lower()
    return None


def read_usage(executable):
    with subprocess.Popen(
        [executable, "app-server", "--listen", "stdio://"],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        text=True, cwd=Path.home(), env=cli_environment(),
    ) as server:
        messages = queue.Queue()

        def receive():
            try:
                for line in server.stdout:
                    try:
                        messages.put(json.loads(line))
                    except json.JSONDecodeError:
                        continue
            finally:
                messages.put(None)

        def send(method, request_id=None, params=None):
            message = {"method": method}
            if request_id is not None:
                message["id"] = request_id
            if params is not None:
                message["params"] = params
            server.stdin.write(json.dumps(message) + "\n")
            server.stdin.flush()

        def receive_until(pending, deadline):
            replies = {}
            while pending:
                timeout = deadline - time.monotonic()
                if timeout <= 0:
                    break
                try:
                    message = messages.get(timeout=timeout)
                except queue.Empty:
                    break
                if message is None:
                    break
                if isinstance(message, dict) and message.get("id") in pending:
                    request_id = message["id"]
                    replies[request_id] = message.get("result")
                    pending.remove(request_id)
            return replies

        threading.Thread(target=receive, daemon=True).start()
        try:
            deadline = time.monotonic() + 15
            send("initialize", 1, {"clientInfo": {"name": "mac_usage_monitor", "version": "1.0.0"}})
            if receive_until({1}, deadline).get(1) is None:
                return {}
            send("initialized")
            send("account/rateLimits/read", 2)
            send("account/usage/read", 3)
            replies = receive_until({2, 3}, deadline)
            result = {}
            limits = replies.get(2)
            if limits is not None and "rateLimits" in limits:
                default = limits["rateLimits"] or {}
                meters = limits.get("rateLimitsByLimitId") or {default.get("limitId") or "codex": default}
                result["planType"] = codex_plan(limits)
                result["quotas"] = []
                for key, meter in sorted(meters.items(), key=lambda item: (item[0] != "codex", item[0])):
                    for slot in ("primary", "secondary"):
                        if window := meter.get(slot):
                            result["quotas"].append({
                                "usedPercent": window["usedPercent"],
                                "windowDurationMins": window.get("windowDurationMins"),
                                "resetsAt": window.get("resetsAt"),
                                "meter": (meter.get("limitName") or key) if key != "codex" else None,
                            })
            usage = replies.get(3)
            if usage is not None and isinstance(usage.get("dailyUsageBuckets"), list):
                result["buckets"] = usage["dailyUsageBuckets"]
            return result
        finally:
            if server.poll() is None:
                server.kill()


if __name__ == "__main__":
    try:
        executable = find_codex()
        result = read_usage(executable) if executable else {}
    except (OSError, ValueError, KeyError, TypeError):
        result = {}
    json.dump(result, sys.stdout)
