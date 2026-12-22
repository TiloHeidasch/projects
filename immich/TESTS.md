# Prüfstand des Entwurfs

Keine dieser Prüfungen ist eine Freigabe für Produktion. Die Linux-VM ist
isoliert und verwendet ausschließlich synthetische Daten.

## Lokal wiederholbar

| Prüfung | Kommando | Stand |
|---|---|---|
| Backrest und Immich ohne und mit optionaler Backup-Anbindung; Fallback mit Test-Doubles | `bash immich/test-backrest-independence.sh` | bestanden; kein Docker-Start |
| Statusformate, Hold und Alarm | `bash immich/test-guard.sh` | bestanden |
| Laufzuordnung, Dry-Run, Mehrdeutigkeit und Abschlussstatus | `bash immich/test-operations.sh` | bestanden; synthetische Antworten |
| Native Rotation | `bash immich/test-native-rotation.sh <Immich-4.0.1-Server-Tar>` | bestanden; die ausgeführte Cleanup-Methode entfernt `backrest` nicht |
| Syntax und ShellCheck | `shellcheck -x 08_backup_guard.sh 09_backup_control.sh 10_start-all.sh 11_recreate_all.sh immich/*.sh immich/control/*.sh immich/restore/*.sh backup/hooks/immich*.sh` | bestanden |
| Patch-Whitespace | `git diff --check` | bestanden; erfasst keine untracked Dateien |

Die Konfigurationstests benötigen `docker-compose` und `jq`, aber keinen
laufenden Docker-Daemon. Sie belegen weder Containerstart noch Laufzeitrechte.

## Isolierte Linux-VM

Ein Durchlauf mit Immich 4.0.1, Valkey, dem PostgreSQL-14-Image und künstlichen
Medien bestand: bestehender Nextcloud-Stufe-A-Test; langsamer Upload; aktiver
Queue-Eintrag; idempotente Wiederholung desselben und Abweisung einer fremden
Lauf-ID; Pause, Snapshot und
Wiederaufnahme; Restore des Dumps mit den Vector-Erweiterungen; aktiver nativer
Dump; Fehler des Dump-Prozesses; abgebrochener START; Neustart des
Server-Writers während der Pause. Der zusätzliche
SFTP-Test wurde übersprungen, weil in der VM kein SSH-Client vorhanden ist.
Bei fehlendem END blieb die Pause bei einem simuliert aktiven Backrest-Status
bestehen und wurde bei simuliertem terminalem Status aufgehoben.
Der separate Test `immich/test-runtime-permissions.sh` bestätigte an
synthetischen Verzeichnissen und einer Testdatei den Zugriff für UID 999 und
die Abweisung einer anderen UID. Er prüft keine tatsächlich gebauten Images.
Die VM-Prozesse liefen
überwiegend als root, nicht unter den vorgesehenen Container-UIDs.

## Docker-Labor, 22.12.2026

Ein separates Colima-Profil ohne Host-Verzeichnismounts und Portweiterleitung
verwendet interne Testnetze und ausschließlich künstliche Daten. Die
CPU-Grenze der zwei Immich-Writer wurde für die Test-VM von 7 auf 4 gesetzt.
Die produktiven Compose-Dateien blieben unverändert.
Die nachfolgend dokumentierten älteren Docker-Läufe verwendeten die früheren
Laborpfade `immich-backup` und `immich-db-backup`. Der aktuelle Pfad ist
`immich-photo/backups/backrest`.
Die angegebenen Backrest-Operationsnummern gelten nur für dieses Labor:
Erfolg `1`, SFTP-Abbruch `5`, Abbruch ohne END `8`, Nextcloud bei fehlendem
Helper `10`, parallele Anforderungen `14` und `15`, Helper-/ML-Neustart `22`.
Der separat restaurierte Testsnapshot begann mit `38e502c3`.
Im ergänzenden Test mit `immich-db-backup` waren die Operationen `29`
(x86-Immich mit ARM-Backrest), `33` (x86-Gesamtlauf unter Rosetta), `37`
(SFTP-Abbruch), `40` (abgebrochener Lauf ohne END) und `42` (Nextcloud bei
gestopptem Immich-Helper) maßgeblich.

