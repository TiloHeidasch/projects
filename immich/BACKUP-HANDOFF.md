# Immich-Backup: Übergabe für Stufe A

Der PR ist zur Prüfung vorbereitet. Weder den Backrest-Plan ändern noch mergen
oder ausrollen, bevor die gesonderte Freigabe erteilt wurde.

## Bestand und Voraussetzungen

- Der Eigentümer bestätigt: Der fertige v4-Dump wurde zusätzlich gesichert
  und im Snapshot `a24d355e` überprüft. Vorhandene Dumps und Snapshots bleiben
  erhalten. Dieser Zwischenstand allein garantiert noch keinen konsistenten
  Wiederherstellungspunkt.
- Der Eigentümer bestätigt: Alle Medien werden ausschließlich über Immich
  verwaltet; externe Bibliotheken werden nicht genutzt. Der vorhandene
  Bibliothekseintrag allein blockiert die Sicherung nicht. Assets außerhalb
  des verwalteten Medienbaums werden weiterhin abgewiesen.
- Es wird keine zusätzliche Unraid-Freigabe benötigt. Der Dump liegt unter
  `/mnt/user/immich-photo/backups/backrest/immich.sql.gz`; Immich darf auf
  dieses Verzeichnis zugreifen. Steuerdateien und das separate Secret liegen
  außerhalb des Medienbaums unter `/mnt/user/appdata/immich/backup-control`.
  Die SMB-/NFS-Konfiguration des NAS ist nicht Bestandteil dieses Auftrags.
- Native Immich-Dumps bleiben erhalten. Der Entwurf verlangt über die Immich-UI
  einen separaten nativen Zeitplan um 21:00 UTC; während 20 und 21 Uhr UTC wird
  keine Pause begonnen. Die lokale Uhrzeit variiert mit der Sommerzeit.
  Überschneidungen des Backrest-Laufs mit Nextcloud und Vaultwarden sind vor
  der Aktivierung gemeinsam aufzulösen.

## Vorgesehene spätere Planänderung

Nur nach Infrastrukturabnahme und gemeinsamer Freigabe:

- START-Hook: `bash /opt/immich/immich.sh prepare`
- END-Hook: `bash /opt/immich/immich.sh finish`
- Status im Backrest-Container: `bash /opt/immich/immich.sh status`
- Frischer Dump aus dem Snapshot:
  `/backup/immich-photo/backups/backrest/immich.sql.gz`.
- Originale unter `/backup/immich-photo/library`, `upload`, `profile` und
  `encoded-video` sowie die erforderlichen `.immich`-Markierungen einbeziehen.
  Den Dump unter `/backup/immich-photo/backups/backrest/immich.sql.gz` im
  selben Plan und Snapshot ausdrücklich einschließen.
  `encoded-video` nicht pauschal ausschließen: Dort liegen auch Originale.
  PGDATA, Modellcache und temporäre Dump-Dateien präzise ausschließen.
- Repository-Hooks und Aufbewahrung bleiben unverändert. Die genauen Quellen
  und Ausschlüsse müssen anhand der tatsächlichen Verzeichnisstruktur
  gemeinsam geprüft werden.

## Bisherige Evidenz und offene Prüfungen

Ein isolierter Labordurchlauf mit Immich 4.0.1 und dem PostgreSQL-14-Image
zeigte den Abschluss eines langsamen Uploads, das Warten auf einen aktiven
Queue-Eintrag, Pause und Wiederaufnahme sowie einen Restore des erzeugten Dumps
mit VectorChord und pgvector. Ein erneuter VM-Lauf bestand außerdem die
synthetischen Tests für einen aktiven nativen Dump, einen fehlgeschlagenen
Dump-Prozess und einen abgebrochenen START. Ein späteres Docker-Labor ergänzte
echte Images, Laufzeitrechte, Backrest und SFTP sowie einen vollständigen
Restore-Prüfjob mit einem synthetischen Asset.
Diese vollständigen Sicherungs- und Restoreläufe nutzten frühere Dump-Pfade;
für den aktuellen Pfad ist ein entsprechender Lauf noch nicht nachgewiesen.

Offen sind insbesondere Deploy-Rennen bei gleichzeitig aktiven Schreibpausen,
Recovery bei weiteren Abschlusszuständen und ein repräsentativerer Restore mit
Alben und Medienklassen.
Die optionale Datei `backup/compose.immich.yaml` bindet das Immich-Steuernetz
und -Secret nur bei erfolgreicher Immich-Vorprüfung ein;
`immich/compose.backup.yaml` ergänzt die gesteuerten Writer und den Helper.
Ohne die Zusätze bleiben die Basiskonfigurationen eigenständig. Basisstarts
und ein Nextcloud-Backrest-Lauf bei gestopptem Immich-Helper wurden in einem
isolierten Docker-Labor geprüft; Details und verbleibende Grenzen stehen in
`immich/TESTS.md`. Eine bestehende oder ungeklärte Schreibpause darf auch beim
Fallback nicht übergangen werden.
Die notwendige Ausfallzeit ist erst nach vollständiger Messung bezifferbar.

## Alarm und Rückbau

Bei Alarm oder unklarem Status weder Sperrdateien pauschal löschen noch Prozesse
automatisch freigeben. Der Eigentümer akzeptiert das verbleibende Risiko eines
Absturzes während des Pausenaufbaus oder der Wiederaufnahme. Die folgende
manuelle Wiederherstellung ist nicht als vollständiger End-to-End-Test belegt
und erfordert einen fachkundigen Operator:

