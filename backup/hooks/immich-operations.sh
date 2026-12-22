#!/bin/bash
immich_operations() {
  curl -q -fsS --noproxy '*' --max-time 5 -H 'Content-Type: application/json' \
    -d '{"selector":{"planId":"immich"},"lastN":100}' "http://$1:9898/v1.Backrest/GetOperations"
}

immich_run() {
  jq -er --arg event "CONDITION_SNAPSHOT_$1" '
    def one: if length==1 then .[0] else error("ambiguous Immich operation") end;
    [.operations[] | select(.planId=="immich")] as $ops |
    [$ops[]|select(.status=="STATUS_INPROGRESS" and .operationRunHook.condition==$event and
      (.operationRunHook.name|test("^command hook plan/immich/hook/[0-9]+$")))] | one as $hook |
    [$ops[]|select(.id==$hook.operationRunHook.parentOp and .flowId!=null and .flowId==$hook.flowId and
      .operationBackup!=null and .operationBackup.dryRun!=true and .unixTimeEndMs==null and
      (.status=="STATUS_INPROGRESS" or .status=="STATUS_WARNING"))] | one |
    (.id+"-"+.unixTimeStartMs) | select(test("^[1-9][0-9]{0,18}-[0-9]{13}$"))'
}

immich_status() {
  jq -er --arg id "$1" '
    [.operations[] | select(.planId=="immich")] as $ops |
    [$ops[]|select(.operationBackup!=null and .operationBackup.dryRun!=true and (.id+"-"+.unixTimeStartMs)==$id)] |
    select(length==1) | .[0] as $op |
    if ($op.status|IN("STATUS_INPROGRESS","STATUS_WARNING")) and $op.unixTimeEndMs==null then "active"
    elif ($op.unixTimeEndMs|tonumber?)>0 and
      (($op.status|IN("STATUS_SUCCESS","STATUS_WARNING","STATUS_USER_CANCELLED")) or
       ($op.status=="STATUS_ERROR" and any($ops[]; .operationRunHook.parentOp==$op.id and .flowId==$op.flowId and
        (.operationRunHook.name|test("^command hook plan/immich/hook/[0-9]+$")) and
        ((.operationRunHook.condition=="CONDITION_SNAPSHOT_START" and .status=="STATUS_ERROR") or
         .operationRunHook.condition=="CONDITION_SNAPSHOT_END")))) then "terminal" else "unknown" end'
}
