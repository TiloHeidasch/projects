#!/bin/bash
# No arguments, no connection parameters from the calling host, no row output.
set -euo pipefail
umask 077
exec 2>/dev/null
stage=isolation
cleanup() {
  local rc=$?
  trap - EXIT
  if [[ -n ${cluster:-} && -f $cluster/postmaster.pid ]]; then
    pg_ctl -D "$cluster" -m fast -w stop >/dev/null || rc=1
  fi
  if (( rc != 0 )); then echo "FAILED: $stage"; fi
  exit "$rc"
}
trap cleanup EXIT
stage=uid
[[ $EUID == 999 ]]
stage=directory
[[ $PWD == /var/lib/postgresql/data ]]
stage=ramfs
[[ $(stat -f -c %T .) == tmpfs && -w . ]]
stage=network
# Unraid can expose bonding_masters (not an interface) and dormant kernel
# tunnel devices even in the Docker 'none' namespace. Reject any usable link.
[[ -d /sys/class/net/lo ]]
for device in /sys/class/net/*; do
  [[ -d $device && ${device##*/} != lo ]] || continue
  flags=$(<"$device/flags")
  [[ $flags =~ ^0x[0-9a-fA-F]+$ && $(<"$device/operstate") == down ]]
  (( (flags & 1) == 0 ))
done
awk 'NR>1 && $1!="lo" {exit 1}' /proc/net/route
if [[ -r /proc/net/ipv6_route ]]; then awk '$NF!="lo" {exit 1}' /proc/net/ipv6_route; fi
if [[ -r /proc/net/if_inet6 ]]; then awk '$NF!="lo" {exit 1}' /proc/net/if_inet6; fi
stage=client
[[ $(pg_restore --version) == *' 14.'* ]]
[[ ! -e cluster && ! -e snapshot.dump ]]
if [[ ${1:-} == preflight ]]; then
  command -v pg_amcheck >/dev/null
  echo 'Isolation preflight passed'
  exit 0
fi
stage=archive
cat >snapshot.dump
[[ $(stat -c %s snapshot.dump) == 25257008 && $(head -c5 snapshot.dump) == PGDMP ]]
pg_restore -l snapshot.dump >toc
expected=$(awk '$4=="TABLE" && $5=="DATA" && $6=="public" {n++} END {print n+0}' toc)
(( expected > 0 ))
stage=initdb
cluster=$PWD/cluster
export PGUSER=postgres PGHOST=$PWD PGDATABASE=restore_test PGPORT=55439 PGCONNECT_TIMEOUT=5
unset PGHOSTADDR PGOPTIONS PGSERVICE PGSERVICEFILE PGPASSWORD PGPASSFILE
initdb -D "$cluster" -U postgres --auth-local=trust --auth-host=reject --no-locale --encoding=UTF8 >/dev/null
pg_ctl -D "$cluster" -o "-h '' -k $PGHOST -p $PGPORT -c unix_socket_permissions=0700 -c shared_buffers=64MB -c max_connections=10" -l "$PWD/server.log" -w start >/dev/null
createdb -T template0 "$PGDATABASE"
sql() { psql -XAtq -v ON_ERROR_STOP=1 "$@"; }
[[ $(sql -c "SELECT current_setting('server_version_num')::int / 10000 = 14 AND current_setting('listen_addresses')='' AND NOT EXISTS (SELECT 1 FROM pg_tables WHERE schemaname='public')") == t ]]
stage=roles
# Recreate only inert role names needed by the archive, not login credentials.
awk '$4=="TABLE" && $5=="public" {print $NF}' toc | LC_ALL=C sort -u |
  while IFS= read -r owner; do
    [[ $owner == postgres ]] && continue
    [[ $owner =~ ^[a-zA-Z_][a-zA-Z0-9_-]*$ ]] || exit 1
    printf 'CREATE ROLE "%s" NOLOGIN;\n' "$owner"
  done | sql >/dev/null
stage=restore
pg_restore --exit-on-error --single-transaction --dbname="$PGDATABASE" snapshot.dump >/dev/null
stage=content
sql >summary <<'SQL'
CREATE TEMP TABLE counts (n bigint);
SELECT format('INSERT INTO counts SELECT count(*) FROM %I.%I', schemaname, tablename)
  FROM pg_tables WHERE schemaname='public' ORDER BY tablename
\gexec
SELECT count(*), sum(n),
 (SELECT count(*) FROM public.oc_users),
 (SELECT count(*) FROM public.oc_filecache),
 (SELECT count(*) FROM public.oc_filecache f JOIN public.oc_mimetypes m ON m.id=f.mimetype WHERE m.mimetype='httpd/unix-directory'),
 (SELECT count(*) FROM public.oc_share),
 (SELECT count(*) FROM public.oc_share s WHERE s.item_type IN ('file','folder') AND NOT EXISTS (SELECT 1 FROM public.oc_filecache f WHERE f.fileid=s.file_source)),
 (SELECT count(*) FROM public.oc_filecache f WHERE NOT EXISTS (SELECT 1 FROM public.oc_storages s WHERE s.numeric_id=f.storage)),
 (SELECT count(*) FROM pg_index WHERE NOT indisvalid OR NOT indisready),
 (SELECT count(*) FROM pg_constraint WHERE NOT convalidated),
 (SELECT count(*) FROM public.oc_users WHERE uid IS NULL OR uid=''),
 (SELECT count(*) FROM public.oc_share WHERE item_type IN ('file','folder'))
 FROM counts;
SQL
IFS='|' read -r tables rows users files directories shares missing_sources missing_storage invalid unvalidated empty_users file_shares <summary
for value in "$tables" "$rows" "$users" "$files" "$directories" "$shares" "$missing_sources" "$missing_storage" "$invalid" "$unvalidated" "$empty_users" "$file_shares"; do
  [[ $value =~ ^[0-9]+$ ]]
done
echo "archive_tables=$expected restored_tables=$tables rows=$rows users=$users empty_user_ids=$empty_users"
echo "filecache=$files directories=$directories missing_storage=$missing_storage shares=$shares file_folder_shares=$file_shares missing_sources=$missing_sources"
echo "invalid_indexes=$invalid unvalidated_constraints=$unvalidated"
(( tables == expected && users > 0 && files > 0 && directories > 0 && empty_users == 0 && invalid == 0 ))
stage=amcheck
pg_amcheck --install-missing --heapallindexed --parent-check --database="$PGDATABASE" >amcheck.log 2>&1
version=$(sql -c 'SHOW server_version_num')
[[ $version =~ ^14[0-9]{4}$ ]]
echo "restore=ok PostgreSQL=$version amcheck=ok"
