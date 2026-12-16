#!/usr/bin/env bash
# 離線 fixture：detector 在 dispatch 確認可信 run 後寫 reservation 終態，其餘一律 fail closed。
# 不連網、不寫任何真實 status；curl 與 sleep 皆以函式取代。
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export TEST_TMP="$tmp" RUNNER_TEMP="$tmp"
export GITHUB_REPOSITORY=example/hub GITHUB_SERVER_URL=https://example.test GITHUB_WORKSPACE="$root"
export GITHUB_RUN_ID=7 GITHUB_RUN_ATTEMPT=1 GITHUB_STEP_SUMMARY="$tmp/summary" GITHUB_EVENT_NAME=push
export HUB_TOKEN=hubtok-secret PRIVATE_REPOS_READ_TOKEN=readtok-secret STATUS_TOKEN=statustok-secret
export PRIVATE_REPOS_JSON='{"repo-01":"example/a","repo-02":"example/b","repo-03":"example/c","repo-04":"example/d","repo-05":"example/e","repo-06":"example/f"}'
export PRIVATE_REPO=example/a
sha="$(printf 'a%.0s' $(seq 40))"
export HEAD_SHA="$sha"
script="$root/scripts/common/confirm-dispatch-terminal.sh"
export run_url='https://example.test/example/hub/actions/runs/555'

# 以環境變數切換情境：DISPATCH_MODE RUN_MODE WRITE_MODE VERIFY_MODE EXISTING
curl() {
  local out="" url="" data="" method=GET prev="" arg code=200 body='{}' n
  for arg in "$@"; do
    case "$prev" in
      --output) out="$arg" ;;
      --data) data="$arg" ;;
      --request) method="$arg" ;;
    esac
    [[ "$arg" == https://api.github.com/* ]] && url="${arg#https://api.github.com}"
    prev="$arg"
  done
  echo "$method $url" >> "$TEST_TMP/calls"
  [[ -z "$data" ]] || printf '%s %s\n' "$url" "$data" >> "$TEST_TMP/posts"
  case "$method $url" in
    "GET /repos/example/a/pulls?"*)
      body="[{\"draft\":false,\"head\":{\"sha\":\"$HEAD_SHA\",\"repo\":{\"full_name\":\"example/a\"}}}]" ;;
    "GET /repos/example/"?"/pulls?"*) body='[]' ;;
    "GET /repos/example/a/commits/$HEAD_SHA/status?"*)
      case "${EXISTING:-none}" in
        none) body="{\"sha\":\"$HEAD_SHA\",\"total_count\":0,\"statuses\":[]}" ;;
        claim) body="{\"sha\":\"$HEAD_SHA\",\"total_count\":1,\"statuses\":[{\"context\":\"automation-hub/private-ci-dispatch\",\"state\":\"pending\"}]}" ;;
        terminal) body="{\"sha\":\"$HEAD_SHA\",\"total_count\":1,\"statuses\":[{\"context\":\"automation-hub/private-ci-dispatch\",\"state\":\"success\"}]}" ;;
      esac ;;
    "POST /repos/example/a/statuses/$HEAD_SHA")
      if [[ "$data" == *'"state":"pending"'* ]]; then
        code=201
        body="$(jq -c --argjson id 1001 '. + {id:$id}' <<<"$data")"
      else
        case "${WRITE_MODE:-ok}" in
          ok) code=201; body="$(jq -c --argjson id 1002 '. + {id:$id}' <<<"$data")"; touch "$TEST_TMP/terminal-written" ;;
          500) code=500; body='{"message":"boom"}' ;;
          badbody) code=201; body='{"id":"x"}'; touch "$TEST_TMP/terminal-written" ;;
          mismatch) code=201; body="$(jq -c --argjson id 1002 '. + {id:$id, state:"pending"}' <<<"$data")" ;;
        esac
      fi ;;
    "GET /repos/example/a/commits/$HEAD_SHA/statuses?"*)
      local claim="{\"id\":1001,\"context\":\"automation-hub/private-ci-dispatch\",\"state\":\"pending\"}"
      local term="{\"id\":1002,\"context\":\"automation-hub/private-ci-dispatch\",\"state\":\"success\"}"
      if [[ ! -f "$TEST_TMP/terminal-written" ]]; then
        body="[$claim]"
      else
        case "${VERIFY_MODE:-ok}" in
          ok) body="[$term,$claim]" ;;
          stale) body="[$claim]" ;;
          superseded) body="[{\"id\":1003,\"context\":\"automation-hub/private-ci-dispatch\"},$term,$claim]" ;;
          incomplete) body="$(jq -nc --argjson t "$term" '[range(100) | $t]')" ;;
          500) code=500; body='{}' ;;
        esac
      fi ;;
    "POST /repos/example/hub/actions/workflows/private-ci.yml/dispatches")
      case "${DISPATCH_MODE:-ok}" in
        ok) body="{\"workflow_run_id\":555,\"run_url\":\"https://api.github.com/repos/example/hub/actions/runs/555\",\"html_url\":\"$run_url\"}" ;;
        204) code=204; body='' ;;
      esac ;;
    "GET /repos/example/hub/actions/runs/555")
      n=$(($(cat "$TEST_TMP/run-gets" 2>/dev/null || echo 0) + 1)); echo "$n" > "$TEST_TMP/run-gets"
      local run="{\"id\":555,\"path\":\".github/workflows/private-ci.yml\",\"event\":\"workflow_dispatch\",\"head_branch\":\"main\",\"html_url\":\"$run_url\",\"repository\":{\"full_name\":\"example/hub\"}}"
      case "${RUN_MODE:-ok}" in
        ok) body="$run" ;;
        wrongpath) body="$(jq -c '.path=".github/workflows/other.yml"' <<<"$run")" ;;
        wrongevent) body="$(jq -c '.event="push"' <<<"$run")" ;;
        wrongbranch) body="$(jq -c '.head_branch="feature"' <<<"$run")" ;;
        wrongrepo) body="$(jq -c '.repository.full_name="attacker/hub"' <<<"$run")" ;;
        wrongid) body="$(jq -c '.id=556' <<<"$run")" ;;
        404) code=404; body='{}' ;;
        404once) if (( n == 1 )); then code=404; body='{}'; else body="$run"; fi ;;
        500) code=500; body='{}' ;;
      esac ;;
    *) code=404; body='{}' ;;
  esac
  [[ -z "$out" ]] || printf '%s' "$body" > "$out"
  printf '%s' "$code"
}
sleep() { echo "$1" >> "$TEST_TMP/sleeps"; }
export -f curl sleep

