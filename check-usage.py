"""Read provider plan and allowance data through trusted local CLIs."""
from datetime import datetime, timezone
import hashlib
import json
import math
import os
import pwd
from pathlib import Path
import queue
import stat
import subprocess
import sys
import tempfile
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


def quota_fields(limits):
    if not isinstance(limits, dict) or "rateLimits" not in limits:
        return {}
    default = limits["rateLimits"] or {}
    if not isinstance(default, dict):
        return {}
    limit_id = default.get("limitId") or "codex"
    if not isinstance(limit_id, str):
        return {}
    meters = limits.get("rateLimitsByLimitId") or {limit_id: default}
    if not isinstance(meters, dict):
        return {}
    quotas = []
    for key, meter in sorted(meters.items(), key=lambda item: (item[0] != "codex", item[0])):
        if not isinstance(meter, dict):
            return {}
        for slot in ("primary", "secondary"):
            window = meter.get(slot)
            if window is None:
                continue
            if not isinstance(window, dict):
                return {}
            used = window.get("usedPercent")
            if type(used) not in (int, float) or not 0 <= used <= 100 or int(used) != used:
                return {}
            duration = window.get("windowDurationMins")
            reset = window.get("resetsAt")
            if duration is not None and (type(duration) is not int or not 0 <= duration < 2**63):
                return {}
            if reset is not None and (type(reset) not in (float, int) or not 0 <= reset < 2**63):
                return {}
            if meter.get("limitName") is not None and not isinstance(meter["limitName"], str):
                return {}
            quotas.append({
                "usedPercent": int(used),
                "windowDurationMins": duration,
                "resetsAt": reset,
                "meter": (meter.get("limitName") or key) if key != "codex" else None,
            })
    return {"planType": codex_plan(limits), "quotas": quotas}


def token_fields(usage):
    if not isinstance(usage, dict):
        return {}
    buckets = usage.get("dailyUsageBuckets")
    if not isinstance(buckets, list):
        return {}
    counts = []
    for bucket in buckets:
        if not isinstance(bucket, dict) or not isinstance(bucket.get("startDate"), str):
            return {}
        tokens = bucket.get("tokens")
        if type(tokens) is not int or not 0 <= tokens < 2**63:
            return {}
        counts.append({"startDate": bucket["startDate"], "tokens": tokens})
    return {"buckets": counts}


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
                    except (ValueError, RecursionError):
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
                if isinstance(message, dict) and type(message.get("id")) is int and message["id"] in pending:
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
            # The two requests succeed independently. Only publish a plan with
            # a complete quota response, even if a later window is malformed.
            result = quota_fields(replies.get(2))
            result.update(token_fields(replies.get(3)))
            return result
        finally:
            if server.poll() is None:
                server.kill()


HOME = Path(pwd.getpwuid(os.getuid()).pw_dir)
LIMITS = HOME / "Library/Application Support/Codex Usage Monitor/claude-limits.json"


GROK = LIMITS.with_name("grok.json")


def grok_reading(data, now):
    if not isinstance(data, dict):
        return None
    stamp = data.get("observedAt")
    if type(stamp) not in (int, float) or not now - 600 < stamp <= now:
        return None
    for key, maximum in (("cursor", 2**53-1), ("build", 2**53-1), ("used", 100)):
        if key == "build" and key in data and data[key] is None:
            continue
        if type(data.get(key)) is not int or not 0 <= data[key] <= maximum:
            return None
    try:
        reset = datetime.strptime(data["reset"], "%b %d, %Y").replace(tzinfo=timezone.utc)
    except (KeyError, TypeError, ValueError):
        return None
    if not -86400 < reset.timestamp() - now <= 8 * 86400:
        return None
    plan = data.get("plan")
    plans = ("Free", "Hobby", "Pro", "Pro+", "Super", "Ultra", "Teams", "Business", "Enterprise")
    month = time.strftime("%Y-%m", time.gmtime(stamp))
    return dict(observedAt=stamp, cursorTokens=data["cursor"], buildTokens=data["build"],
                plan=plan if plan in plans else None,
                tokenMonth=month if data.get("month") == month else None,
                quotas=[dict(meter="Grok shared", windowDurationMins=10080,
                             usedPercent=data["used"], resetDay=reset.strftime("%b %d, %Y UTC"))])


