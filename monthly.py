"""Emit this Mac's observed daily, rolling week and UTC-month usage. No conversation data leaves this process."""
from datetime import datetime, timezone
import json
from pathlib import Path
import runpy
import sys

try:
    from compression import zstd
except ImportError:  # Older system Python cannot safely total a compressed month.
    zstd = None

MAX = 2**63 - 1


def valid(value):
    return type(value) is int and 0 <= value <= MAX


def records(root, start, codex):
    for path in root.rglob("*.jsonl*"):
        if not path.name.endswith((".jsonl", ".jsonl.zst")) or path.is_symlink():
            continue
        if not path.is_file() or path.stat().st_mtime < start:
            continue
        if path.suffix == ".zst" and not zstd:
            raise OSError("Missing compression support")
        reader = zstd.open if path.suffix == ".zst" else open
        with reader(path, "rb") as stream:
            for line in stream:
                # Skip large chat and tool records before parsing their contents.
                if codex:
                    if b'"session_meta"' not in line[:160] and b'"token_count"' not in line[:256]:
                        continue
                elif b'"usage"' not in line or b'"assistant"' not in line:
                    continue
                try:
                    row = json.loads(line)
                except (ValueError, RecursionError):  # An active file may end mid-write.
                    continue
                if isinstance(row, dict):
                    yield path, row


def timestamp(row):
    value = row.get("timestamp")
    if isinstance(value, str):
        try:
            date = datetime.fromisoformat(value.replace("Z", "+00:00"))
            if date.tzinfo is not None:
                return date.timestamp()
        except (ValueError, OverflowError):
            pass
    return -1


def codex_events(home, start, end):
    events = {}
    for folder in ("sessions", "archived_sessions"):
        previous_path = session = None
        for path, row in records(home / ".codex" / folder, start, True):
            if previous_path != path:
                previous_path = path
                session = path.name.split(".jsonl")[0]
            payload = row.get("payload")
            if not isinstance(payload, dict):
                continue
            if row.get("type") == "session_meta" and isinstance(payload.get("id"), str):
                session = payload["id"]
                continue
            if row.get("type") != "event_msg" or payload.get("type") != "token_count":
                continue
            info = payload.get("info")
            if not isinstance(info, dict):
                continue
            total, last = info.get("total_token_usage"), info.get("last_token_usage")
            if not isinstance(total, dict) or not isinstance(last, dict):
                continue
            cumulative, count = total.get("total_tokens"), last.get("total_tokens")
            if not valid(cumulative) or not valid(count) or not 0 < count <= cumulative:
                continue
            stamp = timestamp(row)
            if not 0 <= stamp <= end:
                continue
            # The same counter can recur at a later time on a limits-only refresh.
            # Keep the earliest record, including the previous month for rollover.
            # Count the last request only, never inherited context from a parent.
            key = (session, cumulative)
            if key not in events or stamp < events[key][0]:
                events[key] = stamp, count
    return events.values()


def claude_events(home, start, end):
    events = {}
    for _, row in records(home / ".claude" / "projects", start, False):
        if row.get("type") != "assistant" or row.get("isApiErrorMessage"):
            continue
        message = row.get("message")
        if not isinstance(message, dict) or not isinstance(message.get("usage"), dict):
            continue
        key = message.get("id") or row.get("requestId")
        stamp = timestamp(row)
        if not isinstance(key, str) or not key or not 0 <= stamp <= end:
            continue
        usage = message["usage"]
        parts = [usage.get("input_tokens"), usage.get("output_tokens"),
                 usage.get("cache_creation_input_tokens", 0), usage.get("cache_read_input_tokens", 0)]
        if not all(map(valid, parts)):
            continue
        # Streaming blocks can repeat one response with increasing output.
        first, count = events.get(key, (stamp, 0))
        events[key] = min(first, stamp), max(count, sum(parts))
    return events.values()


def collect(home, now, enabled=("Codex", "Claude")):
    now = now.astimezone(timezone.utc)
    start = now.replace(day=1, hour=0, minute=0, second=0, microsecond=0).timestamp()
    # A naive midnight uses the system offset at midnight, including on DST days.
    day = datetime.combine(now.astimezone().date(), datetime.min.time()).timestamp()
    week = now.timestamp() - 7 * 86400
    report = {"month": now.strftime("%Y-%m")}
    for name, read in [("codex", codex_events), ("claude", claude_events)]:
        if name.capitalize() not in enabled:
            continue
        try:
            amount = latest = today = trailing = 0
            for stamp, count in read(home, min(start, week), now.timestamp()):
                if stamp >= week:
                    trailing += count
                if stamp >= day:
                    today += count
                if stamp >= start and count:
                    amount += count
                    latest = max(latest, stamp)
            if (amount or trailing) and trailing <= MAX:
                report[name + "Windows"] = {"dayStart": day, "today": today, "week": trailing}
            if 0 < amount <= MAX:
                report[name] = amount
                report[name + "Last"] = latest
        except (OSError, EOFError, zstd.ZstdError if zstd else OSError):
            continue  # A failed source should not erase the other provider's data.
    return report


if __name__ == "__main__":
    helper = runpy.run_path(str(Path(__file__).with_name("check-usage.py")))
    required = "--selected" in sys.argv[1:]
    home = helper["HOME"] if required else Path.home()
    enabled = helper["enabled_providers"](home, required=required)
    print(json.dumps(collect(home, datetime.now(timezone.utc), enabled)))