reset_case() {
  rm -f "$tmp/calls" "$tmp/posts" "$tmp/sleeps" "$tmp/terminal-written" "$tmp/run-gets" "$tmp/output"
  : > "$tmp/calls"; : > "$tmp/posts"; : > "$tmp/sleeps"; : > "$tmp/summary"
  unset DISPATCH_MODE RUN_MODE WRITE_MODE VERIFY_MODE EXISTING
}

count() { grep -c -- "$1" "$tmp/calls" || true; }

assert_no_leak() {
  # 私有 repo、token 與回應內容都不得進 log；::add-mask:: 指令本身是遮罩用途，排除。
  ! grep -Eq "example/[a-f]|hubtok|readtok|statustok|attacker" <(grep -v "::add-mask::" "$tmp/output")
}

write_dispatch_body() { printf '%s' "$1" > "$tmp/dispatch.json"; }
good_body="{\"workflow_run_id\":555,\"run_url\":\"https://api.github.com/repos/example/hub/actions/runs/555\",\"html_url\":\"$run_url\"}"

# 直接呼叫腳本：預期 exit code、輸出關鍵字、terminal POST 次數、run GET 次數、sleep 序列。
unit_case() {
  local label="$1" code="$2" body="$3" expected_rc="$4" expected_msg="$5" expected_posts="$6" expected_run_gets="$7" expected_sleeps="$8" rc
  write_dispatch_body "$body"
  set +e
  DISPATCH_CODE="$code" DISPATCH_FILE="$tmp/dispatch.json" bash "$script" > "$tmp/output" 2>&1
  rc=$?
  set -e
  [[ "$rc" == "$expected_rc" ]] || { echo "FAIL $label: rc=$rc"; cat "$tmp/output"; exit 1; }
  grep -Fq -- "$expected_msg" "$tmp/output" || { echo "FAIL $label: missing '$expected_msg'"; cat "$tmp/output"; exit 1; }
  [[ "$(count 'POST ')" == "$expected_posts" ]] || { echo "FAIL $label: POST count $(count 'POST ')"; exit 1; }
  [[ "$(cat "$tmp/run-gets" 2>/dev/null || echo 0)" == "$expected_run_gets" ]] || { echo "FAIL $label: run GET count"; exit 1; }
  [[ "$(tr '\n' ' ' < "$tmp/sleeps")" == "$expected_sleeps" ]] || { echo "FAIL $label: sleeps"; exit 1; }
  assert_no_leak || { echo "FAIL $label: leaked sensitive text"; cat "$tmp/output"; exit 1; }
  echo "PASS $label"
}

reset_case
unit_case '200 含 run id：核對通過後寫終態並讀後驗證' 200 "$good_body" 0 'confirmed to run 555' 1 1 ''
# 終態內容：同 context、success、固定 description、target_url 指向該 run。
jq -e --arg url "$run_url" '
  .state == "success" and .context == "automation-hub/private-ci-dispatch" and
  .description == "Dispatch confirmed; not a CI result" and .target_url == $url' \
  <<<"$(sed 's#^[^ ]* ##' "$tmp/posts")" >/dev/null
