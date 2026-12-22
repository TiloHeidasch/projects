# Immich-Backup: Arbeitsstand, nicht zur Aktivierung freigegeben

Dieser Branch ist ein Entwurf. Weder den Backrest-Plan ändern noch mergen oder
ausrollen, bevor die offenen Punkte geprüft und die Freigabe erteilt wurden.

## Bestand und Voraussetzungen

- Vor Produktivänderungen muss der Unraid-Agent den fertigen v4-Dump in einem
  zusätzlichen Backrest-Lauf sichern und dessen Vorhandensein im Snapshot
  prüfen. Vorhandene Dumps und Snapshots bleiben erhalten. Dieser Zwischenstand
  allein garantiert noch keinen konsistenten Wiederherstellungspunkt.
- Der Eigentümer bestätigt: Alle Medien werden ausschließlich über Immich
  verwaltet, externe Bibliotheken und SMB-Zugriff werden nicht benötigt.
  Eine frühere Bestandsaufnahme zeigte einen öffentlichen SMB-Export; die
  spätere lesende Prüfung zeigte SMB und NFS in der Share-Konfiguration als
  deaktiviert und keinen passenden geladenen Export. Vor der Aktivierung
  müssen Konfiguration und effektive Exporte erneut geprüft werden.
  Eine lesende Datenbankzählung ergab zuletzt null externe Assets, aber einen
  aktiven Bibliothekseintrag. Dieser Eintrag muss vor Aktivierung über die
  Immich-Oberfläche geklärt und gegebenenfalls entfernt werden; keine SQL-Änderung.
- Die separate private Freigabe `/mnt/user/immich-db-backup` ist vorgesehen. SMB- und
  NFS-Exporte und alle konkurrierenden Schreibzugriffe müssen ausgeschlossen
  werden. Die Erkennung von Aliasen und Mounts ist noch nicht ausreichend
  nachgewiesen.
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
  `/backup/immich-db-backup/dump/immich.sql.gz`.
- Originale unter `/backup/immich-photo/library`, `upload`, `profile` und
  `encoded-video` sowie die erforderlichen `.immich`-Markierungen einbeziehen.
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

Offen sind insbesondere Deploy-Rennen bei gleichzeitig aktiven Schreibpausen,
Recovery bei weiteren Abschlusszuständen, ein repräsentativerer Restore mit
Alben und Medienklassen sowie die gesondert dokumentierten Grenzen der
Host-Mount- und Exportprüfung.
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

Bei Alarm oder unklarem Status weder Sperrdateien löschen noch Prozesse
manuell freigeben. Backrest-Laufstatus, Helper und Worker gemeinsam prüfen;
ein sicherer, getesteter Rückbau ist vor der Freigabe noch zu dokumentieren.
Es wurden keine Produktivdienste oder aktiven Backrest-Pläne geändert.
