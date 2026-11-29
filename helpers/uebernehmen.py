"""Trägt bestätigte, automatisch erkannte Zeiten in eine tracking-data.json ein.

Eingabe (stdin, JSON):
  {"file": "/…/tracking-data.json", "month": "2026-11", "client": "Studio Nord", "hourly_rate": 85,
   "entries": [{"project": "Imagefilm", "minutes": 90, "block_ids": ["a1b2c3"]}]}

Gibt es die Datei noch nicht, wird sie angelegt. Der Stundensatz aus config.json (hourly_rate) gilt vor dem in der Datei.

Schutz vor Doppelungen: Jede Block-Nummer darf in der Datei nur einmal vorkommen. Bereits
eingetragene Nummern werden übersprungen. Format der Datei (Einrückung, Umlaute, Zeilenende)
bleibt erhalten, geschrieben wird atomar über eine temporäre Datei.

Ausgabe (stdout, JSON): {"ok": true, "added": [...], "skipped": [...], "total_hours": 23.5}
"""
import json
import os
import sys
import tempfile


def main():
    req = json.load(sys.stdin)
    path = req["file"]
    month = req["month"]
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            raw = f.read()
        data = json.loads(raw)
    else:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        raw = "\n"
        data = {"client_info": {"name": req.get("client", ""), "hourly_rate": req.get("hourly_rate") or 0}, "months": {}}
    rate = float(req.get("hourly_rate") or data.get("client_info", {}).get("hourly_rate") or 0)
    months = data.setdefault("months", {})
    m = months.get(month)
    if m is None:
        m = {"status": "in_progress", "total_hours_actual": 0.0, "total_amount": 0.0, "entries_actual": []}
        months[month] = m
    entries = m.setdefault("entries_actual", [])

    seen = set()
    for mm in months.values():
        for e in mm.get("entries_actual", []) or []:
            for b in e.get("block_ids", []) or []:
                seen.add(b)

    added, skipped, add_minutes = [], [], 0
    for e in req["entries"]:
        ids = [b for b in e.get("block_ids", []) if b not in seen]
        if not ids or int(e["minutes"]) <= 0:
            skipped.append(e["project"])
            continue
        entries.append({
            "project": e["project"],
            "minutes": int(e["minutes"]),
            "source": "notch-island",
            "block_ids": ids,
        })
        seen.update(ids)
        add_minutes += int(e["minutes"])
        added.append(e["project"])

    if added:
        hours = add_minutes / 60.0
        m["total_hours_actual"] = round(float(m.get("total_hours_actual") or 0) + hours, 2)
        m["total_amount"] = round(float(m.get("total_amount") or 0) + hours * rate, 2)
        text = json.dumps(data, ensure_ascii=False, indent=2)
        if raw.endswith("\n"):
            text += "\n"
        d = os.path.dirname(path)
        fd, tmp = tempfile.mkstemp(prefix=".tracking-", suffix=".json", dir=d)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(text)
        if os.path.exists(path):
            os.chmod(tmp, os.stat(path).st_mode & 0o777)
        os.replace(tmp, path)

    print(json.dumps({"ok": True, "added": added, "skipped": skipped,
                      "total_hours": m.get("total_hours_actual")}, ensure_ascii=False))


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:  # Fehler an die App melden statt still zu scheitern
        print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
        sys.exit(1)
