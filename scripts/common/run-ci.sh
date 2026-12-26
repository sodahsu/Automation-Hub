#!/usr/bin/env bash
set -Eeuo pipefail

workspace="${1:-workspace}"
summary_file="${2:-${RUNNER_TEMP:-/tmp}/automation-hub-ci-summary.md}"
target_alias="${3:-}"
evidence_file="${4:-}"
result_file="${5:-}"
diagnostic_file="${6:-}"

if [[ ! -d "$workspace" ]]; then
  echo "::error title=CI preflight failed::Private workspace was not created."
  exit 2
fi

workspace="$(cd "$workspace" && pwd)"
mkdir -p "$(dirname "$summary_file")"

declare -a rows=()
overall_rc=0
stage_results=""
result="PASSED"
hub_root="$(cd "$(dirname "$0")/../.." && pwd)"
encrypted_log_file="${ENCRYPTED_LOG_FILE:-}"
encrypted_log_recipients="${ENCRYPTED_LOG_RECIPIENTS:-}"
encrypted_log_status_file="${ENCRYPTED_LOG_STATUS_FILE:-}"
age_bin="${AGE_BIN:-}"
unset ENCRYPTED_LOG_FILE ENCRYPTED_LOG_RECIPIENTS ENCRYPTED_LOG_STATUS_FILE AGE_BIN

raw_log_dir=""
stage_log_seq=0
if [[ -n "$encrypted_log_file" ]]; then
  raw_log_dir="$(mktemp -d "${RUNNER_TEMP:-/tmp}/automation-hub-raw-logs.XXXXXX")"
  chmod 700 "$raw_log_dir"
fi

PYTHON_BIN="${PYTHON_BIN:-}"
resolve_python() {
  if [[ -n "$PYTHON_BIN" ]]; then
    if "$PYTHON_BIN" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' 2>/dev/null; then
      return 0
    fi
  fi
  local cand
  for cand in python3.13 python3.12 python3.11 python3; do
    if command -v "$cand" >/dev/null 2>&1; then
      if "$cand" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' 2>/dev/null; then
        PYTHON_BIN="$(command -v "$cand")"
        return 0
      fi
    fi
  done
  return 1
}

# 這些 stage 只負責備料或偵測環境：PASS 只代表前置條件成立，
# 不代表目標程式碼的任何檢查被執行過。
setup_stages=" package-json package-lock package-manager install local-git-baseline shellcheck-tool python-deps "
unverified_note="UNVERIFIED：沒有任何 adapter／檢查 stage 執行；本次 CI 視為失敗，不代表通過。"

add_row() {
  local stage="$1"
  local status="$2"
  rows+=("| ${stage} | ${status} |")
}

# 只掃已記錄的 rows，不碰 run_stage 與各 adapter 的流程，exit code 因此不受影響。
count_verifying_rows() {
  local row stage status count=0
  for row in "${rows[@]}"; do
    # row 由 add_row 產生，固定為「| <stage> | <status> |」。
    IFS='|' read -r _ stage status _ <<<"$row"
    stage="${stage# }"
    stage="${stage% }"
    status="${status# }"
    if [[ "$setup_stages" == *" ${stage} "* ]]; then
      continue
    fi
    if [[ "$status" == PASS* ]]; then
      count=$((count + 1))
    fi
  done
  echo "$count"
}

