# Notch Island

Eine Dynamic Island für die MacBook-Notch. Sie zeigt deine Stunden pro Kunde im laufenden Monat, erkennt automatisch, woran du in DaVinci Resolve und After Effects arbeitest, meldet, wenn Claude Code oder Codex fertig sind, und zeigt, welches Programm deinen Mac gerade heiß macht.

![Kunden](docs/3-kunden.png)

| Gerade erfasst | Übernehmen | Meldung |
|---|---|---|
| ![Projekte](docs/4-projekte.png) | ![Übernehmen](docs/8-uebernehmen.png) | ![Meldung](docs/2b-meldung-claude.png) |

## Was du brauchst

- MacBook mit Notch, macOS 14 oder neuer
- Xcode oder nur die Command Line Tools: `xcode-select --install`
- Für die Resolve-Erkennung: DaVinci Resolve mit eingeschalteter Skript-Schnittstelle (Resolve-Einstellungen → System → Allgemein → „External scripting using“ auf „Local“)

## Installieren

```sh
git clone https://github.com/m0kuza1/notch-island.git
cd notch-island
./build.sh
open "$HOME/Applications/Notch Island.app"
```

Beim ersten Start fragt die App, wo sie deine Zeiten und Einstellungen speichern soll. Nimm einen Ordner, der gesichert wird, zum Beispiel in iCloud Drive oder Dropbox. Abbrechen nimmt `Dokumente/Notch Island`. Ändern kannst du das später per Rechtsklick auf die Insel → „Datenordner wechseln …“.

Rechtsklick auf die Insel → „Bei Anmeldung starten“, dann startet sie mit dem Mac.

## Einrichten

Im Datenordner liegt nach dem ersten Start eine `config.json` mit Beispielkunden. Trag dort deine eigenen ein und lade die Insel neu (Rechtsklick → „Daten neu laden“ oder App neu starten).

```json
{
  "clients": [
    { "name": "Studio Nord", "color": "green", "hourly_rate": 85, "monthly_hours_target": 40 },
    { "name": "Eigenes Projekt", "color": "blue", "billable": false }
  ],
  "resolve_projects": { "NORD": "Studio Nord" },
  "path_keywords": { "Studio Nord": "Studio Nord" },
  "priority": []
}
```

| Feld | Bedeutung |
|---|---|
| `clients[].name` | Name auf der Karte |
| `color` | `green`, `orange`, `purple`, `blue`, `red`, `teal`, `indigo`, `pink`, `gray` |
| `hourly_rate` | Stundensatz in Euro, ergibt die Monatssumme |
| `monthly_hours_target` | optional, Ziel pro Monat als Balken |
| `billable: false` | eigenes oder internes Projekt: nur Stunden, kein Geld, taucht beim Übernehmen nicht auf |
| `folder` | optional, Ordnername im Datenordner, Standard ist der Name |
| `resolve_projects` | Name eines Resolve-Projekts → Kunde |
| `path_keywords` | Stichwort im Dateipfad (After Effects) oder Timeline-Namen → Kunde |
| `priority` | gewinnt, wenn mehrere Stichwörter passen |
| `tracking` | Zeiten der Erkennung, siehe unten |

Aufbau des Datenordners:

```
Datenordner/
  config.json
  Kunden/
    Studio Nord/
      tracking-data.json   übernommene Zeiten pro Monat
      auto-zeiten.json     automatisch erkannte Blöcke
  .notch/                  interne Dateien (Zuordnungen, Blöcke ohne Kunde)
```

## Bedienung

- Maus zur Notch: Sie wächst leicht, an der Notch klappt sie auf, sobald die Maus weg ist, geht sie wieder zu.
- ⌃⌥ Leertaste hält sie offen.
- Zwei Finger seitlich wechseln die Seite: Kunden, Projekte, Hitze.
- Das Auge neben der Monatssumme zensiert alle Euro-Beträge (gut beim Bildschirm teilen).
- Rechtsklick: neu laden, After Effects erlauben, Beträge zensieren, Datenordner, Autostart, beenden.

## Zeiterkennung

- Alle 15 Sekunden und bei jedem Programmwechsel: Resolve-Projekt und Timeline über `helpers/resolve_probe.py`, bei After Effects die geöffnete .aep über die Bedienungshilfen (einmal erlauben: Rechtsklick → „After Effects erlauben“).
- Denkpause bis 10 Minuten ohne Eingabe zählt mit. Danach endet der Block 3 Minuten nach der letzten Eingabe.
- Kurz in einem anderen Programm (bis 3 Minuten) und zurück: Zeit läuft durch. Die Insel zeigt solange „Pause“.
- Rendern zählt immer. Resolve meldet es selbst, bei After Effects gilt Prozessorlast ab 1,5 Kernen als Rendern.
- Blöcke unter 2 Minuten werden verworfen.
- „Übernehmen“ rundet auf 15 Minuten und schreibt die Zeiten in die `tracking-data.json` des Kunden. Jeder Block wird nur einmal eingetragen. Ordnest du dort ein Projekt einem anderen Kunden zu, merkt sich die App das.

