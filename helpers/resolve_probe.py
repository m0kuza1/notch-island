"""Liest aus dem laufenden DaVinci Resolve Projekt, Timeline und Render-Status.

Läuft dauerhaft neben der Notch-App. Pro Zeile "poll" auf stdin kommt eine Zeile JSON
auf stdout zurück. Die Verbindung zu Resolve wird nur einmal aufgebaut und bei Bedarf erneuert.
"""
import json
import sys

MODULES = "/Library/Application Support/Blackmagic Design/DaVinci Resolve/Developer/Scripting/Modules"
sys.path.append(MODULES)

resolve = None


def connect():
    global resolve
    try:
        import DaVinciResolveScript as drs  # noqa: E402
        resolve = drs.scriptapp("Resolve")
    except Exception:
        resolve = None
    return resolve


def poll():
    for attempt in range(2):
        r = resolve or connect()
        if r is None:
            return {"ok": False}
        try:
            pm = r.GetProjectManager()
            p = pm.GetCurrentProject() if pm else None
            if p is None:
                return {"ok": True, "project": None}
            tl = p.GetCurrentTimeline()
            return {
                "ok": True,
                "project": p.GetName(),
                "timeline": tl.GetName() if tl else None,
                "rendering": bool(p.IsRenderingInProgress()),
                "page": r.GetCurrentPage(),
            }
        except Exception:
            # Resolve wurde neu gestartet: Verbindung verwerfen und einmal neu versuchen
            globals()["resolve"] = None
    return {"ok": False}


for line in sys.stdin:
    if line.strip() == "poll":
        sys.stdout.write(json.dumps(poll(), ensure_ascii=False) + "\n")
        sys.stdout.flush()