CLAUDE_DASHBOARD = LIMITS.with_name("claude-dashboard.json")


def claude_dashboard(data, now):
    if not isinstance(data, dict):
        return None
    stamp = data.get("observedAt")
    limits = data.get("claude")
    if (type(stamp) not in (int, float) or not now - 600 < stamp <= now
            or not isinstance(limits, dict) or set(limits) != {"five_hour", "seven_day"}):
        return None
    quotas = []
    for name, minutes in (("five_hour", 300), ("seven_day", 10080)):
        value = limits[name]
        if not isinstance(value, dict) or set(value) - {"used_percentage", "resets_at"}:
            return None
        used = value.get("used_percentage")
        reset = value.get("resets_at")
        if type(used) is not int or not 0 <= used <= 100:
            return None
        if reset is not None:
            if type(reset) is not int or reset > stamp + minutes * 60 + 3600:
                return None
            if reset <= now:
                continue
        quotas.append(dict(usedPercent=used, windowDurationMins=minutes, resetsAt=reset))
    if quotas:
        plan = data.get("plan")
        plans = ("Free", "Pro", "Max", "Max 5x", "Max 20x", "Team", "Enterprise")
        return dict(observedAt=stamp, quotas=quotas, source="Brave",
                    plan=plan if plan in plans else None)


def merge_dashboard(rows, name, report):
    if not report:
        return
    row = next((p for p in rows if p["name"] == name), None)
    if row is None:
        row = {"name": name, "quotas": []}
        rows.append(row)
    if report.get("dashboardUnavailable"):
        if row["quotas"]:
            return
    elif "plan" in row:
        # Browser and CLI accounts can differ.
        row["cliPlan"] = row.pop("plan")
    row.update(report)


def read_dashboard(path, parse, *, strict_modes=False):
    try:
        directory = path.parent.lstat()
        if (not stat.S_ISDIR(directory.st_mode) or directory.st_uid != os.getuid()
                or directory.st_mode & 0o077
                or (strict_modes and stat.S_IMODE(directory.st_mode) != 0o700)):
            return {"dashboardUnavailable": True}
        with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)) as f:
            info = os.fstat(f.fileno())
            if (stat.S_ISREG(info.st_mode) and info.st_uid == os.getuid()
                    and not info.st_mode & 0o077 and info.st_size <= 1024
                    and (not strict_modes or stat.S_IMODE(info.st_mode) == 0o600)):
                return parse(json.load(f), time.time()) or {"dashboardUnavailable": True}
    except FileNotFoundError:
        return None
    except (OSError, ValueError, RecursionError):
        pass
    return {"dashboardUnavailable": True}


def find_agent(name):
    for prefix in (HOME / ".local", Path("/opt/homebrew"), Path("/usr/local")):
        target = trusted_executable(prefix / "bin" / name, prefix)
        try:
            if target and all(safe_permissions(parent) for parent in prefix.parents):
                return target
        except OSError:
            continue
    return None


def agent_plan(provider, reply):
    if provider == "Claude":
        if reply.get("loggedIn") is not True:
            return None
        tier = reply.get("subscriptionType")
        allowed = ("Free", "Pro", "Max", "Team", "Enterprise")
    else:
        tier = reply.get("subscriptionTier")
        allowed = ("Hobby", "Free", "Pro", "Pro+", "Ultra", "Teams", "Business", "Enterprise")
    if isinstance(tier, str):
        return next((item for item in allowed if item.lower() == tier.lower()), None)


