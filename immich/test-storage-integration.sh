#!/bin/bash
# Disposable Colima laboratory only. Docker and export results are test doubles.
set -euo pipefail
[[ $(hostname) == colima-immich-pr2 && $EUID == 0 ]]
repo=$(cd "$(dirname "$0")/.." && pwd)
share_dir=/boot/config/shares
[[ ! -e $share_dir/immich-photo.cfg && ! -e $share_dir/immich-db-backup.cfg ]]
work=$(mktemp -d)
made_share_dir=false
if [[ ! -d $share_dir ]]; then mkdir -p "$share_dir"; made_share_dir=true; fi
cleanup() {
  rm -f "$share_dir/immich-photo.cfg" "$share_dir/immich-db-backup.cfg"
  if $made_share_dir; then rmdir "$share_dir" 2>/dev/null || :; fi
  rm -rf "$work"
}
trap cleanup EXIT
for share in immich-photo immich-db-backup; do
  printf 'shareExport="-"\nshareExportNFS="-"\n' >"$share_dir/$share.cfg"
done
mkdir "$work/bin"
cat >"$work/bin/findmnt" <<'STUB'
#!/bin/bash
printf '%s\n' '/mnt/user shfs fuse.shfs' '/mnt/user0 shfs fuse.shfs' '/mnt/disk1 /dev/md1p1 xfs'
if [[ ${LAB_ALIAS:-false} == true ]]; then printf '%s\n' '/srv/alias /dev/md1p1[/immich-db-backup] xfs'; fi
STUB
cat >"$work/bin/testparm" <<'STUB'
#!/bin/bash
if [[ ${LAB_SMB:-false} == true ]]; then printf '    path = /mnt/user/immich-photo\n'; fi
STUB
cat >"$work/bin/exportfs" <<'STUB'
#!/bin/bash
if [[ ${LAB_NFS:-false} == true ]]; then printf '/mnt/user/immich-db-backup *(rw)\n'; fi
exit 0
STUB
cat >"$work/bin/docker" <<'STUB'
#!/bin/bash
case $1 in
  ps) echo lab ;;
  inspect) cat "$LAB_INSPECT" ;;
  *) exit 1 ;;
esac
STUB
chmod 0755 "$work/bin/"*
export PATH="$work/bin:$PATH" LAB_INSPECT="$work/inspect.json"
cat >"$LAB_INSPECT" <<'JSON'
[
  {"Name":"/immich-immich-server-1","Config":{"Labels":{"com.docker.compose.service":"immich-server"}},
   "HostConfig":{"Privileged":false,"CapAdd":null,"Devices":null,"PidMode":"","NetworkMode":""},
   "Mounts":[
     {"Source":"/mnt/user/immich-photo","Destination":"/data","RW":true},
     {"Source":"/mnt/user/appdata/immich/server-cache","Destination":"/cache","RW":true},
     {"Source":"/etc/localtime","Destination":"/etc/localtime","RW":false},
     {"Source":"/mnt/user/immich-db-backup/.control/gate","Destination":"/gate","RW":false},
     {"Source":"/mnt/user/immich-db-backup/.control/server","Destination":"/ack","RW":true}]},
  {"Name":"/backup-backrest-1","Mounts":[{"Source":"/mnt/user","Destination":"/backup","RW":false}]},
  {"Name":"/immich-immich-backup-helper-1","Mounts":[
     {"Source":"/mnt/user/immich-db-backup/dump","Destination":"/dump","RW":true}]}
]
JSON
bash "$repo/immich/storage.sh"
if LAB_SMB=true bash "$repo/immich/storage.sh"; then echo 'SMB export accepted' >&2; exit 1; fi
if LAB_NFS=true bash "$repo/immich/storage.sh"; then echo 'NFS export accepted' >&2; exit 1; fi
if LAB_ALIAS=true bash "$repo/immich/storage.sh"; then echo 'Mount alias accepted' >&2; exit 1; fi
jq '.[0].Mounts += [{"Source":"/mnt/user/immich-db-backup/dump","Destination":"/leak","RW":false}]' "$LAB_INSPECT" >"$work/leak.json"
if LAB_INSPECT="$work/leak.json" bash "$repo/immich/storage.sh"; then echo 'Read-only dump leak accepted' >&2; exit 1; fi
ln -s /mnt/user/immich-db-backup/dump "$work/dump-alias"
jq --arg source "$work/dump-alias" '. += [{"Name":"/unknown","Mounts":[{"Source":$source,"Destination":"/alias","RW":false}]}]' "$LAB_INSPECT" >"$work/symlink.json"
if LAB_INSPECT="$work/symlink.json" bash "$repo/immich/storage.sh"; then echo 'Symlinked dump leak accepted' >&2; exit 1; fi
jq '.[0].HostConfig.Privileged=true' "$LAB_INSPECT" >"$work/privileged.json"
if LAB_INSPECT="$work/privileged.json" bash "$repo/immich/storage.sh"; then echo 'Privileged server accepted' >&2; exit 1; fi
echo 'PASS: full storage preflight accepts safe fixture and rejects exports, aliases and dump leaks'
