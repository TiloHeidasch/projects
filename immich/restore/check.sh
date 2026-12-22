#!/bin/bash
# Only a single snapshot's restore tree, no live database, no user output.
set -euo pipefail
umask 077
exec 2>/dev/null
export PATH=/usr/lib/postgresql/14/bin:$PATH
export PGHOST=/var/lib/postgresql/data PGUSER=postgres PGPORT=55438 PGDATABASE=verify
unset PGPASSWORD PGSERVICE PGSERVICEFILE PGHOSTADDR PGOPTIONS
stage=isolation
cleanup() {
  local rc=$?
  trap - EXIT
  if [[ -f $PGHOST/test/postmaster.pid ]]; then pg_ctl -D "$PGHOST/test" -m fast -w stop >/dev/null || rc=1; fi
  if (( rc )); then echo "FAILED: $stage"; fi
  exit "$rc"
}
trap cleanup EXIT
[[ $EUID == 999 && $(stat -f -c %T "$PGHOST") == tmpfs && ! -e $PGHOST/test ]]
awk 'NR>1 && $1!="lo" {exit 1}' /proc/net/route
if [[ -r /proc/net/ipv6_route ]]; then awk '$NF!="lo"{exit 1}' /proc/net/ipv6_route; fi
[[ $(pg_restore --version) == *' 14.'* ]]
cd "$PGHOST"
dump=/evidence/immich-photo/backups/backrest/immich.sql.gz
[[ -f $dump && ! -L $dump && -s $dump && $(realpath "$dump") == "$dump" ]]
stage=cluster
initdb -D test --auth-local=trust --auth-host=reject -U postgres --no-locale --encoding=UTF8 >/dev/null
pg_ctl -D test -l "$PGHOST/server.log" -o "-h '' -p $PGPORT -k $PGHOST -c shared_preload_libraries=vchord.so,vectors.so -c unix_socket_permissions=0700" -w start >/dev/null
createdb -T template0 verify
sql() { psql -XAtqw -v ON_ERROR_STOP=1 "$@"; }
stage=restore
gzip -dc "$dump" | sed "s/^SELECT pg_catalog.set_config('search_path', '', false);$/SELECT pg_catalog.set_config('search_path', 'public, pg_catalog', true);/" |
  sql --single-transaction >/dev/null
stage=extensions
[[ $(sql -c "SELECT current_setting('listen_addresses')='' AND
  (SELECT extversion FROM pg_extension WHERE extname='vchord')='0.4.3' AND
  (SELECT extversion FROM pg_extension WHERE extname='vector')='0.8.1' AND
  EXISTS(SELECT 1 FROM pg_available_extensions WHERE name='vectors' AND default_version='0.2.0' AND installed_version IS NULL) AND
  NOT EXISTS(SELECT 1 FROM pg_index WHERE NOT indisvalid OR NOT indisready)") == t ]]
stage=relations
counts=$(sql -c 'SELECT (SELECT count(*) FROM album),(SELECT count(*) FROM asset),
  (SELECT count(*) FROM album_asset a LEFT JOIN album b ON a."albumId"=b.id LEFT JOIN asset s ON a."assetId"=s.id WHERE b.id IS NULL OR s.id IS NULL),
  (SELECT count(*) FROM asset_file f LEFT JOIN asset s ON f."assetId"=s.id WHERE s.id IS NULL),
  (SELECT count(*) FROM "user" WHERE "isAdmin" AND "deletedAt" IS NULL)')
IFS='|' read -r albums assets orphan_links orphan_files admins <<<"$counts"
[[ $counts =~ ^[0-9]+(\|[0-9]+){4}$ ]]
echo "albums=$albums assets=$assets orphan_album_links=$orphan_links orphan_asset_files=$orphan_files"
(( assets>0 && admins>0 && orphan_links==0 && orphan_files==0 ))
stage=originals
# A deterministic sample from EACH source class, including original video paths.
sql -z -0 -c "SELECT \"originalPath\",encode(checksum,'hex') FROM
  (SELECT *,row_number() OVER (PARTITION BY split_part(\"originalPath\",'/',3) ORDER BY id) AS n FROM asset
   WHERE \"deletedAt\" IS NULL AND NOT \"isExternal\") sample WHERE n<=3 ORDER BY id" >samples
checked=0
while IFS= read -r -d '' path && IFS= read -r -d '' checksum; do
  [[ $path =~ ^/data/(library|upload|profile|encoded-video)/ && $checksum =~ ^[a-f0-9]{40}$ ]]
  file=/evidence/immich-photo/${path#/data/}
  [[ -f $file && $(realpath "$file") == "$file" && $(sha1sum <"$file" | cut -d' ' -f1) == "$checksum" ]]
  ((++checked))
done <samples
(( checked>0 ))
stage=integrity
pg_amcheck --install-missing --heapallindexed --parent-check --database=verify >amcheck.log 2>&1
echo "restore=ok pg14 vchord=0.4.3 vector=0.8.1 vectors=available-only samples=$checked amcheck=ok"