def clean_limits(limits, now):
    sanitized = {}
    if not isinstance(limits, dict):
        return sanitized
    for key in ("five_hour", "seven_day", "spend_limit"):
        value = limits.get(key)
        if not isinstance(value, dict):
            continue
        used, reset = value.get("used_percentage"), value.get("resets_at")
        if not (type(used) in (int, float) and 0 <= used <= 100
                and type(reset) in (int, float) and now < reset < now + 366 * 86400):
            continue
        # Round consumption up so the remaining allowance isn't overstated.
        quota = {"used_percentage": math.ceil(used), "resets_at": reset}
        if key == "spend_limit":
            period = value.get("period")
            if period not in ("daily", "weekly", "monthly"):
                continue
            quota["period"] = period
        sanitized[key] = quota
    return sanitized


def claude_quotas(limits, now):
    minutes = {"five_hour": 300, "seven_day": 10080}
    quotas = []
    for key, value in clean_limits(limits, now).items():
        quota = {"usedPercent": value["used_percentage"], "windowDurationMins": minutes.get(key),
                 "resetsAt": value["resets_at"]}
        if key == "spend_limit":
            quota.update(meter="Spend", period=value["period"])
        quotas.append(quota)
    return quotas


def account_key(reply):
    email, org = reply.get("email"), reply.get("orgId")
    if reply.get("loggedIn") is True and all(isinstance(v, str) and v.strip() for v in (email, org)):
        return hashlib.sha256(json.dumps([email, org]).encode()).hexdigest()


def store_limits(path, payload, now, account):
    key = account_key(account)
    if not key:
        return
    limits = payload.get("rate_limits") if isinstance(payload, dict) else None
    # Only emit the fields we understand, never the original status line input.
    sanitized = clean_limits(limits, now)
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    directory = path.parent.lstat()
    if not (stat.S_ISDIR(directory.st_mode) and directory.st_uid == os.getuid()
            and not directory.st_mode & 0o077):
        return
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as stream:
        try:
            json.dump({"account": key, "observedAt": now, "limits": sanitized}, stream)
            stream.flush()
            os.replace(stream.name, path)
        finally:
            Path(stream.name).unlink(missing_ok=True)


def load_limits(path, now, account):
    key = account_key(account)
    if not key:
        return None, []
    try:
        with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)) as stream:
            info = os.fstat(stream.fileno())
            if (stat.S_ISREG(info.st_mode) and info.st_uid == os.getuid()
                    and not info.st_mode & 0o077 and info.st_size <= 4096):
                data = json.load(stream)
                observed = data.get("observedAt") if isinstance(data, dict) else None
                if type(observed) in (int, float) and now - 600 < observed <= now and data.get("account") == key:
                    return observed, claude_quotas(data.get("limits"), now)
    except (OSError, ValueError, RecursionError):
        pass
    return None, []


def status(executable, arguments):
    output = subprocess.run(
        [executable, *arguments], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL, cwd="/", env=dict(cli_environment(), HOME=str(HOME)),
        timeout=5, check=True,
    )
    reply = json.loads(output.stdout)
    return reply


def enabled_providers(home=HOME, *, required=False):
    path = home / "Library/Application Support/Codex Usage Monitor/enabled-providers.json"
    known = ["Codex", "Claude", "Cursor"]
    selection = read_dashboard(path, lambda value, now: value, strict_modes=True)
    if selection is None and not required:
        return known  # Legacy installs without preferences.
    if isinstance(selection, list) and selection == [name for name in known if name in selection]:
        return selection
    return []