| Prüfung | Ergebnis und Grenze |
|---|---|
| Images bauen | Immich-Server, ML, Helper, Backrest und die beiden Nextcloud-Images aus den festgelegten Basis-Images erfolgreich gebaut. Beim Server-Build gab es eine Zertifikatswarnung für eine zusätzliche PostgreSQL-Paketquelle; die benötigten Debian-Pakete und der Build waren erfolgreich. |
| Helper-Laufzeitrechte | Helper läuft als UID 999 mit schreibgeschütztem Root-Dateisystem; native Markierung, Secret und Dump-/State-Verzeichnisse waren im Container zugänglich. |
| Zugriff auf Dump | Die frühere Abschirmung wird nicht mehr verlangt. Der aktuelle Dump liegt unter `/data/backups/backrest` und darf vom Immich-Server erreicht werden. |
| Backrest und SFTP | Echter Backrest-Lauf mit START- und END-Hook erfolgreich; ein Snapshot wurde erstellt. Der Dump im Snapshot und der veröffentlichte Dump stimmten per SHA-256 überein. |
| SFTP-Abbruch | SFTP-Ziel während aktiver Pause und laufendem Restic-Prozess gestoppt. Backrest meldete den Lauf als Fehler, der END-Hook war erfolgreich und die App danach wieder erreichbar. |
| Server-Neustart | Während eines realen Backrest-Laufs den Server-Container neu gestartet; die vorbereitete Schreibpause blieb nach dem Neustart bestehen. |
| Fehlender END-Hook | Bei einem bewusst abgebrochenen Backrest-Lauf ohne END-Hook erkannte der Watchdog den terminalen Status und hob die Pause wieder auf. Andere Abschlusszustände sind dadurch nicht vollständig abgedeckt. |
| Nextcloud bei fehlendem Immich-Helper | Immich-Helper gestoppt; echter Nextcloud-Lauf über SFTP mit erfolgreichem START, Snapshot und END. Nextcloud meldete anschließend keinen Wartungsmodus. |
| Gleichzeitige Anforderungen | Beide Pläne gleichzeitig ausgelöst. Backrest stellte Nextcloud zunächst auf `STATUS_PENDING` und führte es nach Immich aus; beide Läufe und alle vier Hooks waren erfolgreich. Dies beweist die Behandlung paralleler Anforderungen, nicht gleichzeitig aktive Schreibpausen. |
| Restore-Prüfjob | Ein vollständiger synthetischer Snapshot wurde über SFTP restauriert und in den tatsächlich gebauten, netzwerkisolierten ARM64- und emulierten x86_64-Prüfcontainern unter UID 999 geprüft. PostgreSQL 14, Vector-Erweiterungen, eine Original-Prüfsumme und `amcheck` bestanden; der Datensatz enthielt ein Asset und keine Alben. |
| Beide Deploy-Statusformate | `immich/test-concurrent-guards.sh` im Linux-Helper-Container: beide vorbereiteten Zustände abgewiesen, beide abgeschlossenen Zustände und das anschließende erneute Sperren erfolgreich. Das sind synthetische Zustände, keine zwei gleichzeitig aktiven Backrest-Läufe. |
| Helper- und ML-Neustart | Während eines realen SFTP-Laufs Helper und ML-Container neu gestartet; die vorbereitete Pause blieb bestehen. Ein fremdes FINISH wurde mit HTTP 409 abgewiesen und hob die Pause nicht auf. Lauf und END-Hook endeten erfolgreich, der Helper meldete `finished`. Ein FINISH für denselben Lauf nach dessen Abschluss wurde ebenfalls mit HTTP 409 abgewiesen. |
| Backrest-Basisstart | Ein separater Backrest-Container startete gesund ohne Immich-Secret und ohne Mitgliedschaft im Immich-Steuernetz. |
| Immich-Basisstart | Nach Abschluss aller Testläufe wurden Server und ML ohne Backup-Erweiterung gestartet; der Server meldete `pong`, und seine Mounts enthielten weder Gate, ACK noch Dump. |
| x86_64-Images | Immich-Server, ML, Helper, Backrest sowie Nextcloud-Writer und -Helper zusätzlich für `linux/amd64` gebaut und unter Emulation gestartet. UID 999 bzw. 33, ausführbare Skripte und PostgreSQL-Clientversion stichprobenartig geprüft. Die vollständigen SFTP-/Recovery-Läufe wurden auf ARM64 durchgeführt. |
| Früherer Dump-Pfad | Mit frischem x86_64-Immich, x86_64-PostgreSQL und ARM64-Backrest wurde der damals vorgesehene separate Pfad vollständig über SFTP gesichert. START, Sicherung und END waren erfolgreich; der Snapshot-Dump stimmte per SHA-256 mit dem veröffentlichten Dump überein. Der daraus restaurierte Snapshot bestand den damaligen x86_64-Prüfcontainer mit einem Asset, den Erweiterungen und `amcheck`. |
| x86_64-Backrest im Volltest | Zwei QEMU-Versuche scheiterten; Backrest startete nach einem `SIGSEGV` neu. Die Pause wurde aufgehoben und kein erfolgreicher Snapshot gemeldet. Derselbe x86-Immich-Stack funktionierte mit ARM64-Backrest und anschließend mit x86_64-Backrest unter Rosetta. Ein vollständiger SFTP-Lauf samt Dump-Prüfsumme bestand unter Rosetta. Der Vergleich deutet auf einen Emulationszusammenhang; die genaue Ursache ist nicht bewiesen. |
| x86_64-Fehlerfälle unter Rosetta | SFTP-Verbindungsabbruch während der Pause: Sicherung fehlgeschlagen, END erfolgreich, Pause aufgehoben. Server, ML und Helper während einer weiteren Pause neu gestartet; Pause blieb bestehen. Ein fremdes FINISH wurde abgewiesen; nach Testabbruch ohne END stellte der Watchdog wieder her. Ein verspätetes FINISH wurde ebenfalls abgewiesen. Nextcloud wurde mit gestopptem Immich-Helper erfolgreich gesichert. Rosetta war registriert und `qemu-x86_64` deaktiviert. |
| Zusätzliche parallele x86_64-Anforderungen | Beide Testanfragen wurden gestartet; Immich war aktiv, Nextcloud wartete. Nach Unterbrechung der Arbeit wurden beide Testläufe kontrolliert abgebrochen und die Immich-Pause freigegeben. Dieser Zusatzlauf gilt nicht als bestanden. |