1. Neue Backupstarts und Deployments organisatorisch aussetzen. Backrest-
   Operationen über dessen Oberfläche und den Helper-Status mit
   `docker exec backup-backrest-1 bash /opt/immich/immich.sh status` prüfen;
   Lauf-ID und Status, Containerzustände und relevante Logs sichern. Kein
   Secret oder Inhalt der Authorization-Datei ausgeben.
2. Unter `/mnt/user/appdata/immich/backup-control` die Zustandsdatei
   `state/run` und die Marker in `gate`, `server` und `ml` dokumentieren.
   Besonders `gate/hold`, die jeweiligen `*.request`, `server/pending` sowie
   `blocked`-Marker und deren Laufzuordnung beachten. Auch Redis-Warteschlangen
   und laufende Immich-Prozesse auf tatsächlichen Zustand prüfen.
3. Solange ein zugehöriger Backrest-Lauf aktiv oder sein Status unbekannt ist,
   keine Writer freigeben und keinen Rückbau ausführen. Einen aktiven Lauf
   kontrolliert beenden und seinen endgültigen Status abwarten. Bei
   `prepared` und eindeutig beendetem Lauf dem Helper zunächst Gelegenheit zur
   automatischen Recovery geben.
4. Bei verbliebenem `acquiring`, `dumping`, `releasing`, `blocked` oder
   mehrdeutiger Queue-Änderung den Zustand anhand der Lauf-ID und des Codes in
   `immich/control/backup.sh`, `writer.sh` und `queues.sh` fachkundig
   abgleichen. Nur diesem Lauf eindeutig zuordenbare Sperren und pausierte
   Queues nach bestätigtem Laufende einzeln bereinigen; bei `server/pending`
   den tatsächlichen Redis-Zustand feststellen, statt die Datei blind zu
   entfernen. Keine pauschalen Lösch- oder Redis-Kommandos verwenden.
5. Erst nach geklärtem Zustand und unter GitOps-Sperren die Writer geordnet
   wiederherstellen. API, ML, Worker und Warteschlangen sowie den aufgelösten
   Helper-Status prüfen; danach bei Bedarf den Rückbau im nächsten Abschnitt
   durchführen. Bleibt die Zuordnung unklar, pausiert lassen und eskalieren.

Es wurden keine Produktivdienste oder aktiven Backrest-Pläne geändert.

## Stufe A: vorgesehene Reihenfolge auf mini

Noch nicht ausführen: Merge, Aktivierung und Ausfallzeit erfordern die
gesonderte Freigabe. Das Restrisiko einer unterbrochenen Pause wurde vom
Eigentümer akzeptiert; die manuelle Wiederherstellung steht oben.

1. Erledigt laut Eigentümer: zusätzlicher v4-Dump im überprüften Snapshot
   `a24d355e`. Den produktiven Plan nicht ändern; Snapshots erhalten.
2. Vor Merge und geplanter Aktivierung Commit, Host-Checkout und lokale
   Änderungen prüfen. `99_all.sh`, `10_start-all.sh` und `11_recreate_all.sh`
   nicht für diese gezielte Stufe verwenden: sie erfassen weitere Stacks und
   wählen bei erfolgreicher Immich-Vorprüfung die Integration automatisch.
3. Nach ausdrücklicher Freigabe die Images und die optionalen Compose-
   Konfigurationen für Immich und Backrest vorbereiten. Auf inaktive und
   nicht unmittelbar anstehende Backrest-Läufe sowie einen aufgelösten
   Nextcloud- und Immich-Status prüfen; GitOps-Sperren während der jeweiligen
   Umschaltung halten. Keine Nextcloud-Container ersetzen.
4. Zuerst Immich-Server, ML und Helper mit `compose.yaml`,
   `compose.override.yaml` und `compose.backup.yaml` kontrolliert umstellen,
   Datenbank und Broker nicht ersetzen. API, Worker und Helper prüfen. Danach
   nur Backrest mit `compose.yaml`, `compose.override.yaml` und
   `compose.immich.yaml` umstellen; Nextcloud-Hooks und Backrest-Konfiguration
   unverändert lassen. Gesundheit von Backrest und Nextcloud prüfen.
5. Den End-to-End-Test mit neuem Pfad einschließlich gemeinsamer Snapshot-
   Quellen, Wiederaufnahme und isoliertem Restore im Rahmen der ausdrücklich
   freigegebenen Infrastrukturabnahme durchführen. Der produktive
   Immich-Plan bleibt unverändert; eine separate Testmöglichkeit ist vorab
   mit dem Unraid-Agenten festzulegen. Änderungen an produktiven Plan-Hooks
   und Quellen gehören erst in die gesondert freigegebene Stufe B.

**Rückbau bei ruhendem System:** Nur wenn Backrest nachweislich inaktiv ist,
kein Immich-Hold, Alarm oder offener Writer-Status vorliegt und die GitOps-
Sperren gehalten werden, den zuvor laufenden, geprüften Backrest-Stand und
anschließend die ursprünglichen Immich-Server- und ML-Compose-Definitionen
gezielt wiederherstellen. Datenbank, Broker, Nextcloud, Dumps und Snapshots
unverändert lassen; API, Worker und Nextcloud prüfen. Für einen Abbruch
während `acquiring`, `dumping` oder `releasing` zunächst die oben beschriebene
manuelle Wiederherstellung durchführen; nicht pauschal entsperren oder
Container ersetzen.
