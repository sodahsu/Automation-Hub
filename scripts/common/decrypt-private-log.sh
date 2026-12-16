#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

# 本機解密工具：下載指定 workflow run 的 hub-private-log-* 加密 artifact，
# 使用本機 age 私鑰解密到 repo 以外的暫存目錄，並印出解密後的目錄路徑。
# 明文只寫入暫存目錄，絕不寫入 repo 工作區。

usage() {
  echo "Usage: $(basename "$0") <run-id> [owner/repo]" >&2
  echo "Env: HUB_CI_AGE_KEY (default: \$HOME/.config/ai-agent/hub-ci-age.key)" >&2
  echo "     HUB_CI_REPO    (default: sodahsu/Automation-Hub)" >&2
}

run_id="${1:-}"
repo="${2:-${HUB_CI_REPO:-sodahsu/Automation-Hub}}"
key_file="${HUB_CI_AGE_KEY:-${HOME}/.config/ai-agent/hub-ci-age.key}"

if [[ -z "$run_id" || "$run_id" == "-h" || "$run_id" == "--help" ]]; then
  usage
  exit 1
fi

if [[ ! "$run_id" =~ ^[0-9]+$ ]]; then
  echo "Error: run-id must be a positive integer." >&2
  exit 1
fi

if [[ ! "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]]; then
  echo "Error: repo must be in owner/name format." >&2
  exit 1
fi

for cmd in gh age tar; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Error: required command not found: ${cmd}" >&2
    exit 1
  fi
done

age_version="$(age --version 2>/dev/null || true)"
if [[ ! "$age_version" =~ ^v([0-9]+)\.([0-9]+)\.[0-9]+ ]]; then
  echo "Error: unable to determine age version (requires >= v1.4.0 for age1pq1 keys)." >&2
  exit 1
fi
age_major="${BASH_REMATCH[1]}"
age_minor="${BASH_REMATCH[2]}"
if (( 10#$age_major < 1 || (10#$age_major == 1 && 10#$age_minor < 4) )); then
  echo "Error: age ${age_version} is too old; requires >= v1.4.0 for post-quantum keys." >&2
  exit 1
fi

if [[ ! -f "$key_file" || ! -r "$key_file" ]]; then
  echo "Error: age identity key not found or unreadable: ${key_file}" >&2
  exit 1
fi

script_repo_root="$(cd "$(dirname "$0")/../.." && pwd -P)"
git_root="$(git rev-parse --show-toplevel 2>/dev/null || true)"
if [[ -n "$git_root" ]]; then
  git_root="$(cd "$git_root" && pwd -P)"
fi

is_inside_dir() {
  local target="$1"
  local parent="$2"
  [[ -n "$parent" && ( "$target" == "$parent" || "$target" == "${parent}/"* ) ]]
}

base_tmp="${TMPDIR:-/tmp}"
mkdir -p "$base_tmp"
base_tmp_real="$(cd "$base_tmp" && pwd -P)"
if is_inside_dir "$base_tmp_real" "$script_repo_root" || is_inside_dir "$base_tmp_real" "$git_root"; then
  base_tmp_real="$(cd /tmp && pwd -P)"
  if is_inside_dir "$base_tmp_real" "$script_repo_root" || is_inside_dir "$base_tmp_real" "$git_root"; then
    echo "Error: refusing to write decrypted logs inside a repository directory." >&2
    exit 1
  fi
fi

work_dir="$(mktemp -d "${base_tmp_real%/}/hub-private-log-${run_id}.XXXXXX")"
chmod 700 "$work_dir"
download_dir="${work_dir}/downloads"
decrypted_dir="${work_dir}/decrypted"
staging_tar="${work_dir}/staging.tar.gz"
mkdir -p "$download_dir" "$decrypted_dir"
chmod 700 "$download_dir" "$decrypted_dir"

succeeded=0
cleanup() {
  rm -f "$staging_tar" 2>/dev/null || true
  rm -rf "$download_dir" 2>/dev/null || true
  if (( succeeded == 0 )); then
    rm -rf "$work_dir" 2>/dev/null || true
  fi
}
trap cleanup EXIT

if ! gh run download "$run_id" --repo "$repo" --pattern "hub-private-log-*" --dir "$download_dir"; then
  echo "Error: failed to download hub-private-log-* artifacts for run ${run_id} from ${repo}." >&2
  exit 1
fi

declare -a age_files=()
while IFS= read -r -d '' found; do
  age_files+=("$found")
done < <(find "$download_dir" -maxdepth 3 -type f -name '*.age' -print0 | sort -z)

if (( ${#age_files[@]} == 0 )); then
  echo "Error: no .age encrypted log artifacts found in run ${run_id}." >&2
  exit 1
fi

for age_file in "${age_files[@]}"; do
  rel_dir="$(dirname "${age_file#"${download_dir}/"}")"
  if [[ "$rel_dir" == "." || -z "$rel_dir" ]]; then
    target_dir="${decrypted_dir}/run-${run_id}"
  else
    safe_rel="$(printf '%s' "$rel_dir" | tr -cs '[:alnum:]._-' '_')"
    target_dir="${decrypted_dir}/${safe_rel}"
  fi
  mkdir -p "$target_dir"
  chmod 700 "$target_dir"

  rm -f "$staging_tar"
  if ! age -d -i "$key_file" -o "$staging_tar" "$age_file"; then
    echo "Error: failed to decrypt ${age_file}." >&2
    exit 1
  fi

  # 驗證 tar 成員路徑不包含絕對路徑或目錄穿越，避免解壓逃逸。
  while IFS= read -r entry; do
    if [[ "$entry" == /* || "$entry" == ".." || "$entry" == "../"* || "$entry" == *"/../"* || "$entry" == *"/.." ]]; then
      echo "Error: unsafe path in archive: ${entry}" >&2
      exit 1
    fi
  done < <(tar -tzf "$staging_tar")

  tar -xzf "$staging_tar" -C "$target_dir"
  rm -f "$staging_tar"
done

succeeded=1
echo "Decrypted ${#age_files[@]} encrypted log artifact(s):" >&2
find "$decrypted_dir" -type f | sort >&2
printf '%s\n' "$decrypted_dir"
