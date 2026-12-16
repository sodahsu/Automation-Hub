#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

# 將 runner temp 中的 stage 原始輸出打包並以 age 公鑰加密為單一密文檔。
# 任何驗證或加密失敗一律 fail closed：刪除不完整密文、記錄 UNAVAILABLE 並回傳非零，
# 絕不讓明文離開 runner temp，也不把原始日誌輸出到 stdout/stderr。

raw_log_dir="${1:-}"
recipients_file="${2:-}"
output_file="${3:-}"
age_bin="${4:-}"
status_file="${5:-}"

tmp_out=""
succeeded=0

write_status() {
  local value="$1"
  if [[ -n "$status_file" ]]; then
    mkdir -p "$(dirname "$status_file")" 2>/dev/null || true
    printf '%s\n' "$value" > "$status_file" 2>/dev/null || true
  fi
}

cleanup_on_exit() {
  if [[ -n "$tmp_out" ]]; then
    rm -f "$tmp_out" 2>/dev/null || true
  fi
  if (( succeeded == 0 )); then
    if [[ -n "$output_file" ]]; then
      rm -f "$output_file" 2>/dev/null || true
    fi
    write_status "UNAVAILABLE"
  fi
}
trap cleanup_on_exit EXIT

fail_closed() {
  exit 1
}

# 1. 驗證輸入路徑與輸出檔名
if [[ -z "$raw_log_dir" || ! -d "$raw_log_dir" || -L "$raw_log_dir" ]]; then
  fail_closed
fi
if [[ -z "$output_file" || "$output_file" != *.age ]]; then
  fail_closed
fi
if [[ -L "$output_file" || -d "$output_file" ]]; then
  fail_closed
fi

# 至少要有一個一般檔案可打包
has_files=0
while IFS= read -r -d '' _; do
  has_files=1
  break
done < <(find "$raw_log_dir" -maxdepth 1 -type f -print0 2>/dev/null)
if (( has_files == 0 )); then
  fail_closed
fi

# 2. 驗證收件者檔存在且格式合法（只允許 age 公鑰，拒絕空檔、私鑰或格式錯誤）
if [[ -z "$recipients_file" || ! -f "$recipients_file" || -L "$recipients_file" || ! -r "$recipients_file" ]]; then
  fail_closed
fi

recipient_count=0
while IFS= read -r raw_line || [[ -n "$raw_line" ]]; do
  line="${raw_line%$'\r'}"
  if [[ -z "$line" || "$line" == \#* ]]; then
    continue
  fi
  if [[ "$line" =~ ^age1[02-9ac-hj-np-z]{58}$ || "$line" =~ ^age1pq1[02-9ac-hj-np-z]{100,}$ ]]; then
    recipient_count=$((recipient_count + 1))
  else
    fail_closed
  fi
done < "$recipients_file"

if (( recipient_count == 0 )); then
  fail_closed
fi

# 3. 驗證 age 執行檔與版本（>= v1.4.0，支援 age1pq1... 後量子金鑰）
if [[ -z "$age_bin" || ! -x "$age_bin" || -d "$age_bin" ]]; then
  fail_closed
fi

age_version="$("$age_bin" --version 2>/dev/null || true)"
if [[ ! "$age_version" =~ ^v([0-9]+)\.([0-9]+)\.[0-9]+ ]]; then
  fail_closed
fi
age_major="${BASH_REMATCH[1]}"
age_minor="${BASH_REMATCH[2]}"
if (( 10#$age_major < 1 || (10#$age_major == 1 && 10#$age_minor < 4) )); then
  fail_closed
fi

# 4. 串流打包並加密（不在磁碟落地未加密 tar.gz）
out_dir="$(dirname "$output_file")"
mkdir -p "$out_dir"
chmod 700 "$out_dir"
tmp_out="$(mktemp "${out_dir}/.private-log.age.tmp.XXXXXX")"

if ! COPYFILE_DISABLE=1 tar -czf - -C "$raw_log_dir" . 2>/dev/null \
  | "$age_bin" -R "$recipients_file" -o "$tmp_out" >/dev/null 2>&1; then
  fail_closed
fi

# 5. 驗證密文檔非空且具備標準 age v1 標頭
if [[ ! -s "$tmp_out" ]]; then
  fail_closed
fi
first_line=""
IFS= read -r first_line < "$tmp_out" || fail_closed
if [[ "$first_line" != "age-encryption.org/v1" ]]; then
  fail_closed
fi

chmod 600 "$tmp_out"
mv -f "$tmp_out" "$output_file"
tmp_out=""
succeeded=1
write_status "AVAILABLE"
