#!/bin/bash
# Verify Immich 4.0.1's installed cleanup code against a synthetic directory.
set -euo pipefail
archive=${1:?pass the previously retrieved Immich 4.0.1 server filesystem tar}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
tar -xOf "$archive" usr/src/app/server/dist/services/database-backup.service.js >"$work/service.js"
tar -xOf "$archive" usr/src/app/server/dist/utils/database-backups.js >"$work/names.js"
node --input-type=module - "$work/service.js" "$work/names.js" <<'NODE'
import {readFile} from 'node:fs/promises';
import assert from 'node:assert/strict';
const service = await readFile(process.argv[2], 'utf8');
const names = await readFile(process.argv[3], 'utf8');
const funcs = await import('data:text/javascript;base64,' + Buffer.from(names).toString('base64'));
const start = service.indexOf('    async cleanupDatabaseBackups() {');
const end = service.indexOf('    async restoreDatabaseBackup(', start);
assert(start >= 0 && end > start);
const make = new Function('getConfig', 'StorageCore', 'StorageFolder', 'isValidDatabaseRoutineBackupName',
  'isFailedDatabaseBackupName', 'path', `return class { ${service.slice(start, end)} }`);
const C = make(async () => ({backup:{database:{keepLastAmount:1}}}),
  {getBaseFolder:()=>'/backups'}, {Backups:'backups'},
  funcs.isValidDatabaseRoutineBackupName, funcs.isFailedDatabaseBackupName,
  await import('node:path'));
const deleted = [];
const obj = new C();
obj.logger = {debug(){}};
obj.storageRepository = {
  readdir: async () => ['backrest', 'immich-db-backup-20260101.sql.gz',
    'immich-db-backup-20260102.sql.gz', 'immich-db-backup-failed.sql.gz.tmp'],
  unlink: async path => deleted.push(path),
};
await obj.cleanupDatabaseBackups();
assert.deepEqual(deleted.sort(), ['/backups/immich-db-backup-20260101.sql.gz',
  '/backups/immich-db-backup-failed.sql.gz.tmp'].sort());
assert(!funcs.isValidDatabaseRoutineBackupName('backrest'));
assert(!funcs.isFailedDatabaseBackupName('backrest'));
console.log('PASS: native rotation does not enter or remove the backrest directory');
NODE