Alle Zeiten lassen sich in `config.json` unter `tracking` ändern.

## Meldungen von anderen Programmen

Jedes Programm kann eine Zeile JSON an `~/Library/Application Support/Notch Island/meldungen.jsonl` anhängen, die Insel zeigt sie sofort:

```sh
echo '{"titel": "Export fertig", "text": "Imagefilm_v3.mp4", "art": "fertig", "app": "DaVinci Resolve"}' \
  >> "$HOME/Library/Application Support/Notch Island/meldungen.jsonl"
```

`art`: `agent`, `fertig` oder `zeit`. Optional `app` (`claude`, `codex`, `DaVinci Resolve`, `After Effects`, …): Die Meldung zeigt dann das Logo des Programms.

### Claude Code und Codex

`helpers/fertig_meldung.py` meldet, wenn eine Antwort länger als eine Minute gedauert hat.

Claude Code: in `~/.claude/settings.json` unter `hooks` ergänzen:

```json
"Stop": [
  { "hooks": [ { "type": "command", "timeout": 10,
    "command": "/usr/bin/python3 \"$HOME/Applications/Notch Island.app/Contents/Resources/helpers/fertig_meldung.py\" claude" } ] }
]
```

Codex: in `~/.codex/config.toml` (Pfad mit deinem Benutzernamen ausschreiben):

```toml
notify = ["/usr/bin/python3", "/Users/<du>/Applications/Notch Island.app/Contents/Resources/helpers/fertig_meldung.py", "codex"]
```

Steht dort schon ein `notify`-Befehl, häng ihn nach `"--"` an, er wird dann weiter aufgerufen: `[..., "codex", "--", "<alter Befehl>", "<Argumente>"]`.

## Hitze

Dritte Seite: alle Programme nach Stromverbrauch in Watt, gemessen über die Energiezähler des Kernels wie in der Aktivitätsanzeige. ✕ und dann „Beenden“ beendet ein Programm wie ⌘Q, Befehle per SIGTERM. Läuft es nach 3 Sekunden noch, erscheint „Sofort beenden“. Gemessen wird nur, solange die Seite offen ist.

## Stromverbrauch

Im Leerlauf braucht die Insel um 0,2 % CPU. Dafür sorgt:

- Die Live-Uhr in der geschlossenen Insel rollt nur beim Minutenwechsel, die Sekunden springen ohne Animation. Eine Feder jede Sekunde hielt die Insel dauernd am Zeichnen (gemessen ~7 % CPU statt ~0,1 %). In der offenen Insel rollt jede Sekunde.
- Bildschirm aus oder Insel verdeckt: Die Uhr steht. Energiesparmodus oder „Bewegung reduzieren“: kein Rollen. Code: `Sources/NotchIsland/Power.swift`.
- Mausbewegungen weit weg von der Notch werden sofort verworfen, Fenster-Einstellungen gehen nur bei echter Änderung an den WindowServer.
- Meldungen: Die Datei wird vom System beobachtet statt regelmäßig gelesen.
- Abrechnungsdateien werden beim Öffnen der Insel gelesen, im Hintergrund nur alle 5 Minuten. Alle Timer haben Spielraum, damit macOS Aufwachvorgänge bündeln kann.

## Signatur (damit die After-Effects-Freigabe bleibt)

Ohne eigenes Zertifikat signiert `build.sh` ad hoc, dann fragt macOS nach jedem Neubau wieder nach der Bedienungshilfen-Freigabe. Einmalig ein eigenes Zertifikat anlegen:

1. Schlüsselbundverwaltung öffnen → Menü „Schlüsselbundverwaltung“ → „Zertifikatsassistent“ → „Zertifikat erstellen …“
2. Name: `Notch Island Lokal`, Identitätstyp: Selbstsignierter Stamm, Zertifikattyp: Codesignatur
3. Neu bauen mit `./build.sh`, einmal erlauben, fertig.

Anderen Namen nehmen: `NOTCH_CERT="Mein Zertifikat" ./build.sh`.

## Prüfen

```sh
swift build -c release
mkdir -p /tmp/notch-test
NOTCH_APP_ROOT="$PWD" NOTCH_DATA_DIR=/tmp/notch-test NOTCH_NOTES=/tmp/notch-test/m.jsonl \
  .build/release/NotchIsland --selftest
```

Der Selbsttest spielt Arbeitstage mit erfundenen Messungen durch. `--render <Ordner>` schreibt Bilder aller Zustände, `NOTCH_SHOW=kunden|projekte|hitze|take|note|detail:<Kunde>` öffnet die Insel beim Start direkt.

## Mitmachen

Ideen und Fehler gern als Issue. Änderungen als Pull Request, siehe [CONTRIBUTING.md](CONTRIBUTING.md).

## Lizenz

MIT, siehe [LICENSE](LICENSE).
