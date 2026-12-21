#!/bin/bash
# Both peers independently bind the active plan hook to its parent operation.
operations() {
  curl -q -fsS --noproxy '*' --max-time 4 -H 'Content-Type: application/json' \
    -d '{"selector":{"planId":"nextcloud"},"lastN":100}' \
    "http://$1:9898/v1.Backrest/GetOperations"
}

run_id() {
  jq -er --arg event "CONDITION_SNAPSHOT_$1" '
    def unique_one: if length == 1 then .[0] else error("ambiguous operation") end;
    [.operations[] | select(.planId == "nextcloud")] as $ops |
    [$ops[] | select(.status == "STATUS_INPROGRESS" and
      .operationRunHook.condition == $event and
      (.operationRunHook.name | contains("plan/nextcloud/hook/")))] | unique_one as $hook |
    [$ops[] | select(.id == $hook.operationRunHook.parentOp and .flowId == $hook.flowId and
      .operationBackup != null and .operationBackup.dryRun != true and
      .unixTimeEndMs == null and (.status == "STATUS_INPROGRESS" or .status == "STATUS_WARNING"))] |
    unique_one | (.id + "-" + .unixTimeStartMs) | select(test("^[1-9][0-9]{0,18}-[0-9]{13}$"))'
}
