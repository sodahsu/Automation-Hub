#!/usr/bin/env bash
# Detector 專用：dispatch 回應確認可信 run 後，把 reservation 收成終態。
#
# 輸入皆走環境變數，避免 token 與私有 repo 名稱出現在 argv：
#   GITHUB_REPOSITORY、GITHUB_SERVER_URL      Hub 自身（公開）
#   HUB_TOKEN                                 Hub github.token，只做 run 唯讀核對
#   PRIVATE_REPOS_READ_TOKEN                  讀後驗證
#   STATUS_TOKEN                              寫終態（Commit statuses: write）
#   PRIVATE_REPO、HEAD_SHA                    目標 repo 與完整 PR head SHA
#   DISPATCH_CODE、DISPATCH_FILE              dispatch 回應的 HTTP code 與 body 檔
#
# exit 0：終態已寫入且讀後驗證通過。
# exit 10：未確認；reservation 維持 pending。此路徑不重送任何 POST，
#          呼叫端只記錄 warning，行為退回既有「只留 pending」。
# 輸出只含固定的原因代碼，不回顯回應內容、token 或私有 repo。
set -Eeuo pipefail
umask 077

readonly CONTEXT=automation-hub/private-ci-dispatch
readonly TERMINAL_DESCRIPTION='Dispatch confirmed; not a CI result'
readonly WORKFLOW_PATH=.github/workflows/private-ci.yml
readonly API=https://api.github.com
readonly UNCONFIRMED=10

work="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dispatch-terminal.XXXXXX")"
trap 'rm -rf "${work}"' EXIT

unconfirmed() {
  echo "::warning title=Dispatch reservation unconfirmed::$1; reservation stays pending and nothing is resent."
  exit "${UNCONFIRMED}"
}

# 印出 HTTP code；傳輸失敗或 code 格式異常一律回 000。
http() {
  local out="$1" token="$2" code
  shift 2
  code="$(curl --silent --location --proto =https --proto-redir =https \
    --output "${out}" --write-out '%{http_code}' \
    --header 'Accept: application/vnd.github+json' \
    --header "Authorization: Bearer ${token}" \
    --header 'X-GitHub-Api-Version: 2026-03-10' \
    "$@")" || code=000
  [[ "${code}" =~ ^[0-9]{3}$ ]] || code=000
  printf '%s' "${code}"
}

hub="${GITHUB_REPOSITORY:-}"
server="${GITHUB_SERVER_URL:-}"
private_repo="${PRIVATE_REPO:-}"
head_sha="${HEAD_SHA:-}"

[[ "${hub}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || unconfirmed 'invalid hub repository'
[[ "${server}" == https://* ]] || unconfirmed 'invalid server url'
[[ "${private_repo}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || unconfirmed 'invalid target repository'
[[ "${head_sha}" =~ ^[0-9a-f]{40}$ ]] || unconfirmed 'invalid head identifier'
[[ -n "${HUB_TOKEN:-}" && -n "${PRIVATE_REPOS_READ_TOKEN:-}" && -n "${STATUS_TOKEN:-}" ]] || unconfirmed 'missing credential'

# 1. dispatch 回應：只有 HTTP 200 帶 run 細節；204 或其他一律不綁定。
[[ "${DISPATCH_CODE:-}" == 200 ]] || unconfirmed "dispatch returned no run details (HTTP ${DISPATCH_CODE:-none})"
[[ -f "${DISPATCH_FILE:-}" ]] || unconfirmed 'dispatch response body missing'

run_id="$(jq -er '.workflow_run_id | select(type == "number" and . > 0 and . == floor)' "${DISPATCH_FILE}" 2>/dev/null)" ||
  unconfirmed 'dispatch response has no valid run id'
[[ "${run_id}" =~ ^[1-9][0-9]*$ ]] || unconfirmed 'dispatch response run id is malformed'

run_url="${server}/${hub}/actions/runs/${run_id}"
jq -e --arg url "${run_url}" '.html_url == $url' "${DISPATCH_FILE}" >/dev/null 2>&1 ||
  unconfirmed 'dispatch response run url does not belong to this repository'

# 2. 唯讀核對該 run 確實是本 repo 的 private-ci.yml、workflow_dispatch、main。
# run 剛建立時可能短暫 404；唯讀 GET，僅對 404 有界重讀，其餘一律不重試。
run_file="${work}/run.json"
for attempt in 1 2 3; do
  run_code="$(http "${run_file}" "${HUB_TOKEN}" "${API}/repos/${hub}/actions/runs/${run_id}")"
  [[ "${run_code}" == 404 && "${attempt}" != 3 ]] || break
  sleep 1
done
[[ "${run_code}" == 200 ]] || unconfirmed "run lookup failed (HTTP ${run_code})"

jq -e --argjson id "${run_id}" --arg hub "${hub}" --arg path "${WORKFLOW_PATH}" --arg url "${run_url}" '
  .id == $id and
  .path == $path and
  .event == "workflow_dispatch" and
  .head_branch == "main" and
  .html_url == $url and
  ((.repository.full_name // "") | ascii_downcase) == ($hub | ascii_downcase)
' "${run_file}" >/dev/null 2>&1 || unconfirmed 'run does not match the expected workflow, event, branch or repository'

# 3. 在同一 context 追加終態；POST 不重試。
terminal_payload="$(jq -cn --arg context "${CONTEXT}" --arg description "${TERMINAL_DESCRIPTION}" --arg url "${run_url}" \
  '{state:"success",context:$context,description:$description,target_url:$url}')"
write_file="${work}/terminal.json"
write_code="$(http "${write_file}" "${STATUS_TOKEN}" --request POST --header 'Content-Type: application/json' \
  "${API}/repos/${private_repo}/statuses/${head_sha}" --data "${terminal_payload}")"
[[ "${write_code}" == 201 ]] || unconfirmed "terminal status write failed (HTTP ${write_code})"

terminal_id="$(jq -er --arg context "${CONTEXT}" --arg description "${TERMINAL_DESCRIPTION}" --arg url "${run_url}" '
  select(.context == $context and .state == "success" and .description == $description and .target_url == $url)
  | .id | select(type == "number")' "${write_file}" 2>/dev/null)" ||
  unconfirmed 'terminal status response is malformed'

# 4. 讀後驗證：完整回應中，此 context 的最新一筆就是剛寫入的終態；只讀一次。
verify_file="${work}/statuses.json"
verify_code="$(http "${verify_file}" "${PRIVATE_REPOS_READ_TOKEN}" "${API}/repos/${private_repo}/commits/${head_sha}/statuses?per_page=100")"
[[ "${verify_code}" == 200 ]] || unconfirmed "terminal status may exist but read-back failed (HTTP ${verify_code})"

jq -e --arg context "${CONTEXT}" --argjson id "${terminal_id}" '
  type == "array" and length < 100 and
    ([.[] | select(.context == $context) | .id] | max) == $id
' "${verify_file}" >/dev/null 2>&1 ||
  unconfirmed 'terminal status may exist but read-back did not show it as the latest'

echo "Dispatch reservation confirmed to run ${run_id}; not a CI result."
