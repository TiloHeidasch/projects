# Immich v3 → v4.0.1 auf Unraid

Diese Schritte gelten für den Stack `immich`. PostgreSQL 14 bleibt für v4 unterstützt. Das festgelegte Image enthält VectorChord 0.4.3 (Minimum 0.4). Das optionale [Upgrade auf PostgreSQL 19](POSTGRES-19.md) hat ein eigenes Wartungsfenster.

## Regelbetrieb nach der Migration

Auf Unraid im Projektverzeichnis reicht `bash 99_all.sh`. Der Env-Sync übernimmt `IMMICH_VERSION` aus `immich/.env.example` auf `main`, auch bei einer vorhandenen `.env`. Eigene Pfade und Zugangsdaten bleiben erhalten. Bei Versionswechseln auch die beiden Compose-Fallbacks aktualisieren.

## Einmaliger Wechsel von v3: vor dem Wartungsfenster

1. In der Weboberfläche die genaue laufende v3-Version für die Wiederherstellung notieren. Bei einer älteren Hauptversion zuerst den Wechsel auf v3 klären. Alle Mobilgeräte auf Immich v3 oder v4 bringen.
2. Die Immich-Änderungen über `main` bereitstellen und auf Unraid synchronisieren. Vor `bash 00_sync.sh` lokale Änderungen prüfen: das Skript setzt auf `origin/main` zurück. Für dieses Update nicht `99_all.sh` verwenden, da es alle Stacks startet.
3. Im Verzeichnis `immich/` auf Unraid in derselben Bash-Sitzung ausführen:

```bash
dc() { docker compose -f compose.yaml -f compose.override.yaml "$@"; }
dc ps
dc exec -T database sh -c 'psql -X -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "SHOW server_version" -c "SELECT extname, extversion FROM pg_extension"'
```

Bei fehlendem `vchord`, Version unter 0.4 oder unerwarteter Datenbank anhalten. Der Image-Tag allein belegt die installierte Erweiterung nicht.

4. Freien Platz für Server-Cache und ML-Modelle prüfen. `appdata` möglichst auf SSD legen. Für die neuen v2-Modelle braucht der ML-Container beim ersten Abruf Internetzugang.
5. Images vor der Ausfallzeit laden:

```bash
IMMICH_VERSION=v4.0.1 dc pull immich-server immich-machine-learning
```

## Umschalten

1. Uploads pausieren, laufende Jobs abschließen lassen. In der Immich-Administration ein frisches Datenbank-Backup erstellen und dessen Abschluss prüfen. Danach Schreibzugriffe stoppen:

```bash
dc stop immich-lan cloudflared immich-server immich-machine-learning
```

2. Datenbank-Dump und zugehörige Medien einschließlich externer Bibliotheken unabhängig sichern und Wiederherstellbarkeit prüfen. Die Standardpfade für PostgreSQL und ML liegen unter `IMMICH_DATA`: das laufende PostgreSQL-Datenverzeichnis ist kein Ersatz für den Dump. Erst mit geprüftem Sicherungsstand fortfahren.
3. Mit `bash ../02_sync-env.sh` die Vorlagen für alle Stacks synchronisieren. Für Immich wird die Version aus Git übernommen und ein fehlender Cache-Pfad ergänzt.

4. Konfiguration prüfen. Server und ML müssen beide `:v4.0.1` zeigen, PostgreSQL weiterhin das bisherige 14er-Image.

```bash
dc config -q
dc config --images
```

5. Nur die Anwendung aktualisieren. Datenbank und Broker laufen weiter. Während Immich die Suchindizes neu aufbaut, kann der Healthcheck vorübergehend fehlschlagen. In diesem Fall den Fortschritt in `pg_stat_progress_create_index` prüfen und die laufende Migration nicht unterbrechen.

```bash
dc up -d --no-deps --wait --wait-timeout 600 immich-machine-learning immich-server
dc ps
dc logs --tail 80 immich-server immich-machine-learning
```

6. Nach erfolgreicher Migration und gesundem Server zuerst LAN starten:

```bash
dc start immich-lan
curl -fsS http://10.0.0.11:2283/api/server/version
```

Im Heimnetz Anmeldung, vorhandene Originale, Test-Upload, Vorschau und intelligente Suche prüfen. Dann `dc start cloudflared` ausführen, externen Zugriff und mobile Sicherung testen. Bei eigenen Karten oder eingebetteten Seiten die neuen Helmet-Header prüfen.

## Rückkehr zu v3

Bei einem Rollback die Zielversion auch auf `main` zurücksetzen, bevor der nächste Env-Sync läuft.

Vor dem ersten v4-Start genügt es, die vorherige Version in `.env` wieder einzutragen und die gestoppten Container mit `dc start` zu starten. Nach Beginn der Migration **nicht nur den Tag zurücksetzen**. Zugänge und Anwendung stoppen, neue Uploads separat sichern, die notierte v3-Version verwenden und Datenbank in einem leeren Datenverzeichnis sowie Medien aus demselben Sicherungsstand gemäß Wiederherstellungsanleitung zurückspielen. Den migrierten Bestand bis zur erfolgreichen Prüfung aufbewahren.

[Release v4.0.1](https://github.com/immich-app/immich/releases/tag/v4.0.1) · [Migrationsleitfaden](https://immich.app/blog/v4-migration) · [Backup und Wiederherstellung](https://docs.immich.app/administration/backup-and-restore/)