echo 'PASS 終態 payload：state、context、description、target_url 固定'

reset_case; unit_case '204：沒有 run 細節，維持 pending' 204 '' 10 'no run details (HTTP 204)' 0 0 ''
reset_case; unit_case '非 2xx 以外的 202 也不綁定' 202 "$good_body" 10 'no run details (HTTP 202)' 0 0 ''
reset_case; unit_case '200 但 run id 為字串' 200 '{"workflow_run_id":"555","html_url":"x"}' 10 'no valid run id' 0 0 ''
reset_case; unit_case '200 但 run id 為 0' 200 '{"workflow_run_id":0}' 10 'no valid run id' 0 0 ''
reset_case; unit_case '200 但 run id 為負數' 200 '{"workflow_run_id":-5}' 10 'no valid run id' 0 0 ''
reset_case; unit_case '200 但 run id 為小數' 200 '{"workflow_run_id":5.5}' 10 'no valid run id' 0 0 ''
reset_case; unit_case '200 但缺 run id' 200 '{"html_url":"x"}' 10 'no valid run id' 0 0 ''
reset_case; unit_case '200 但 body 不是 JSON' 200 'not json' 10 'no valid run id' 0 0 ''
reset_case; unit_case '200 但 html_url 屬其他 repo' 200 '{"workflow_run_id":555,"html_url":"https://example.test/attacker/hub/actions/runs/555"}' 10 'does not belong to this repository' 0 0 ''
reset_case; unit_case '200 但 html_url 缺漏' 200 '{"workflow_run_id":555}' 10 'does not belong to this repository' 0 0 ''

reset_case; RUN_MODE=wrongpath unit_case 'run 核對不符：錯 workflow' 200 "$good_body" 10 'does not match' 0 1 ''
reset_case; RUN_MODE=wrongevent unit_case 'run 核對不符：錯 event' 200 "$good_body" 10 'does not match' 0 1 ''
reset_case; RUN_MODE=wrongbranch unit_case 'run 核對不符：錯 branch' 200 "$good_body" 10 'does not match' 0 1 ''
reset_case; RUN_MODE=wrongrepo unit_case 'run 核對不符：錯 repository' 200 "$good_body" 10 'does not match' 0 1 ''
reset_case; RUN_MODE=wrongid unit_case 'run 核對不符：id 不同' 200 "$good_body" 10 'does not match' 0 1 ''
reset_case; RUN_MODE=500 unit_case 'run 查詢 500：不重試' 200 "$good_body" 10 'run lookup failed (HTTP 500)' 0 1 ''
reset_case; RUN_MODE=404 unit_case 'run 持續 404：三次後放棄，不寫終態' 200 "$good_body" 10 'run lookup failed (HTTP 404)' 0 3 '1 1 '
reset_case; RUN_MODE=404once unit_case 'run 首次 404、之後可見：有界重讀後確認' 200 "$good_body" 0 'confirmed to run 555' 1 2 '1 '

reset_case; WRITE_MODE=500 unit_case '終態寫入失敗：維持 pending，只寫一次不重送' 200 "$good_body" 10 'terminal status write failed (HTTP 500)' 1 1 ''
reset_case; WRITE_MODE=badbody unit_case '終態寫入回應格式異常' 200 "$good_body" 10 'terminal status response is malformed' 1 1 ''
reset_case; WRITE_MODE=mismatch unit_case '終態寫入回應 state 不符' 200 "$good_body" 10 'terminal status response is malformed' 1 1 ''
reset_case; VERIFY_MODE=500 unit_case '讀後驗證失敗：讀取 500' 200 "$good_body" 10 'read-back failed (HTTP 500)' 1 1 ''
reset_case; VERIFY_MODE=stale unit_case '讀後驗證失敗：最新仍是 pending' 200 "$good_body" 10 'read-back did not show it as the latest' 1 1 ''
reset_case; VERIFY_MODE=superseded unit_case '讀後驗證失敗：之後出現更新的同 context status' 200 "$good_body" 10 'read-back did not show it as the latest' 1 1 ''
reset_case; VERIFY_MODE=incomplete unit_case '讀後驗證失敗：回應不完整（滿 100 筆）' 200 "$good_body" 10 'read-back did not show it as the latest' 1 1 ''

