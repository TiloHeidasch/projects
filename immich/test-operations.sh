#!/bin/bash
# Tests run identity parsing with synthetic Backrest responses, without a server.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=backup/hooks/immich-operations.sh
source "$repo/backup/hooks/immich-operations.sh"
fixture='{"operations":[
  {"planId":"immich","id":"123","flowId":"f","unixTimeStartMs":"1797894567123","unixTimeEndMs":null,"status":"STATUS_INPROGRESS","operationBackup":{"dryRun":false}},
  {"planId":"immich","flowId":"f","status":"STATUS_INPROGRESS","operationRunHook":{"parentOp":"123","condition":"CONDITION_SNAPSHOT_START","name":"command hook plan/immich/hook/1"}}
]}'
[[ $(immich_run START <<<"$fixture") == 123-1797894567123 ]]
dry=$(jq '.operations[0].operationBackup.dryRun=true' <<<"$fixture")
if immich_run START <<<"$dry" >/dev/null 2>&1; then echo 'Dry run accepted' >&2; exit 1; fi
ambiguous=$(jq '.operations += [.operations[1]]' <<<"$fixture")
if immich_run START <<<"$ambiguous" >/dev/null 2>&1; then echo 'Ambiguous hook accepted' >&2; exit 1; fi
[[ $(immich_status 123-1797894567123 <<<"$fixture") == active ]]
terminal=$(jq '.operations[0] |= (.status="STATUS_SUCCESS" | .unixTimeEndMs="1797894568000")' <<<"$fixture")
[[ $(immich_status 123-1797894567123 <<<"$terminal") == terminal ]]
if immich_status 124-1797894567123 <<<"$terminal" >/dev/null 2>&1; then
  echo 'Unknown run accepted' >&2
  exit 1
fi
end=$(jq '.operations[1].operationRunHook.condition="CONDITION_SNAPSHOT_END"' <<<"$fixture")
[[ $(immich_run END <<<"$end") == 123-1797894567123 ]]
if immich_run START <<<"$end" >/dev/null 2>&1; then echo 'Wrong hook event accepted' >&2; exit 1; fi
echo 'PASS: run identity, dry-run rejection, ambiguity and terminal status'
