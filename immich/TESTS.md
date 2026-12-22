# Prüfstand des Entwurfs

Keine dieser Prüfungen ist eine Freigabe für Produktion. Die Linux-VM ist
isoliert und verwendet ausschließlich synthetische Daten.

## Lokal wiederholbar

| Prüfung | Kommando | Stand |
|---|---|---|
| Backrest und Immich ohne und mit optionaler Backup-Anbindung; Fallback mit Test-Doubles | `bash immich/test-backrest-independence.sh` | bestanden; kein Docker-Start |
| Statusformate, Hold und Alarm | `bash immich/test-guard.sh` | bestanden |
| Laufzuordnung, Dry-Run, Mehrdeutigkeit und Abschlussstatus | `bash immich/test-operations.sh` | bestanden; synthetische Antworten |
| Pfadklassifikation für Freigaben, Platten und Pools | `bash immich/test-storage-path.sh` | bestanden; keine vollständige Alias-Prüfung |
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

## Noch offen

- Echte Container-Builds und -Starts, einschließlich Rechten und ausführbaren
  Image-Dateien, jeweils mit und ohne Immich-Netz und -Secret.
- SFTP-Fehler, fehlendes END mit echtem Backrest, Helper- und ML-Writer-Neustart während der Pause,
  verspätetes Finish und Recovery anhand echter Backrest-Operationen.
- Gleichzeitige Nextcloud-/Immich-Anforderungen und Deploy-Sperren unter Last;
  unveränderte Nextcloud-Hooks samt tatsächlichem Backrest-Lauf.
- Vollständiger Restore-Prüfjob unter den vorgesehenen Rechten mit
  Snapshot-Medien und Prüfsummen; Prüfung von Export-Aliasen und fremden
  Schreibzugriffen.

Die VM prüft weder die produktive Freigabekonfiguration noch die Architektur
von Backrest und seinen Netzwerken unter Docker. Fehlende Prüfungen nicht als
erfolgreich interpretieren.
