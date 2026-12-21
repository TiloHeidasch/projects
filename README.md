# Unraid Compose Projects

Docker Compose project stacks for Unraid, managed via the [Compose Manager Plugin](https://github.com/mstrhakr/compose_plugin).

**Location on Unraid:** `/boot/config/plugins/compose.manager/projects/`

---

## Directory Structure

```
projects/
├── .gitignore
├── README.md
├── 00_sync.sh               # Git pull latest
├── 01_sync-env-dry-run.sh   # Preview .env changes
├── 02_sync-env.sh           # Apply .env changes
├── 10_start-all.sh          # Start all stacks
├── 99_all.sh                # Full pipeline: sync → env → start
├── helper_sync_env.sh       # Core sync-env logic (called by 01/02)
├── <stack>/
│   ├── compose.yaml           # Main compose file (tracked)
│   ├── compose.override.yaml  # Unraid labels (plugin-managed, tracked)
│   ├── .env.example           # Template with placeholders (tracked)
│   ├── .env                   # Actual secrets (NOT tracked)
│   ├── .env.bck.*             # Backups (NOT tracked)
│   ├── autostart              # Unraid-specific (tracked)
│   ├── icon_url               # Unraid-specific (tracked)
│   └── name                   # Unraid-specific (tracked)
```

### Stacks

| Stack | Services | Purpose |
|---|---|---|
| `documents_bine` | cloudflared, broker, gotenberg, tika, db, paperless | Paperless-ngx instance |
| `documents_eltern` | (same as above) | Paperless-ngx instance |
| `documents_jens` | (same as above) | Paperless-ngx instance |
| `documents_tilo` | (same as above) | Paperless-ngx instance |
| `homeautomation` | cloudflared, mosquitto, nodered | IoT / Home Automation |
| `immich` | cloudflared, immich-server, immich-machine-learning, broker, database | Photo management |
| `jdownloader` | cloudflared, jdownloader | Download manager |
| `jellyfin` | jellyfin, cloudflared, radarr, sonarr, prowlarr, sabnzbd, gluetun, jellyseerr | Media server + *arr stack |
| `monitoring` | dozzle | Docker logs UI |
| `nextcloud` | cloudflared, broker, database, collabora, nextcloud, nextcloud-cron, nextcloud-backup-helper | Cloud storage + office |
| `open_webui` | cloudflared, open-webui | Open WebUI (Ollama frontend) |
| `vaultwarden` | cloudflared, vaultwarden | Password manager |

---

## Nextcloud-Backup: Übergabe für mini (Freischaltung gesperrt)

**Cron-Policy:** `command: ["disabled"]` hält nur die Dienstsperre. Nach der
abgenommenen Wiederherstellung aus `f861de16` erlaubt `command: ["enabled"]`
die regulären Fünfminutentermine. Ausschließlich die Policy separat committen.
Beim Wechsel auf einer installierten Instanz ersetzt `10_start-all.sh` nur
`nextcloud-cron` mit dem vorhandenen Writer-Image. Für den Rückbau die Policy
wieder auf `disabled` setzen. Der Wechsel bleibt an die Backrest-Sperren gebunden.
Keine manuellen `job`- oder `cron.php`-Aufrufe.

Kein Plan in Git. Nur der Unraid-Agent ändert nach gemeinsamer
Freigabe den vorhandenen Plan `nextcloud` in Backrest. Keine zweite Konfigurationsdatei.
Zeit 02:00 lokal, Aufbewahrung, andere Pläne und alle fünf Repo-Hooks erhalten.
`writer_barrier_unverified` bedeutet fehlende Dienstsperre oder falsche Mounts.
Kein Umgehen über Umgebungsvariable oder API. Noch keine Produktionsfreigabe.

### Schreibpause und Cron

`nextcloud/writer/gate.sh` hält `writers` gemeinsam für die gesamte Lebensdauer von
Apache (einschließlich Initialisierung), jedem `cron.php` und freigegebenen CLI-Aufruf.
Die App- und Cron-Container sehen `/gate` nur lesend. Der Helper veröffentlicht
seine Lauf-ID atomar in `hold`. Neue Prozesse prüfen diese Datei **nach** dem
Sperrerwerb. Apache bekommt WINCH und schließt seine Listener. Bestehende Anfragen
laufen aus, der Elternprozess wartet ohne erzwungenen Abbruch. Während der Pause
sind auch Lesezugriffe gesperrt. Der Tunnel kann dann einen Gatewayfehler liefern.
WebDAV und Collabora/WOPI laufen über denselben Apache; noch nicht übertragene
Änderungen im Editor sind nicht im Snapshot. Keine zusätzlichen HTTP-Einstiege.

Erst die exklusive Sperre (max. 1100 s), die beiden Dienstsperren und die Prüfung
auf weitere DB-Verbindungen erlauben die zweite Wartungsprüfung und `occ --on`.
Die Sperrdatei bleibt über den ganzen Upload und Neustarts erhalten. `occ` benötigt
laut Nextcloud 35 `checkServer()` ein schreibbares Datenverzeichnis. Während des
Uploads verwendet die Statusabfrage nur Journal und Config-Fingerabdruck; kein occ.
Bei verändertem Fingerabdruck oder abweichender ID bleibt die Sperre bestehen.

CLI-Jobs ausschließlich als UID 33 über `bash /opt/gate.sh occ …` ausführen.
Direktes `php occ`, `php cron.php`, interaktive Wartungsänderungen, Host-Schreibzugriffe,
weitere Container mit Schreibmounts und fremde DB-Clients liegen außerhalb der
kooperativen Sperre. Bei solchen Schreibern keine Aktivierung. Keine Updates,
Mover-/Restore-Arbeiten oder Stack-Neuerstellung während der Sicherung.

### Vor dem Rollout

1. Nextcloud meldete `cron`, zuletzt 01.05.2026. Kein laufender crond im App-Container,
   kein Host- oder Container-Auslöser gefunden. Das Image enthält zwar eine Crontab,
   startet sie aber beim Apache-Start nicht. Vor Umstellung externe Automationen prüfen.
   Stichprobe: 15.501 Jobs, 15.500 ohne bisherigen Lauf, nicht zwingend alle fällig.
   Erst nach separater Aktivierung startet `nextcloud-cron` zum nächsten Fünfminutentermin, nice 15, höchstens zwei
   CPUs, keine parallele Ausführung und kein Nachholen verpasster Zeitfenster.
   Nextcloud wählt bis zu 14 min neue Jobs aus; einzelne Arbeiten können länger dauern.
   Ersten Termin beaufsichtigen, CPU, I/O, freien Speicher, Jobfehler und `lastcron`
   beobachten. Kein zusätzlicher manueller Cron. Erst nach stabilen Läufen weiter.
2. Das Share `nextcloud` muss ohne SMB/NFS-Export bleiben. Auch Disk-Shares,
   alternative Freigaben und Hostzugriffe prüfen. Kein weiterer Plan darf den
   Steuerordner einschließen. Unraid-Freiraum auf den tatsächlich infrage kommenden
   Datenträgern prüfen; `df` auf dem User-Share liefert nur einen Gesamtwert.
3. Lokal mit Bash, jq, PostgreSQL 14 und Restic als Nicht-root:
   `bash nextcloud/test-backup.sh`. Unter Linux zusätzlich `bash nextcloud/test-stage-a.sh`
   für Bereitschaft und konkurrierende Deployments. Echte lokale Datenbank und Restore, simulierte
   Nextcloud-Schreiber. `nextcloud/test-writers.sh` ist nur für eine vorbereitete
   Wegwerf-VM, nie für mini. Separat Image-Build und Integrationsprobe mit den
   tatsächlichen Compose-Mounts. Keine Produktionsprobe mit Ausfall vor dem Nachtfenster.
4. Erst nach Review und Merge, ohne laufenden Backup-/Restore-Job, GitOps-Sync und
   regulären Stack-Start im Wartungsfenster durchführen. Beide Startskripte rufen
   `09_backup_control.sh` vor den Stacks auf. Es prüft/erzeugt die interne Bridge,
   private Verzeichnisse (33:33, 0700) und bei Erstinstallation die Header-Datei
   (0400), die vier dauerhaften Lock-Dateien und die Unraid-Alarmprüfung. Vor dem
   ersten Start niemals App oder Cron einzeln am Preflight vorbei starten. Bei
   verlorenem Netz vor Plugin-Autostart den GitOps-Startpfad verwenden.
   Die festgeschriebenen Nextcloud-Digests zusammen aktualisieren. Backrest-Updates
   erfordern erneuten Hook-Test. Keine Konfigurationsausgabe mit aufgelöster Umgebung.

### Schutz vor GitOps-Recreate

`08_backup_guard.sh` prüft vor Sync und Stack-Start das Journal, die Sperrmarke,
Alarm und alle Backrest-Operationen. Ein aktiver Prozess, Statusfehler oder ein in
weniger als 30 Minuten anstehender Termin stoppt die Ausführung. Ein gemeinsames
`flock` auf `state/lock` schließt neue Helper-Starts während des Deployments aus.
Nach dem Image-Build wird unmittelbar vor `up` erneut geprüft. Für den Wechsel
hält GitOps zusätzlich `restic.lock` exklusiv. Der Backrest-Startwrapper
`backup/hooks/restic-guard.sh` hält diese Sperre für jedes Restic-Kommando außer
der Versionsprüfung geteilt bis zum Prozessende. Während des Wechsels werden neue
Kommandos mit Fehler abgelehnt; laufende Restic-Prozesse verhindern den Wechsel.
Die Sperre gilt für alle über Backrest gestarteten Restic-Pläne. Keine Plugin-
Recreates oder manuellen Starts außerhalb dieses Verfahrens. Bei der Erstinstallation
fehlen die Sperren im alten Backrest-Image und im alten Sync-Skript noch. Deshalb
Arbeitsbaum und alle Operationen separat kontrollieren und Starts im Wartungsfenster
bis zur Umstellung ausschließen. `99_all.sh` überspringt die Folgeschritte bei
gescheitertem Sync. Der erste Rollout erfolgt mit einzeln geprüften Schritten.

`/backup:ro` enthält wie bisher auch die Nextcloud-Konfiguration einschließlich
`config.php`. Leserechte auf die Backup-Quelle schließen deren vertrauliche Inhalte
ein. Dem Hook werden keine DB- oder App-Zugangsdaten konfiguriert. Der lokale
Backrest-Zugang und der Restore-Zugriff müssen entsprechend geschützt bleiben.

### Nachweis und Grenzen des Labortests (21.12.2026)

Isolierte Linux-VM ohne externe Netzverbindung: Nextcloud 35.0.4, PHP 8.5.14,
Apache 2.4.72 prefork/mod_php, PostgreSQL 17, ext4, UID 33. Standard-Apache-Start
über eine Laboranbindung an die Gate-Skripte; keine Docker- oder Unraid-Abnahme.
Der Test nutzt ein synthetisches Konto, lokale Cron-Aufgaben und einen lokal
gestarteten OpenSSH-SFTP-Server über stdio, keine produktive SSH-Verbindung.
Die START-Freigabe ist simuliert; nach Neustart liefert ein lokaler HTTP-Testdienst
die terminale Backrest-Operation. Separater Restore-Test mit PostgreSQL 14.25.

1. In der VM `nc-gate-lab` mit den im Test genannten Voraussetzungen und dem
   persistenten Gate, Journal, Config, Daten und DB `bash /test-writers.sh` starten.
   Der Test hält ein echtes `cron.php` per STOP/CONT in der Sperre, startet einen
   parallelen WebDAV-Download und -Upload, prüft Abweisung weiterer Zugriffe und
   vergleicht die Dateiinhalte von `config/` und `data/` vor/nach dem Restic-Lauf.
   Auch Transportfehler und abgebrochener START müssen zum Normalbetrieb führen.
2. Bei `READY` mit aktivem Hold VM ausschalten, dieselbe persistente Platte wieder
   einbinden, Dienste neu starten. `bash /test-writers.sh reboot` prüft fehlendes
   END, Wiederaufnahme nach bestätigtem Erfolg, fremde Wartung und veränderte
   Config. Die letzte Negativprobe hinterlässt absichtlich eine blockierte Testinstanz.
3. Vor Produktivbetrieb noch Docker-Images, die Unraid-Sperren über getrennte
   Bind-Mounts, vollständigen Backrest-Lauf mit den echten Hooks, WOPI-Speichern,
   externe SFTP-Verbindung und tatsächlichen Empfang der Unraid-Meldung abnehmen.

### Abnahme der Infrastruktur ohne Wartung

```bash
docker network inspect backup_control --format '{{.Driver}} {{.Internal}} {{range .Containers}}{{.Name}} {{end}}'
docker inspect -f '{{.Name}} {{json .HostConfig.PortBindings}} {{.State.Health.Status}}' backup-backrest-1 nextcloud-nextcloud-backup-helper-1
docker exec backup-backrest-1 bash /opt/nc-hooks/nextcloud.sh status
docker exec backup-backrest-1 curl -q -sS --noproxy '*' -o /dev/null -w '%{http_code}\n' http://nextcloud-backup-helper:8080/backup/status
```

Erwartet: `bridge true`, genau diese zwei Mitglieder, kein Helper-Hostport, nur
der bestehende Backrest-Port. Status authentifiziert als JSON, ohne Header 401.
Helper-Healthcheck prüft zusätzlich `SELECT 1` über `database`. SFTP durch einen
erfolgreichen Repository-Lesevorgang in Backrest nachweisen. Alarm auf Helper-Ausfall,
`unhealthy` und `ALERT nextcloud backup` vor Freigabe extern anschließen und testen.

### Erst nach Freigabe: Planänderung in Backrest

Zu `/backup/nextcloud/config` und `/backup/nextcloud/data` genau
`/backup/nextcloud/db-backup/nextcloud.dump` hinzufügen. Nicht PGDATA, `dump.sql`,
den Steuerordner oder den gesamten Dump-Ordner sichern. Keine Platzhalterdatei.
`**/cache/**` und `**/tmp/**` treffen auch Nutzerverzeichnisse (1 bzw. 55 gefundene
Ordner unter `files/`, davon 1 bzw. 8 mit Dateien); vor Freigabe entfernen oder
auf bestätigte Systempfade begrenzen.

| Plan-Ereignis | synchrones Command, jeweils `ON_ERROR_FATAL` |
|---|---|
| `CONDITION_SNAPSHOT_START` | `bash /opt/nc-hooks/nextcloud.sh prepare` |
| `CONDITION_SNAPSHOT_END` | `bash /opt/nc-hooks/nextcloud.sh finish` |

Backrest [1.15.1](https://github.com/garethgeorge/backrest/tree/528cd166e7529e32f0d82f5c1882160c52d2a082):
`internal/orchestrator/tasks/hookvars.go` bietet keine Run-ID. Beide Seiten lesen
`/v1.Backrest/GetOperations`, prüfen genau einen laufenden Plan-Hook, `parentOp`,
`flowId` und den Backup-Typ. `X-Run-Id` = `<Backup.id>-<Backup.unixTimeStartMs>`.
Manuelle und geplante Backups durchlaufen dieselben Hooks. Dry-Run ruft START auf
und wird vor der Wartung abgewiesen. Keine Hook-Testschaltfläche zum Starten verwenden.
`taskbackup.go`: START vor Unlock und Pfadauflösung; bei fatalem START kein END.
Repo-Hooks laufen vor Plan-Hooks. END auch bei normalen Backup-Fehlern nach START,
aber nicht garantiert nach Kontextabbruch. Kein eigener fixer Command-Hook-Timeout
gefunden; `WaitDelay` von 5 s ist keine Laufzeitgrenze. Client: 2100/210/10 s für
prepare/finish/status, Dump: 600 s. HTTP-Verlust führt zu Statusabgleich und Fehler.
Ein END-Fehler löscht keinen bereits erstellten Snapshot. Partial/Warning niemals als
Restore-Nachweis werten. Nach Restore Wartungsstatus der gesicherten Config beachten.

### Alarm, Wiederanlauf und Rückbau

Der Watchdog prüft alle 10 s. Healthcheck und Host-Wächter prüfen zusätzlich das
Lebenszeichen (max. 60 s alt). Alter allein entriegelt nie. Bestätigter Erfolg,
Warnung, Benutzerabbruch oder Fehler mit belegtem START-Fehler bzw. END-Ereignis
der exakt zugehörigen terminalen Operation erlauben Nachholung aus `prepared`.
`nextcloud/watch.sh` prüft unabhängig einmal pro Minute per Unraid-Plugin-Crontab
und meldet blockierte Freigaben über `notify` (Wiederholung nach 15 Minuten).
Bei Hostausfall kann nur ein externes Monitoring alarmieren. Systemabbruch, verlorene Operation,
unterbrochener Eigentumswechsel oder unklare Pause: Alarm und manuelle Prüfung.
Nach Neustart Zustand aus `/mnt/user/nextcloud/.backup-control/state/run` mit
Status und Backrest-Operationshistorie abgleichen. Nicht löschen oder umschreiben.

1. Neue Starts unterbinden. Dieselbe ID, terminalen Status, Ende aller zugehörigen
   Restic-/Upload-Prozesse und fehlende aktive Helper-Operation unabhängig bestätigen.
2. Bei `prepared` zunächst die Erreichbarkeit der Backrest-Operations-API über GitOps
   wiederherstellen. Für `blocked` oder unklaren Eigentumswechsel eskalieren. Nur
   nach eindeutigem Nachweis der eigenen Pause, ohne fremde Wartungsanforderung
   und mit geprüftem Recovery-Commit die Wartung unter Sperre beenden, den Status
   verifizieren und zuletzt den passenden Hold zurücknehmen. Keine manuelle
   Containeränderung und kein fingiertes END.
3. `bash /opt/gate.sh occ status --output=json`, `/status.php`, Webzugriff und
   Job-Ausführung prüfen. Ungeklärte Snapshots nicht verwenden.
4. Rückbau erst im Leerlauf: gegebenenfalls Plan-Hooks und zusätzliche Quelle gemeinsam
   zurücknehmen, Git-Änderung revertieren und beide Stacks regulär ausrollen. Nur die
   leere Bridge danach entfernen. Vor Entfernen von `nextcloud/watch.sh` die von
   `09_backup_control.sh` verwaltete `/boot/config/plugins/dynamix/nextcloud-backup-watch.cron`
   über GitOps zurücknehmen und `update_cron` ausführen. Zustand, Secret und letzten
   Dump gesondert behandeln.

## compose.yaml Conventions

### Style

- **Separators:** Each service is preceded by a comment block:
  ```yaml
  # ---------------------------------------------------------
  # SERVICE NAME IN CAPS
  # ---------------------------------------------------------
  ```
- **No inline comments** on values (except where absolutely necessary)
- **Blank line** between services

### Key Order (per service)

Follow this order for consistency across all services:

1. `image`
2. `restart`
3. Network-related: `network_mode`, `networks`, `cap_add`, `devices`, `group_add`
4. `volumes`
5. `ports`
6. `environment` / `env_file`
7. `depends_on`
8. `healthcheck`
9. `deploy`

### Example

```yaml
services:
  # ---------------------------------------------------------
  # SERVICE NAME
  # ---------------------------------------------------------
  service_name:
    image: org/image:tag
    restart: unless-stopped
    volumes:
      - ${DATA}:/data
    environment:
      - VAR=${VAR}
    depends_on:
      db:
        condition: service_healthy
    healthcheck:
      test: curl -f http://localhost:8080/health || exit 1
      interval: 30s
      timeout: 10s
      retries: 5
      start_period: 30s
    deploy:
      resources:
        limits:
          cpus: "4"
```

---

## .env.example Conventions

### Style

Must match `compose.yaml` style exactly:

```
# ---------------------------------------------------------
# SECTION NAME IN CAPS
# ---------------------------------------------------------
VARIABLE=value

# ---------------------------------------------------------
# ANOTHER SECTION
# ---------------------------------------------------------
ANOTHER_VAR=your_value_here
```

### Rules

- **Secrets** → `your_value_here` (e.g., `TUNNEL_TOKEN=your_value_here`)
- **Paths** → Use realistic Unraid defaults (e.g., `/mnt/user/appdata/service/`)
- **Non-secret defaults** → Use actual values (e.g., `PUID=99`, `POSTGRES_DB=paperless`)
- **One blank line** between sections
- **Comments only where necessary** (e.g., explaining a non-obvious default)
- **Never comment out variables** in `.env.example` even when their service is disabled in `compose.yaml`. Only remove from `.env.example` when the service is completely removed from the stack.

---

## compose.override.yaml

### Purpose

Contains **Unraid-specific labels** that integrate containers with the Unraid Docker UI:

```yaml
services:
  service_name:
    labels:
      net.unraid.docker.managed: composeman
      net.unraid.docker.icon: "https://..."
      net.unraid.docker.webui: ""
      net.unraid.docker.shell: ""
```

### Important

- **Managed by the Compose Manager plugin** – do not edit manually unless necessary
- **Always loaded alongside `compose.yaml`** by `start-all.sh`
- Without these labels, containers show as "3rd Party" instead of "Compose" in the Unraid UI

---

## Networking on Unraid

### IPvlan `br0` Network

Unraid uses an ipvlan network named `br0` to give containers direct LAN IPs on the host's `br0` bridge:

| Property | Value |
|---|---|
| **Driver** | `ipvlan` |
| **Parent** | `br0` |
| **Subnet** | `10.0.0.0/16` |
| **Gateway** | `10.0.0.1` |
| **IP Range** | `10.0.1.0/24` |

To list existing ipvlan networks:

```bash
docker network ls --filter driver=ipvlan
docker network inspect br0
```

### Static IPs for Individual Services

Only specific services need a fixed LAN IP (e.g. mosquitto at `10.0.254.4`). Other services in the same stack stay in the default compose network.

```yaml
services:
  mosquitto:
    image: eclipse-mosquitto:latest
    networks:
      br0:
        ipv4_address: 10.0.254.4

networks:
  br0:
    external: true
```

### Cross-Network Communication

Services in different networks **cannot** reach each other via Docker service names. They must use the LAN IP address.

**Example:** nodered (default compose network) connects to mosquitto (`br0` network) via `10.0.254.4:1883`, not `mosquitto:1883`.

Node-RED MQTT nodes must be configured with the IP address, not the service name.

---

## CPU Limits (3 Tiers)

CPU limits prevent any single service from monopolizing all 8 threads (AMD 3400G: 4 cores / 8 threads).

### Tier 1: 7 CPUs (Heavy / User-facing)

| Service | Reason |
|---|---|
| `immich-server` | Main app, must stay responsive |
| `immich-machine-learning` | ML workloads, needs max available threads |
| `nextcloud` | Many background tasks, user-facing |
| `jellyfin` | GPU transcoding, but UI/IO still needs CPU |

### Tier 2: 4 CPUs (Medium)

| Service | Reason |
|---|---|
| `paperless` (4x) | User-facing, OCR/processing |
| `sabnzbd` | Unpacking is intensive but variable |
| `gotenberg` (4x) | Chromium-based, can spike |
| `collabora` | Only active when editing documents |
| `open-webui` | LLM requests are external |
| `database` (all 6x Postgres) | Must stay responsive |

### Tier 3: 2 CPUs (Light)

| Service | Reason |
|---|---|
| `cloudflared` (6x) | Tunnel only, minimal CPU |
| `broker/redis` (5x) | In-memory, very efficient |
| `mosquitto` | In-memory, very efficient |
| `nodered` | Event-driven, lightweight |
| `tika` (4x) | Only active on demand |
| `jdownloader` | GUI app, but mostly idle when downloading |
| `radarr`, `sonarr`, `prowlarr` | Background tasks, not urgent |
| `jellyseerr` | Moderate usage |
| `vaultwarden` | Minimal |
| `dozzle` | Log reading is lightweight |

### Syntax

```yaml
deploy:
  resources:
    limits:
      cpus: "7"  # or "4" or "2"
```

---

## Healthcheck Strategy

### General Rules

- **Interval:** `30s`, **Timeout:** `10s`, **Retries:** `5`
- **Start period:** `30s` (standard), `60s` (heavy services: nextcloud, paperless, collabora)

### Healthcheck Types

| Type | Example | Used For |
|---|---|---|
| **HTTP curl** | `curl -f http://localhost:8080/health \|\| exit 1` | Web services (jellyfin, radarr, sonarr, nextcloud, etc.) |
| **pg_isready** | `pg_isready -U $USER -d $DB \|\| exit 1` | PostgreSQL databases |
| **redis-cli** | `redis-cli ping \|\| exit 1` | Redis/Valkey brokers |
| **Image-native** | `disable: false` | Services with built-in healthchecks |

### Services WITHOUT Healthchecks

| Service | Reason |
|---|---|
| `cloudflared` | No local HTTP endpoint (outbound tunnel only) |
| `mosquitto` | No reliable healthcheck when auth is enabled |
| `tika` | No `curl` or `wget` in the image; TCP-only checks are unreliable |
| `immich-machine-learning` | Known issues with ML container healthchecks across Immich versions |

### Endpoint Reference

| Service | Endpoint | Port |
|---|---|---|
| `jellyfin` | `/health` | 8096 |
| `radarr` | `/ping` | 7878 |
| `sonarr` | `/ping` | 8989 |
| `prowlarr` | `/ping` | 9696 |
| `sabnzbd` | `/api?mode=version` | 8085 |
| `jellyseerr` | `/api/v1/settings/public` | 5055 |
| `nextcloud` | `/status.php` | 80 |
| `collabora` | `/hosting/discovery` | 9980 |
| `gotenberg` | `/health` | 3000 |
| `paperless` | `/accounts/login/` | 8000 |
| `open-webui` | `/health` | 8080 |
| `vaultwarden` | `/alive` | 80 |
| `dozzle` | `/` | 8080 |
| `jdownloader` | `/` | 5800 |
| `nodered` | `/` | 1880 |

---

## Scripts

Scripts are numbered to indicate execution order. Always run with `bash script.sh`.

### `00_sync.sh`

Pulls the latest version from Git. Git is the single source of truth — discards all local changes.

```bash
bash 00_sync.sh
```

### `01_sync-env-dry-run.sh`

Previews `.env` changes without modifying anything. Use this first after pulling updates.

```bash
bash 01_sync-env-dry-run.sh
```

### `02_sync-env.sh`

Applies `.env` changes from `.env.example` files. Backs up existing `.env` files before replacing.

```bash
bash 02_sync-env.sh
```

### `10_start-all.sh`

Starts all compose stacks:
- Loads both `compose.yaml` and `compose.override.yaml`
- Pulls latest images (`--pull always`). For `backup` and `nextcloud`, pull and
  build run separately before the final idle check. `up --pull never --no-build`
  uses exactly those images and waits for health. App and cron use one writer
  image. Script-only build contexts, root-owned files (0555) and build-time UID
  checks avoid relying on the permissions of the Unraid boot volume. No script
  bind mounts are used. Cron uses the locally built app image, never a registry tag.
- Removes orphaned containers (`--remove-orphans`)
- Updates `started_at` timestamp only when containers actually change

```bash
bash 10_start-all.sh
```

### `99_all.sh`

Full pipeline — runs `00_sync.sh` → `02_sync-env.sh` → `10_start-all.sh` → `15_image_prune.sh`. A failed step skips downstream changes and prints a summary. Applying environment changes returns 0; only the dry run returns 1 for pending updates.

```bash
bash 99_all.sh
```

### Important Notes

- Scripts **cannot be made executable** on Unraid's FAT32 boot USB – always run with `bash script.sh`
- `10_start-all.sh` tracks `started_at` by comparing container start times before/after `up`. Only updates if containers actually changed.

---

## .gitignore Rules

### Ignored (never commit)

| Pattern | Reason |
|---|---|
| `.env` | Contains secrets |
| `.env.bck.*` | Backups of old .env files |
| `last_cmd.log` | Runtime log |
| `last_result.json` | Runtime state |
| `started_at` | Runtime timestamp |
| `has_build` | Runtime flag |
| `webui_url` | Runtime URL |
| `version` | Runtime version |
| `.compose.lock` | Docker Compose lock file (machine-specific) |

### Tracked (commit)

| File | Purpose |
|---|---|
| `compose.yaml` | Main compose file |
| `compose.override.yaml` | Unraid labels |
| `.env.example` | Template |
| `autostart`, `icon_url`, `name` | Unraid config |
| `00_sync.sh`, `01_sync-env-dry-run.sh`, `02_sync-env.sh`, `10_start-all.sh`, `99_all.sh`, `helper_sync_env.sh` | Scripts |

---

## Adding New Services

### To an Existing Stack

1. Add service to `compose.yaml` following the [conventions](#composeyaml-conventions)
2. Add matching section to `.env.example` with the same separator style
3. Add any new variables to `.env.example` as `your_value_here`
4. Assign appropriate [CPU tier](#cpu-limits-3-tiers)
5. Add a [healthcheck](#healthcheck-strategy) if the service has an HTTP endpoint
6. The plugin will auto-generate `compose.override.yaml` labels on next start

### New Stack

1. Create directory: `projects/<stack_name>/`
2. Create `compose.yaml` with all services
3. Create `.env.example` with all variables (secrets as `your_value_here`)
4. Create Unraid config files: `autostart`, `icon_url`, `name`
5. Update `.env.example` if any new variable types are introduced

### Services with Static IPs

When a service needs a fixed LAN IP via the `br0` ipvlan network:

1. Verify the network exists on the host: `docker network ls --filter driver=ipvlan`
2. Add `networks` section to the service with `ipv4_address`
3. Add `networks: br0: external: true` at the bottom of `compose.yaml`
4. Any service in a different network that depends on it must connect via IP, not service name

---

## Checklist for New Services

When adding a new service, verify:

- [ ] Service follows the [key order convention](#key-order-per-service)
- [ ] Separator comment block is present (`# ---\n# NAME\n# ---`)
- [ ] `restart` is set (`unless-stopped` or `always`)
- [ ] CPU limit assigned (Tier 1: 7, Tier 2: 4, Tier 3: 2)
- [ ] Healthcheck added (unless service is in the [no-healthcheck list](#services-without-healthchecks))
- [ ] All secrets use `${VAR}` syntax (no hardcoded values)
- [ ] Corresponding `.env.example` entry added with `your_value_here` for secrets
- [ ] `.env.example` uses the same separator style as `compose.yaml`
- [ ] No personal data in `compose.yaml` or `.env.example` (no IPs, URLs, names)
- [ ] Service is NOT in `.gitignore` patterns
- [ ] External networks referenced (`external: true`) exist on the host
- [ ] Cross-network dependencies use IP addresses, not service names

---

## Syncing .env Files on Server

When `.env.example` changes (new variables added, old ones removed), sync to existing `.env` files:

```bash
# Sync all stacks
bash sync-env.sh

# Preview changes without modifying anything
bash sync-env.sh --dry-run
```

### Behavior

For each stack directory:

| Scenario | Action |
|---|---|
| `.env` does not exist | Created from `.env.example` |
| New variable in `.env.example` | Added with default value |
| Existing variable | Value preserved |
| Variable removed from `.env.example` | Moved to end as `#!weggefallen-{timestamp} KEY=VALUE` |
| Previously removed variable re-added | Old value restored from `#!weggefallen-*` entry |

### Backup

Before replacing `.env`, the existing file is renamed to `.env.bck.{YYYY-MM-DD_HH-MM-SS}`. Backups are ignored by Git.

### Exit Codes

| Code | Meaning |
|---|---|
| `0` | No changes needed |
| `1` | Changes applied (or would be applied in dry-run) |
| `2` | Error |
