#!/usr/bin/env bash
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export TEST_TMP="$tmp" HUB_TOKEN=test PRIVATE_REPOS_READ_TOKEN=test STATUS_TOKEN=test
export GITHUB_EVENT_NAME=push GITHUB_REPOSITORY=example/hub RUNNER_TEMP="$tmp"
export GITHUB_STEP_SUMMARY="$tmp/summary" GITHUB_SERVER_URL=https://example.test
export GITHUB_RUN_ID=1 GITHUB_RUN_ATTEMPT=1
export PRIVATE_REPOS_JSON='{"repo-01":"example/a","repo-02":"example/b","repo-03":"example/c","repo-04":"example/d","repo-05":"example/e","repo-06":"example/f"}'

awk '/^        run: \|$/ {found=1; next} found {sub(/^          /, ""); print}' "$root/.github/workflows/detect-private-changes.yml" > "$tmp/run.sh"
# macOS Bash 3 不支援 workflow 的關聯陣列；空 jobs fixture 不需要該判斷。
if (( BASH_VERSINFO[0] < 4 )); then
  awk '/^declare -A latest_/ {sub(/-A/, "-a")} /^  found=0$/ {skip=1} skip && /^  \(\( found == 6 \)\)/ {skip=0; next} !skip {print}' "$tmp/run.sh" > "$tmp/portable.sh"
  mv "$tmp/portable.sh" "$tmp/run.sh"
fi

curl() {
  local url="${@: -1}" output="" arg previous="" code count
  for arg in "$@"; do
    [[ "$previous" == --output ]] && output="$arg"
    if [[ "$arg" == POST || "$arg" == PUT || "$arg" == PATCH ]]; then
      echo POST >> "$TEST_TMP/calls"
      return 99
    fi
    previous="$arg"
  done
  echo GET >> "$TEST_TMP/calls"
  if [[ "$url" == *'/private-ci.yml/runs?'* ]]; then
    count=$(($(cat "$TEST_TMP/runs-count") + 1)); echo "$count" > "$TEST_TMP/runs-count"
    code="${RUN_CODES[$((count - 1))]:-200}"
    printf '{"workflow_runs":[{"id":123}]}' > "$output"
  elif [[ "$url" == *'/actions/runs/123/jobs?'* ]]; then
    count=$(($(cat "$TEST_TMP/jobs-count") + 1)); echo "$count" > "$TEST_TMP/jobs-count"
    code="${JOB_CODES[$((count - 1))]:-200}"
    printf '{"jobs":[]}' > "$output"
  else
    code=404
    printf '{}' > "$output"
  fi
  printf '%s' "$code"
  [[ "$code" != 000 ]] || return 7
}
sleep() { echo "$1" >> "$TEST_TMP/sleeps"; }
export -f curl sleep

run_case() {
  local label="$1" expected_runs="$2" expected_jobs="$3" expected_message="$4" expected_sleep="$5" rc
  echo 0 > "$tmp/runs-count"; echo 0 > "$tmp/jobs-count"
  : > "$tmp/calls"; : > "$tmp/sleeps"; : > "$tmp/summary"
  export RUN_CODES_STRING JOB_CODES_STRING
  RUN_CODES_STRING="${RUN_CODES[*]}" JOB_CODES_STRING="${JOB_CODES[*]}"
  set +e
  bash -c 'read -ra RUN_CODES <<< "$RUN_CODES_STRING"; read -ra JOB_CODES <<< "$JOB_CODES_STRING"; source "$TEST_TMP/run.sh"' > "$tmp/output" 2>&1
  rc=$?
  set -e
  [[ "$rc" == 1 && $(cat "$tmp/runs-count") == "$expected_runs" && $(cat "$tmp/jobs-count") == "$expected_jobs" ]]
  grep -Fq "$expected_message" "$tmp/output"
  [[ "$(tr '\n' ' ' < "$tmp/sleeps")" == "$expected_sleep" ]]
  ! grep -q POST "$tmp/calls"
  echo "PASS $label"
}

RUN_CODES=(502 502 200); JOB_CODES=(200)
run_case '502, 502, 200：Hub 歷史成功後才繼續，沒有 POST' 3 1 'metadata lookup failed with HTTP 404' '2 5 '
RUN_CODES=(200); JOB_CODES=(502 502 502)
run_case 'jobs 連續 502：三次後失敗且沒有 POST' 1 3 'Unable to read prior CI jobs (HTTP 502; 3 attempt(s))' '2 5 '
RUN_CODES=(404); JOB_CODES=(200)
run_case '404：一次即失敗且沒有 POST' 1 0 'Unable to read prior CI history (HTTP 404; 1 attempt(s))' ''
RUN_CODES=(000 000 200); JOB_CODES=(200)
run_case '傳輸錯誤：無回應時有界重試' 3 1 'metadata lookup failed with HTTP 404' '2 5 '

[[ $(grep -c -- '--request POST' "$root/.github/workflows/detect-private-changes.yml") == 3 ]]
[[ $(grep -c 'api_get_history_with_retry "https://' "$root/.github/workflows/detect-private-changes.yml") == 2 ]]
echo 'PASS POST：三處仍走原本 curl，重試函式僅用於兩處歷史 GET'