## Noch offen

- Deploy-Sperren bei tatsächlich gleichzeitig aktiven Schreibpausen unter Last;
  Backrest serialisierte die beiden getesteten Anforderungen.
- Fehlendes END bei weiteren Abschlusszuständen als dem getesteten Abbruch.
- Restore-Prüfjob mit repräsentativen Alben, Medienklassen und größerem
  Datenbestand; die Laborprobe enthielt ein Asset und keine Alben.
- Lauf auf nativer x86_64-Hardware vor Produktionsfreigabe: vollständiger
  x86_64-Sicherungs- und Recovery-Lauf unter Rosetta bestanden, QEMU-Versuche
  mit Backrest-Speicherzugriffsfehler fehlgeschlagen.

Ein Docker-Labor ersetzt nicht die Prüfung der produktiven Konfiguration.

## Vorgaben zur Speicherung

Eine separate Dump-Freigabe ist nicht erforderlich. Der Eigentümer akzeptiert
den Zugriff des Immich-Servers auf `/data/backups/backrest`; die SMB- und
NFS-Konfiguration des NAS ist nicht Bestandteil dieser Implementierung.

## Freigabematrix

Die vollständigen Sicherungs- und Restoreläufe unten verwendeten frühere
Dump-Pfade. Ein End-to-End-Lauf mit `immich-photo/backups/backrest` ist noch
offen; die bestandene Pfad- und Compose-Prüfung ersetzt diesen Nachweis nicht.
Ein Versuch, die vorhandenen Testimages mit den geänderten Skripten zu
aktualisieren, scheiterte am lokalen Docker-Build: Buildx ist nicht vorhanden,
und der alternative Builder konnte die emulierten Basisimages nicht verwenden.
Es wurde deshalb kein neuer Sicherungs- oder Restorelauf behauptet.