write_summary() {
  local unverified=0
  if (( overall_rc == 0 )) && [[ "$(count_verifying_rows)" == "0" ]]; then
    unverified=1
    overall_rc=1
    result="UNVERIFIED"
  fi

  {
    echo "### Private CI Bridge"
    echo
    echo "| Stage | Status |"
    echo "| --- | --- |"
    printf '%s\n' "${rows[@]}"
    if (( unverified )); then
      echo
      echo "> **${unverified_note}**"
    fi
  } > "$summary_file"

  if [[ -n "$evidence_file" ]]; then
    mkdir -p "$(dirname "$evidence_file")"
    printf '%s\n' "${rows[@]}" | TARGET_ALIAS="$target_alias" python3 -c '
import json
import os
import re
import sys

stages = []
valid = True
for row in sys.stdin.read().splitlines():
    columns = row.split("|")
    if len(columns) < 4:
        continue
    name = columns[1].strip()
    words = columns[2].strip().split()
    status = words[0] if words else ""
    if not re.fullmatch(r"[A-Za-z0-9:_-]{1,64}", name) or status not in {"PASS", "FAIL", "ADVISORY", "SKIP", "UNVERIFIED"}:
        valid = False
        break
    stages.append({"name": name, "status": status})

target = os.environ["TARGET_ALIAS"]
if not re.fullmatch(r"repo-[0-9]{2}", target):
    raise SystemExit("evidence target alias is invalid")
json.dump({"schemaVersion": 1, "target": target, "stages": stages if valid else []}, sys.stdout, ensure_ascii=False, separators=(",", ":"))
sys.stdout.write("\n")
' > "$evidence_file"
  fi

  if [[ -n "$result_file" ]]; then
    printf '%s\n' "$result" > "$result_file"
  fi

  if (( unverified )); then
    # 這行寫進 log 與 annotation；真正的 job summary 由 workflow 的 publish step
    # 讀 $summary_file 後發布（$GITHUB_STEP_SUMMARY 在此 step 已被隔離到暫存檔）。
    echo "::warning title=Private CI unverified::${unverified_note}"
  fi
}

capture_stage_log() {
  local stage="$1"
  local src_log="$2"
  local status_label="$3"
  local rc="$4"
  if [[ -z "${raw_log_dir:-}" || ! -d "${raw_log_dir:-}" ]]; then
    return 0
  fi
  stage_log_seq=$((stage_log_seq + 1))
  local safe_stage
  safe_stage="$(printf '%s' "$stage" | tr -cs '[:alnum:]_-' '-')"
  local dest
  dest="$(printf '%s/%02d-%s.log' "$raw_log_dir" "$stage_log_seq" "$safe_stage")"
  {
    printf '=== stage: %s | status: %s | exit: %s ===\n' "$stage" "$status_label" "$rc"
    if [[ -f "$src_log" ]]; then
      cat "$src_log"
    fi
  } > "$dest" 2>/dev/null || true
}