def discover(codex, enabled=("Claude", "Cursor"), issues=None):
    if issues is None:
        issues = {}
    providers = [{"name": "Codex", "quotas": []}] if codex else []
    for name, binary, arguments in (
        ("Claude", "claude", ["auth", "status", "--json"]),
        ("Cursor", "cursor-agent", ["about", "--format", "json"]),
    ):
        if name not in enabled:
            continue
        issues[name] = "setup"
        executable = find_agent(binary)
        if not executable and not any((root / (name + ".app")).is_dir()
                                      for root in (Path("/Applications"), HOME / "Applications")):
            continue
        entry = {"name": name, "quotas": []}
        providers.append(entry)
        if not executable:
            continue
        try:
            issues[name] = "retry"
            try:
                reply = status(executable, arguments)
            except subprocess.CalledProcessError as error:
                # Some versions exit nonzero even for a structured signed-out reply.
                reply = json.loads(error.stdout or "{}")
                if name == "Claude" and isinstance(reply, dict) and reply.get("loggedIn") is False:
                    issues[name] = "signedOut"
                continue
            if not isinstance(reply, dict):
                continue
            if name == "Claude" and reply.get("loggedIn") is False:
                issues[name] = "signedOut"
                continue
            if name == "Cursor" or reply.get("loggedIn") is True:
                issues[name] = "setup"
            if plan := agent_plan(name, reply):
                entry["plan"] = plan
            if name == "Claude" and reply.get("loggedIn") is True:
                observed, quotas = load_limits(LIMITS, time.time(), reply)
                if quotas:
                    entry.update(observedAt=observed, quotas=quotas)
        except (OSError, ValueError, subprocess.SubprocessError, RecursionError):
            continue
    return providers


def codex_issue(executable, result):
    if not executable:
        return "setup"
    if "quotas" in result:
        return "noLimits"
    try:
        status = subprocess.run(
            [executable, "login", "status"], cwd=str(HOME), env=dict(cli_environment(), HOME=str(HOME)),
            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, timeout=5,
        )
        if status.returncode == 1 and status.stderr.strip().lower() == b"not logged in":
            return "signedOut"
    except (OSError, subprocess.SubprocessError):
        pass
    return "retry"


def sign_in(name, enabled):
    if name not in enabled or name not in ("Claude", "Codex"):
        return False
    executable = find_codex() if name == "Codex" else find_agent("claude")
    if not executable:
        return False
    arguments = ["login"] if name == "Codex" else ["auth", "login"]
    try:
        return subprocess.run(
            [executable, *arguments], cwd=str(HOME), env=dict(cli_environment(), HOME=str(HOME)),
            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            timeout=180,
        ).returncode == 0
    except (OSError, subprocess.SubprocessError):
        return False


if __name__ == "__main__":
    if sys.argv[1:2] == ["--sign-in"]:
        ok = len(sys.argv) == 3 and sign_in(sys.argv[2], enabled_providers(required=True))
        sys.exit(0 if ok else 1)
    enabled = enabled_providers(required="--selected" in sys.argv[1:] or "--claude-statusline" in sys.argv[1:])
    if sys.argv[1:] == ["--claude-statusline"]:
        if "Claude" not in enabled:
            sys.exit(0)
        if os.environ.get("CLAUDE_CONFIG_DIR", str(HOME / ".claude")) != str(HOME / ".claude"):
            sys.exit(0)
        try:
            payload = json.loads(sys.stdin.buffer.read(1024 * 1024))
            executable = find_agent("claude")
            if executable:
                reply = status(executable, ["auth", "status", "--json"])
                if isinstance(reply, dict):
                    store_limits(LIMITS, payload, time.time(), reply)
        except (OSError, ValueError, RecursionError, subprocess.SubprocessError):
            pass
        sys.exit(0)
    executable = find_codex() if "Codex" in enabled else None
    try:
        result = read_usage(executable) if executable else {}
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        result = {}
    issues = {}
    if "Codex" in enabled and not result.get("quotas"):
        issues["Codex"] = codex_issue(executable, result)
    result["providers"] = discover(bool(executable), enabled, issues)
    if "Claude" in enabled:
        merge_dashboard(result["providers"], "Claude", read_dashboard(CLAUDE_DASHBOARD, claude_dashboard))
    if "Cursor" in enabled:
        merge_dashboard(result["providers"], "Cursor", read_dashboard(GROK, grok_reading))
    for row in result["providers"]:
        if row.get("quotas"):
            issues.pop(row["name"], None)
        elif row.get("dashboardUnavailable") and issues.get(row["name"]) != "signedOut":
            issues[row["name"]] = "dashboard"
    if issues:
        result["issues"] = issues
    json.dump(result, sys.stdout)
