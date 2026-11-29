# Mitmachen

Änderungen laufen über Pull Requests. Direkt auf `main` schreibt niemand außer dem Maintainer.

1. Repo auf GitHub forken („Fork“ oben rechts) und deinen Fork klonen.
2. Eigenen Branch anlegen: `git checkout -b mein-vorschlag`
3. Ändern, dann prüfen:
   - `./build.sh` baut ohne Fehler
   - Selbsttest läuft grün (siehe README, Abschnitt Prüfen)
   - Keine eigenen Daten im Commit: keine `config.json`, keine Kundennamen, keine Pfade aus deinem Benutzerordner, keine Schlüssel
4. Pushen und auf GitHub „Compare & pull request“. Kurz schreiben, was sich ändert und warum, bei sichtbaren Änderungen ein Bild dazu.

Der Maintainer schaut drüber, fragt nach oder übernimmt. Willst du etwas ganz anders haben, behalte es einfach in deinem Fork.

Größere Umbauten am besten vorher als Issue ansprechen.