encrypt_private_logs() {
  if [[ -z "${encrypted_log_file:-}" || -z "${raw_log_dir:-}" || ! -d "${raw_log_dir:-}" ]]; then
    return 0
  fi
  {
    printf 'target=%s\n' "${target_alias:-unknown}"
    printf 'result=%s\n' "${result:-INFRASTRUCTURE_ERROR}"
    printf 'overall_rc=%s\n' "${overall_rc:-0}"
    printf '\n| Stage | Status |\n| --- | --- |\n'
    if (( ${#rows[@]} > 0 )); then
      printf '%s\n' "${rows[@]}"
    fi
  } > "${raw_log_dir}/00-run-meta.txt" 2>/dev/null || true

  bash "$hub_root/scripts/common/encrypt-private-log.sh" \
    "$raw_log_dir" \
    "$encrypted_log_recipients" \
    "$encrypted_log_file" \
    "$age_bin" \
    "$encrypted_log_status_file" >/dev/null 2>&1 || true
}

cleanup_logs() {
  encrypt_private_logs || true
  rm -f "${RUNNER_TEMP:-/tmp}"/automation-hub-*.log 2>/dev/null || true
  if [[ -n "${raw_log_dir:-}" ]]; then
    rm -rf "$raw_log_dir" 2>/dev/null || true
  fi
  if [[ -n "${stage_results:-}" ]]; then
    rm -rf "$stage_results"
  fi
}
trap cleanup_logs EXIT

run_stage() {
  local stage="$1"
  shift

  local safe_stage
  safe_stage="$(printf '%s' "$stage" | tr -cs '[:alnum:]_-' '-')"
  local log_file="${RUNNER_TEMP:-/tmp}/automation-hub-${safe_stage}.log"

  if "$@" >"$log_file" 2>&1; then
    add_row "$stage" "PASS"
    capture_stage_log "$stage" "$log_file" "PASS" 0
    rm -f "$log_file"
    return 0
  else
    local rc=$?
    local stage_log_status="UNVERIFIED"
    local assertion_code=""
    if [[ -n "$diagnostic_file" ]] && (( rc > 0 && rc < 124 )); then
      assertion_code="$(python3 "$hub_root/scripts/common/bridge-evidence.py" extract-assertion "$log_file" "$stage" "$rc" 2>/dev/null || true)"
    fi
    if [[ -n "$assertion_code" ]]; then
      if printf '{"classification":"TARGET_ASSERTION_NONZERO","stage":"%s","exitCode":%s,"assertionCode":"%s"}\n' \
          "$stage" "$rc" "$assertion_code" > "$diagnostic_file"; then
        add_row "$stage" "FAIL"
        stage_log_status="FAIL"
        result="FAILED"
        echo "::notice title=Private CI assertion failed::${stage} reported a Hub-validated assertion failure. Private command output was intentionally withheld from this public log."
      else
        add_row "$stage" "UNVERIFIED (exit ${rc})"
        result="INFRASTRUCTURE_ERROR"
        echo "::error title=Private CI stage unverified::${stage} assertion evidence could not be recorded. Private command output was intentionally withheld from this public log."
      fi
    else
      if [[ -n "$diagnostic_file" ]]; then
        local classification="UNDETERMINED"
        local preflight_json=""
        if [[ "$target_alias" == "repo-04" && "$stage" == "portable-ci-entrypoint" ]] && (( rc > 0 && rc < 124 )); then
          classification="CLIENT_PREFLIGHT_NONZERO"
          preflight_json="$(python3 "$hub_root/scripts/common/bridge-evidence.py" extract-preflight "$log_file" 2>/dev/null || true)"
        fi
        if [[ -n "$preflight_json" ]]; then
          printf '{"classification":"%s","stage":"%s","exitCode":%s,"preflight":%s}\n' "$classification" "$stage" "$rc" "$preflight_json" > "$diagnostic_file" || true
        else
          printf '{"classification":"%s","stage":"%s","exitCode":%s}\n' "$classification" "$stage" "$rc" > "$diagnostic_file" || true
        fi
        if [[ "$classification" == "CLIENT_PREFLIGHT_NONZERO" && "$preflight_json" == *'"failedStages":["'* ]]; then
          result="FAILED"
        fi
      fi
      add_row "$stage" "UNVERIFIED (exit ${rc})"
      if [[ "$result" != "FAILED" ]]; then
        result="INFRASTRUCTURE_ERROR"
      fi
      if [[ "$result" == "FAILED" ]]; then
        echo "::notice title=Private CI assertion failed::${stage} reported a validated failure. Private command output was intentionally withheld from this public log."
      else
        echo "::error title=Private CI stage unverified::${stage} returned exit code ${rc} without assertion evidence. Private command output was intentionally withheld from this public log."
      fi
    fi
    capture_stage_log "$stage" "$log_file" "$stage_log_status" "$rc"
    rm -f "$log_file"
    overall_rc=$rc
    return "$rc"
  fi
}

run_advisory() {
  local stage="$1"
  shift

  local safe_stage
  safe_stage="$(printf '%s' "$stage" | tr -cs '[:alnum:]_-' '-')"
  local log_file="${RUNNER_TEMP:-/tmp}/automation-hub-${safe_stage}.log"

  if "$@" >"$log_file" 2>&1; then
    add_row "$stage" "ADVISORY"
    capture_stage_log "$stage" "$log_file" "ADVISORY" 0
  else
    local rc=$?
    add_row "$stage" "ADVISORY (exit ${rc})"
    capture_stage_log "$stage" "$log_file" "ADVISORY" "$rc"
  fi
  rm -f "$log_file"
  return 0
}
has_script() {
  local script_name="$1"
  node -e '
    const fs = require("fs");
    const p = JSON.parse(fs.readFileSync("package.json", "utf8"));
    process.exit(p.scripts && Object.prototype.hasOwnProperty.call(p.scripts, process.argv[1]) ? 0 : 1);
  ' "$script_name"
}

cd "$workspace"

# repo-05 has no package.json but its private CI is a Python + OpenSpec contract suite.
# Mirror candidate-contract.yml exactly enough for read-only recovery.
if [[ "$target_alias" == "repo-05" ]]; then
  if ! resolve_python; then
    add_row "python-runtime" "FAIL (Python >= 3.10 required)"
    overall_rc=2
    result="INFRASTRUCTURE_ERROR"
    write_summary
    exit "$overall_rc"
  fi
  run_stage "unit-tests" "$PYTHON_BIN" -m unittest discover -s tests -p "test_*.py" -v || { write_summary; exit "$overall_rc"; }
  run_stage "candidate-contract" "$PYTHON_BIN" scripts/check-candidates.py || { write_summary; exit "$overall_rc"; }
  run_stage "architecture-json" "$PYTHON_BIN" -m json.tool architecture/contract.json || { write_summary; exit "$overall_rc"; }
  run_stage "architecture-doc" test -s docs/CANDIDATE-CONTRACT.md || { write_summary; exit "$overall_rc"; }
  run_stage "openspec-strict" bash -c '
    set -Eeuo pipefail
    openspec_dir="$(mktemp -d "${RUNNER_TEMP:-/tmp}/automation-hub-openspec.XXXXXX")"
    trap '\''rm -rf "$openspec_dir"'\'' EXIT
    npm install --prefix "$openspec_dir" --ignore-scripts --no-audit --no-fund @fission-ai/openspec@2.2.0
    "$openspec_dir/node_modules/.bin/openspec" validate --all --strict
  ' || { write_summary; exit "$overall_rc"; }
  write_summary
  exit "$overall_rc"
fi
# repo-06 mirrors the read-only/manual path of its Vault Health workflow.
# Report bodies stay inside suppressed temporary logs and are never published.
if [[ "$target_alias" == "repo-06" ]]; then
  if ! resolve_python; then
    add_row "python-runtime" "FAIL (Python >= 3.10 required)"
    overall_rc=2
    result="INFRASTRUCTURE_ERROR"
    write_summary
    exit "$overall_rc"
  fi
  if ! "$PYTHON_BIN" -c "import yaml" >/dev/null 2>&1; then
    run_stage "python-deps" "$PYTHON_BIN" -m pip install --disable-pip-version-check --break-system-packages --require-hashes -r "$hub_root/scripts/common/requirements.lock" || { write_summary; exit "$overall_rc"; }
  else
    add_row "python-deps" "PASS (cached)"
  fi
  run_stage "entry-sync" bash 90_System/scripts/sync-entry-shared.sh --check || { write_summary; exit "$overall_rc"; }
  run_stage "skill-sync" "$PYTHON_BIN" 90_System/scripts/check-skill-sync.py || { write_summary; exit "$overall_rc"; }
  run_stage "health-unit-tests" "$PYTHON_BIN" -m unittest discover -s 90_System/tests -p "test_*.py" -v || { write_summary; exit "$overall_rc"; }
  run_stage "metadata-normalizer" "$PYTHON_BIN" 90_System/scripts/metadata-normalizer.py check --format json || { write_summary; exit "$overall_rc"; }
  run_stage "vault-health" "$PYTHON_BIN" 90_System/scripts/vault-health.py || { write_summary; exit "$overall_rc"; }
  run_stage "followup-radar" "$PYTHON_BIN" 90_System/scripts/followup_radar.py --limit 30 || { write_summary; exit "$overall_rc"; }
  run_advisory "stale-fact-audit" "$PYTHON_BIN" 90_System/scripts/stale-fact-audit.py
  run_stage "hub-drift" "$PYTHON_BIN" 90_System/scripts/generate_hub.py --check || { write_summary; exit "$overall_rc"; }
  run_stage "index-drift" "$PYTHON_BIN" 90_System/scripts/index-drift-check.py || { write_summary; exit "$overall_rc"; }

  relation_log="${RUNNER_TEMP:-/tmp}/automation-hub-relation-health.log"
  if "$PYTHON_BIN" 90_System/scripts/relation-health.py >"$relation_log" 2>&1; then
    if grep -qE "(非法關係類型|右側沒有 wikilink|目標不存在|自我指向)：[1-9]" "$relation_log"; then
      add_row "relation-health" "FAIL (contract)"
      capture_stage_log "relation-health" "$relation_log" "FAIL" 1
      rm -f "$relation_log"
      overall_rc=1
      result="FAILED"
      write_summary
      exit "$overall_rc"
    fi
    add_row "relation-health" "PASS"
    capture_stage_log "relation-health" "$relation_log" "PASS" 0
    rm -f "$relation_log"
  else
    rc=$?
    add_row "relation-health" "UNVERIFIED (exit ${rc})"
    capture_stage_log "relation-health" "$relation_log" "UNVERIFIED" "$rc"
    rm -f "$relation_log"
    overall_rc=$rc
    result="INFRASTRUCTURE_ERROR"
    write_summary
    exit "$overall_rc"
  fi

  run_stage "graph-link-drift" "$PYTHON_BIN" 90_System/scripts/materialize_relation_links.py --check || { write_summary; exit "$overall_rc"; }
  run_stage "memory-health" "$PYTHON_BIN" 90_System/scripts/memory-health.py --strict || { write_summary; exit "$overall_rc"; }
  run_stage "source-link-format" "$PYTHON_BIN" 90_System/scripts/fix-source-links.py || { write_summary; exit "$overall_rc"; }
  add_row "claim-harvest" "SKIP (schedule-only)"
  add_row "source-backlog" "SKIP (schedule-only)"
  write_summary
  exit "$overall_rc"
fi
# repo-03 is verified through the Garden PR status. Require its canonical npm CI
# gate so an unsupported checkout can never publish a green, empty adapter run.
if [[ "$target_alias" == "repo-03" ]]; then
  if [[ ! -f package.json ]]; then
    add_row "package-json" "FAIL (required file missing)"
    overall_rc=2
    result="FAILED"
    write_summary
    exit "$overall_rc"
  fi

  run_stage "package-json" node -e 'JSON.parse(require("fs").readFileSync("package.json", "utf8"))' || {
    write_summary
    exit "$overall_rc"
  }

  if [[ ! -s package-lock.json ]]; then
    add_row "package-lock" "FAIL (required file missing or empty)"
    overall_rc=2
    result="FAILED"
    write_summary
    exit "$overall_rc"
  fi
  add_row "package-lock" "PASS"

  if ! has_script "check:ci"; then
    add_row "check:ci" "FAIL (required script missing)"
    overall_rc=2
    result="FAILED"
    write_summary
    exit "$overall_rc"
  fi

  run_stage "install" npm ci --no-audit --no-fund || { write_summary; exit "$overall_rc"; }
  run_stage "check:ci" npm run check:ci || { write_summary; exit "$overall_rc"; }
  write_summary
  exit "$overall_rc"
fi
if [[ ! -f package.json ]]; then
  add_row "adapter" "SKIP (no supported project adapter)"
  write_summary
  exit "$overall_rc"
fi

run_stage "package-json" node -e 'JSON.parse(require("fs").readFileSync("package.json", "utf8"))' || {
  write_summary
  exit "$overall_rc"
}

pm=""
if [[ -f pnpm-lock.yaml ]]; then
  pm="pnpm"
fi
if [[ -f package-lock.json ]]; then
  [[ -z "$pm" ]] && pm="npm" || pm="ambiguous"
fi
if [[ -f yarn.lock ]]; then
  [[ -z "$pm" ]] && pm="yarn" || pm="ambiguous"
fi
if [[ -f bun.lock || -f bun.lockb ]]; then
  [[ -z "$pm" ]] && pm="bun" || pm="ambiguous"
fi
if [[ -z "$pm" || "$pm" == "ambiguous" ]]; then
  add_row "package-lock" "FAIL (missing or ambiguous lockfile)"
  overall_rc=2
  result="FAILED"
  write_summary
  exit "$overall_rc"
fi

add_row "package-manager" "PASS (${pm})"

case "$pm" in
  npm)
    run_stage "install" npm ci --no-audit --no-fund || { write_summary; exit "$overall_rc"; }
    runner=(npm run)
    ;;
  pnpm)
    run_stage "install" corepack pnpm install --frozen-lockfile || { write_summary; exit "$overall_rc"; }
    runner=(corepack pnpm run)
    ;;
  yarn)
    if [[ -f .yarnrc.yml ]]; then
      run_stage "install" corepack yarn install --immutable || { write_summary; exit "$overall_rc"; }
    else
      run_stage "install" corepack yarn install --frozen-lockfile || { write_summary; exit "$overall_rc"; }
    fi
    runner=(corepack yarn run)
    ;;
  bun)
    add_row "adapter" "SKIP (Bun adapter requires separate review)"
    write_summary
    exit "$overall_rc"
    ;;
