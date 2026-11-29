#!/usr/bin/env python3
"""Meldet der Notch-Insel, wenn Claude Code oder Codex mit einer Antwort fertig ist.

Nur wenn die Antwort mindestens eine Minute gedauert hat, sonst ploppt bei jeder kurzen Antwort etwas auf.
Schreibt eine Zeile nach ~/Library/Application Support/Notch Island/meldungen.jsonl, die Insel zeigt sie sofort.

Claude Code (Stop-Hook in ~/.claude/settings.json):
    fertig_meldung.py claude            (Hook-Daten kommen über stdin)
Codex (notify in ~/.codex/config.toml):
    fertig_meldung.py codex                              (Codex hängt die Daten als letztes Argument an)
    fertig_meldung.py codex -- <alter notify-Befehl …>   (hattest du schon einen notify-Befehl, wird er unverändert weiter aufgerufen)
"""
import json
import os
import subprocess
import sys
from datetime import datetime, timezone
from glob import glob

MIN_SECONDS = 60
NOTES = os.environ.get("NOTCH_NOTES") or os.path.expanduser("~/Library/Application Support/Notch Island/meldungen.jsonl")


def ts(s):
    try:
        return datetime.fromisoformat(s.replace("Z", "+00:00"))
    except Exception:
        return None


def dauer(sec):
    m = int(round(sec / 60))
    return f"{m} Min." if m < 60 else f"{m // 60} h {m % 60:02d} Min."


def melden(titel, text, app):
    os.makedirs(os.path.dirname(NOTES), exist_ok=True)
    line = json.dumps({"titel": titel, "text": text, "art": "fertig", "app": app}, ensure_ascii=False)
    with open(NOTES, "a", encoding="utf-8") as f:
        f.write(line + "\n")


def ordner(cwd):
    return os.path.basename(os.path.normpath(cwd)) if cwd else ""


# ---------- Claude Code ----------

def claude_start(transcript):
    """Zeitpunkt der letzten echten Nachricht vom Nutzer (nicht Tool-Ergebnisse)."""
    start = None
    with open(transcript, encoding="utf-8") as f:
        for line in f:
            try:
                d = json.loads(line)
            except Exception:
                continue
            if d.get("type") != "user" or d.get("isMeta") or d.get("isSidechain"):
                continue
            c = (d.get("message") or {}).get("content")
            echt = isinstance(c, str) or (isinstance(c, list) and any(x.get("type") == "text" for x in c if isinstance(x, dict)))
            if echt and not any(isinstance(x, dict) and x.get("type") == "tool_result" for x in (c if isinstance(c, list) else [])):
                start = ts(d.get("timestamp", "")) or start
    return start


def claude():
    data = json.load(sys.stdin)
    tr = data.get("transcript_path")
    if not tr or not os.path.exists(tr):
        return
    start = claude_start(tr)
    if not start:
        return
    sec = (datetime.now(timezone.utc) - start).total_seconds()
    if sec < MIN_SECONDS:
        return
    wo = ordner(data.get("cwd", ""))
    melden("Claude ist fertig", " · ".join(x for x in [wo, dauer(sec)] if x), "claude")


# ---------- Codex ----------

def codex_start(thread_id, turn_id):
    files = glob(os.path.expanduser(f"~/.codex/sessions/*/*/*/rollout-*{thread_id}.jsonl")) if thread_id else []
    if not files:
        return None
    start = None
    with open(max(files, key=os.path.getmtime), encoding="utf-8") as f:
        for line in f:
            try:
                d = json.loads(line)
            except Exception:
                continue
            p = d.get("payload") or {}
            if d.get("type") == "event_msg" and isinstance(p, dict) and p.get("type") == "task_started":
                tid = (p.get("turn_attribution") or {}).get("turn_id") or p.get("turn_id")
                if not turn_id or tid == turn_id or start is None:
                    start = ts(d.get("timestamp", "")) or start
                if turn_id and tid == turn_id:
                    break
    return start


def codex(args):
    payload = args[-1] if args else "{}"
    # 1. vorhandenen notify-Befehl unverändert weiter aufrufen
    if "--" in args:
        old = args[args.index("--") + 1:-1]
        if old:
            try:
                subprocess.Popen(old + [payload], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                 stderr=subprocess.DEVNULL, start_new_session=True)
            except Exception:
                pass
    # 2. Insel benachrichtigen
    try:
        data = json.loads(payload)
    except Exception:
        return
    if data.get("type") != "agent-turn-complete":
        return
    start = codex_start(data.get("thread-id", ""), data.get("turn-id", ""))
    if not start:
        return
    sec = (datetime.now(timezone.utc) - start).total_seconds()
    if sec < MIN_SECONDS:
        return
    melden("Codex ist fertig", " · ".join(x for x in [ordner(data.get("cwd", "")), dauer(sec)] if x), "codex")


if __name__ == "__main__":
    try:
        mode = sys.argv[1] if len(sys.argv) > 1 else ""
        if mode == "claude":
            claude()
        elif mode == "codex":
            codex(sys.argv[2:])
    except Exception:
        pass  # nie einen Hook oder Codex blockieren
    sys.exit(0)