| Kriterium | Stand | Nachweis oder Grenze |
|---|---|---|
| Getrennte Basiskonfiguration | Labor bestanden | Beide Basis-Container starten ohne Immich-Backup-Secret und -Netz; Konfigurations- und Fallbacktests bestanden. |
| Nextcloud bei fehlendem Immich-Helper | Labor bestanden | Echter Nextcloud-Lauf mit beiden Hooks und SFTP bei gestopptem Immich-Helper. |
| Parallele Anforderungen | Labor bestanden, eingeschränkt | Beide Anfragen angenommen und erfolgreich; Backrest serialisierte sie. Wirklich gleichzeitige Schreibpausen und Deploy-Rennen bleiben offen. |
| Immich-Sicherung und SFTP-Abbruch | Labor bestanden | Vollständiger Lauf samt Dump-Prüfsumme im Snapshot; separater Transferabbruch mit sicherer Wiederaufnahme. |
| Neustarts und verspäteter Abschluss | Labor bestanden, eingeschränkt | Server, Helper und ML während Pause neu gestartet; fremdes und verspätetes FINISH abgewiesen. Fehlendes END mit abgebrochenem Lauf geprüft; weitere Endzustände offen. |
| Image- und Dateirechte | Eingeschränkt | Pinned Images auf ARM64 und x86_64 gebaut; vollständiger x86_64-Lauf unter Rosetta bestanden. QEMU-Backrest stürzte ab; die Ursache ist nicht nachgewiesen. Ein nativer x86_64-Volltest bleibt offen. |
| Restore | Labor bestanden, eingeschränkt | Tatsächlicher Restore-Container auf ARM64 und emuliertem x86_64, PostgreSQL 14, Erweiterungen, eine Medienprüfsumme und `amcheck`; Datensatz mit einem Asset, ohne Alben. |
| Zugriff auf Dump | Akzeptiert | Der Immich-Server darf auf den Dump unter `/data/backups/backrest` zugreifen. |
| Native Rotation | Bestanden | Die Cleanup-Methode von Immich 4.0.1 verarbeitet das Unterverzeichnis `backrest` nicht. |
| Review: gemeinsame Start- und Deploy-Sperren | Teilweise geprüft | Backrest prüft auch den Immich-Hold und Alarm; ein fehlgeschlagener Immich-Start bricht die übrige Stack-Schleife nicht mehr ab. Guard- und Konfigurationsprüfungen bestanden; der Linux-`flock`-Paralleltest war auf dem lokalen Mac nicht ausführbar. |
| Unterbrochener Pausenübergang | Risiko akzeptiert | Der Eigentümer akzeptiert das Restrisiko; die nicht vollständig getestete manuelle Wiederherstellung ist in `BACKUP-HANDOFF.md` beschrieben. |
| Betriebliche Übergabe | Vorbereitet | Zwischenlauf laut Eigentümer in Snapshot `a24d355e` geprüft. Native Uhrzeit, Abnahme und später Planquellen mit dem Unraid-Agenten abstimmen. |
| Merge / Deployment | Nicht freigegeben | Separater Review und ausdrückliche Produktionsfreigabe erforderlich. |