esac

if [[ "$target_alias" == "repo-04" ]]; then
  if [[ ! -d .git ]]; then
    run_stage "local-git-baseline" bash -c '
      git init -q &&
      git config user.name "automation-hub" &&
      git config user.email "automation-hub@invalid.local" &&
      git add -A &&
      git commit -qm "ci baseline"
    ' || { write_summary; exit "$overall_rc"; }
  fi

  # 入口由目標 repo 自己的 registry 宣告，Hub 不維護第二份 stage 清單；
  # 讀不到就 FAIL，不回退到其他入口，避免綠燈代表的範圍悄悄改變。
  stage="portable-ci-entrypoint"
  portable_cmd=""
  resolve_rc=0
  if [[ -z "${PRIVATE_REPOSITORY:-}" ]]; then
    resolve_rc=12
  else
    portable_cmd="$(node -e '
      const fs = require("node:fs");
      const data = JSON.parse(fs.readFileSync("architecture/repos.json", "utf8"));
      const item = data.repositories.find((entry) => entry?.repository === process.env.PRIVATE_REPOSITORY);
      if (!item) process.exit(10);
      if (typeof item.portableCiEntrypoint !== "string" || !item.portableCiEntrypoint.trim()) process.exit(11);
      process.stdout.write(item.portableCiEntrypoint);
    ' 2>/dev/null)" || resolve_rc=$?
  fi
  case "$resolve_rc" in
    0) run_stage "$stage" bash -c "$portable_cmd" || true ;;
    10) add_row "$stage" "FAIL (target repository registry entry missing)"; overall_rc=1 ;;
    11) add_row "$stage" "FAIL (portableCiEntrypoint missing or invalid)"; overall_rc=1 ;;
    12) add_row "$stage" "UNVERIFIED (target repository slug unavailable)"; overall_rc=1 ;;
    *) add_row "$stage" "UNVERIFIED (registry could not be read)"; overall_rc=1 ;;
  esac
  if (( resolve_rc != 0 )); then
    result="INFRASTRUCTURE_ERROR"
    if (( resolve_rc == 10 || resolve_rc == 11 )); then
      result="FAILED"
    fi
  fi
  write_summary
  exit "$overall_rc"
fi
# Prefer an existing canonical aggregate CI command when available.
if has_script "check:ci"; then
  run_stage "check:ci" "${runner[@]}" "check:ci" || {
    write_summary
    exit "$overall_rc"
  }
  write_summary
  exit "$overall_rc"
fi

for stage in lint typecheck test build; do
  if has_script "$stage"; then
    run_stage "$stage" "${runner[@]}" "$stage" || {
      write_summary
      exit "$overall_rc"
    }
  else
    add_row "$stage" "SKIP"
  fi
done

write_summary
exit "$overall_rc"

