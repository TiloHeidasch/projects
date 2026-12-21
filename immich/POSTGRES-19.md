# Immich auf mini: PostgreSQL 14 → 19

**Vorbereitet, nicht aktiviert.** `99_all.sh`, `11_recreate_all.sh` und der Compose Manager laden `pg19.yaml` nicht. Die Datei beschreibt den künftigen Datenbankdienst. Erst nach erfolgreich geprüfter Kopie die Änderungen in `compose.yaml` übernehmen. Keine parallelen Deployments, Autostarts, Backups oder Neustarts im Wartungsfenster.

## Warum eine Kopie?

`/mnt/user/immich-photo/database/postgres` ist ein Unraid-Share über mehrere Platten. Das Immich-Image für PG19 akzeptiert dessen FUSE-Dateisystem nicht. Das geplante Ziel ist `/mnt/user/immich-pg19/cluster`. Nur Unraid verwaltet die Plattenzuordnung. Weder Quell- noch Zielpfade dürfen einzelne Array-Platten adressieren.

**Voraussetzung vor dem Wartungsfenster:** Ein privater, exklusiver Unraid-Share `immich-pg19` auf einem geeigneten Pool ohne sekundären Speicher. Kein SMB/NFS-Export. `--check` muss für den im Container sichtbaren Mount ein unterstütztes lokales Dateisystem melden. Ein normaler Array-Share über FUSE reicht nicht aus. Bei fehlendem Share oder fehlgeschlagener Prüfung PG14 weiterbetreiben und keine Dienste stoppen. Der Testlauf im RAM ersetzt diese Prüfung nicht.

Das Upgrade-Image entfernt VectorChord samt abhängigen Indizes vor `pg_upgrade`. Darum arbeitet es ausschließlich auf der geprüften Kopie. Die PG14-Quelle bleibt separat erhalten. Der alte Cluster hat deaktivierte Seitenprüfsummen; `pg_upgrade` übernimmt diese Einstellung. Das nachträgliche Aktivieren ist eine separate Wartungsaufgabe.

## Vorprüfung auf mini

Nach dem Git-Sync aus `immich/` ausführen. Falls Images fehlen, die per Digest fixierten Images aus `prepare-pg19.sh` und `pg19.yaml` vorab mit `docker pull` laden.

```bash
bash prepare-pg19.sh --rehearse
bash prepare-pg19.sh --check
```

Die Probe nutzt nur synthetische Daten im RAM und isolierte Container ohne Netzwerk. Sie prüft die kalte Kopie, den Upgrade-Container, das reguläre PG19-Image, Zeilenzahlen, VectorChord und den Healthcheck. Bei Fehlern die gemeldete Testkopie untersuchen. Sie ist kein Backup.

## Erst nach Freigabe im Wartungsfenster

1. Aktuelle externe Sicherung von Medien und Datenbank sowie Wiederherstellbarkeit prüfen. Für die Migration müssen `POSTGRES_USER` und `POSTGRES_DB` auf `immich` stehen, lokale Socket-Verbindungen ohne Passwort möglich sein und externe Tablespaces, Replikationsslots und vorbereitete Transaktionen fehlen. Bei Abweichungen anhalten. Uploads pausieren, Jobs abschließen lassen und die bisherigen Image- und Git-Stände notieren.
2. Unter `immich/` in einer Bash-Sitzung mit Fehlerabbruch die Zugänge schließen, den aktuellen v4-Dump erstellen und vollständig auslesen. Das ältere v3-Backup ist dafür nicht geeignet.

```bash
set -euo pipefail
umask 077
dc() { docker compose -f compose.yaml -f compose.override.yaml "$@"; }
dc stop -t 120 immich-lan cloudflared immich-server immich-machine-learning
backup=$(mktemp -d /mnt/user/immich-photo/backups/before-pg19.XXXXXXXX)
echo "$backup"
dc exec -T database sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > "$backup/immich.dump"
dc exec -T database pg_restore -f /dev/null < "$backup/immich.dump"
counts=$(dc exec -T database psql -X -U immich -d immich -At -v ON_ERROR_STOP=1 -c 'SELECT (SELECT count(*) FROM asset),(SELECT count(*) FROM smart_search)')
echo "$counts" > "$backup/counts"
```

3. Dump unabhängig sichern. Datenbank sauber stoppen, Kopie anlegen und migrieren. Das Skript verweigert ein belegtes Ziel. Bei Fehlern nicht mit einem ungeprüften Cluster fortfahren.

```bash
dc stop -t 180 database
bash prepare-pg19.sh --stage "$counts"
```

4. **Vor der Umschaltung** `docker compose -f compose.yaml -f compose.override.yaml -f pg19.yaml config -q` prüfen. Die verifizierten Einstellungen aus `pg19.yaml` für `database` in `compose.yaml` übernehmen (Volume ersetzen, `PGDATA` ergänzen, Healthcheck und Image ersetzen). Das alte `DB_DATA` nicht als aktiven PG19-Mount weiterverwenden. Änderung auf `main` veröffentlichen und prüfen. Bis zum Ende der Abnahme Zugriffe geschlossen halten: zuerst nur Datenbank und Server mit dem geprüften Overlay starten.

```bash
newdc() { docker compose -f compose.yaml -f compose.override.yaml -f pg19.yaml "$@"; }
newdc up -d --no-deps --wait --wait-timeout 300 database
newdc exec -T database psql -X -U immich -d immich -c 'SHOW server_version' -c 'SHOW data_directory' -c 'SELECT extname, extversion FROM pg_extension'
newdc up -d --no-deps immich-machine-learning immich-server
newdc ps
```

5. Indexaufbau abwarten, im Server `immich-healthcheck` und `/api/server/version` prüfen, beide Zähler mit `$backup/counts` vergleichen und Smart Search kontrollieren. Bei Abweichungen die Zugänge geschlossen lassen. Nach Abnahme `bash 99_all.sh` aus dem Projektverzeichnis ausführen. Danach LAN, Tunnel, Upload, Suche und neue automatische Datenbanksicherung prüfen. Die PG14-Quelle bis zur bestätigten Wiederherstellung des neuen Backups behalten.

## Rückweg

Vor der Freigabe für Schreibzugriffe: Server, ML und PG19 stoppen. Falls bereits veröffentlicht, den Aktivierungscommit auf `main` rückgängig machen und verifizieren. Mit der bisherigen Compose-Konfiguration die unveränderte PG14-Quelle starten. Version, Zähler und API vor Freigabe prüfen. Nach ersten neuen Schreibzugriffen zuerst die Änderungen aus PG19 sichern und abgleichen; PG14 enthält sie nicht. Niemals PG14 auf das 19er-Verzeichnis richten.

[Immich-Migration](https://immich.app/blog/v4-migration) · [Image und Speicherlayout](https://github.com/immich-app/base-images/tree/main/postgres) · [Backup und Restore](https://docs.immich.app/administration/backup-and-restore/)