# 缺憑證或參數：不得發出任何請求。
reset_case
write_dispatch_body "$good_body"
set +e; env -u STATUS_TOKEN DISPATCH_CODE=200 DISPATCH_FILE="$tmp/dispatch.json" bash "$script" > "$tmp/output" 2>&1; rc=$?; set -e
[[ "$rc" == 10 && ! -s "$tmp/calls" ]] && grep -Fq 'missing credential' "$tmp/output"
echo 'PASS 缺 STATUS_TOKEN：不發任何請求'
set +e; HEAD_SHA=abc DISPATCH_CODE=200 DISPATCH_FILE="$tmp/dispatch.json" bash "$script" > "$tmp/output" 2>&1; rc=$?; set -e
[[ "$rc" == 10 && ! -s "$tmp/calls" ]] && grep -Fq 'invalid head identifier' "$tmp/output"
echo 'PASS SHA 格式異常：不發任何請求'

# 整合：只抽出 workflow 的 PR head 驗證段，確認它如何串接 claim、dispatch 與確認腳本。
workflow="$root/.github/workflows/detect-private-changes.yml"
awk '/^        run: \|$/ {found=1; next} found {sub(/^          /, ""); print}' "$workflow" > "$tmp/run.sh"
{
  echo 'set -Eeuo pipefail'
  echo 'aliases=(repo-01 repo-02 repo-03 repo-04 repo-05 repo-06)'
  awk '/^# PR head 驗證/ {found=1} found {print}' "$tmp/run.sh"
} > "$tmp/pr-section.sh"
grep -q 'confirm-dispatch-terminal.sh' "$tmp/pr-section.sh"

flow_case() {
  local label="$1" expected_rc="$2" expected_dispatch="$3" expected_posts="$4" expected_summary="$5" expected_msg="${6:-}" rc
  set +e
  bash "$tmp/pr-section.sh" > "$tmp/output" 2>&1
  rc=$?
  set -e
  [[ "$rc" == "$expected_rc" ]] || { echo "FAIL $label: rc=$rc"; cat "$tmp/output"; exit 1; }
  [[ "$(count 'POST /repos/example/hub/actions/workflows/private-ci.yml/dispatches')" == "$expected_dispatch" ]] || { echo "FAIL $label: dispatch count"; exit 1; }
  [[ "$(count 'POST /repos/example/a/statuses/')" == "$expected_posts" ]] || { echo "FAIL $label: status POST count $(count 'POST /repos/example/a/statuses/')"; cat "$tmp/calls"; exit 1; }
  grep -Fq -- "$expected_summary" "$tmp/summary" || { echo "FAIL $label: summary"; cat "$tmp/summary"; exit 1; }
  [[ -z "$expected_msg" ]] || grep -Fq -- "$expected_msg" "$tmp/output" || { echo "FAIL $label: missing '$expected_msg'"; cat "$tmp/output"; exit 1; }
  assert_no_leak || { echo "FAIL $label: leaked sensitive text"; cat "$tmp/output"; exit 1; }
  # dispatch request 必須帶 return_run_details，且只有一次 dispatch POST。
  if [[ "$expected_dispatch" == 1 ]]; then
    grep -Fq '"return_run_details":true' <(grep -F 'private-ci.yml/dispatches' "$tmp/posts")
  fi
  echo "PASS $label"
}

reset_case
flow_case '整合：claim、dispatch、終態各一次，且帶 return_run_details' 0 1 2 'PR RUN 1 / PR SKIP 0 / UNCONFIRMED 0' 'confirmed to run 555'
reset_case; DISPATCH_MODE=204 flow_case '整合：dispatch 回 204，終態不寫、job 不因此失敗、不重送' 0 1 1 'PR RUN 1 / PR SKIP 0 / UNCONFIRMED 1' 'no run details (HTTP 204)'
reset_case; RUN_MODE=wrongbranch flow_case '整合：run 核對不符，維持 pending' 0 1 1 'UNCONFIRMED 1' 'does not match'
reset_case; WRITE_MODE=500 flow_case '整合：終態寫入失敗，只嘗試一次' 0 1 2 'UNCONFIRMED 1' 'terminal status write failed'
reset_case; VERIFY_MODE=stale flow_case '整合：讀後驗證失敗，不重送' 0 1 2 'UNCONFIRMED 1' 'read-back did not show'
reset_case; EXISTING=terminal flow_case '整合：重複輪次，同 SHA 已有終態時不 claim、不 dispatch、不重寫' 0 0 0 'PR RUN 0 / PR SKIP 1'
reset_case; EXISTING=claim flow_case '整合：重複輪次，同 SHA 只有 pending reservation 時也不搶占、不重送' 0 0 0 'PR RUN 0 / PR SKIP 1'

# 靜態：dispatch 之後才呼叫確認腳本；確認腳本只有一個 POST，且沒有重試迴圈包住它。
[[ "$(grep -c -- '--request POST' "$script")" == 1 ]]
[[ "$(grep -c 'return_run_details' "$workflow")" == 2 ]]
echo 'PASS 靜態：確認腳本只有一處 POST，workflow 只在 PR dispatch 帶 return_run_details'
