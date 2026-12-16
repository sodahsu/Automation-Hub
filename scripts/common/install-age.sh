#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

# 從官方 GitHub Release 下載指定版本的 age（>= v1.4.0，支援 age1pq1... 後量子公鑰），
# 經 SHA-256 驗證無誤後才解壓使用，絕不透過 apt 安裝舊版。

dest_dir="${1:?Usage: install-age.sh <dest-dir>}"

readonly AGE_VERSION="v1.4.0"
readonly AGE_LINUX_AMD64_SHA256="63d2f666efd5456eff86c956449ecb322f2b6eb6c5a5af4714ebb318650867cd"
readonly AGE_LINUX_ARM64_SHA256="2d6f8a8c3eb30f365103993601a71fce71e57eeccf6a4c43c42192f899eab436"
readonly AGE_DARWIN_AMD64_SHA256="1e85787809b37cd1917f67029f47f47ee9c9940545beb1f60e08ee5feac3fade"
readonly AGE_DARWIN_ARM64_SHA256="4df1e454ac5385da12332df159e74c1c834cd59aac80dc084d0dcac3a9ce4876"

os="$(uname -s | tr '[:upper:]' '[:lower:]')"
arch_raw="$(uname -m)"
case "${os}:${arch_raw}" in
  linux:x86_64|linux:amd64)
    arch="amd64"
    expected_sha256="${AGE_LINUX_AMD64_SHA256}"
    ;;
  linux:aarch64|linux:arm64)
    arch="arm64"
    expected_sha256="${AGE_LINUX_ARM64_SHA256}"
    ;;
  darwin:x86_64|darwin:amd64)
    arch="amd64"
    expected_sha256="${AGE_DARWIN_AMD64_SHA256}"
    ;;
  darwin:aarch64|darwin:arm64)
    arch="arm64"
    expected_sha256="${AGE_DARWIN_ARM64_SHA256}"
    ;;
  *)
    echo "Unsupported platform for pinned age release: ${os}/${arch_raw}" >&2
    exit 1
    ;;
esac

url="https://github.com/FiloSottile/age/releases/download/${AGE_VERSION}/age-${AGE_VERSION}-${os}-${arch}.tar.gz"

tmp_dir="$(mktemp -d "${RUNNER_TEMP:-/tmp}/automation-hub-age-install.XXXXXX")"
trap 'rm -rf "${tmp_dir}"' EXIT

tarball="${tmp_dir}/age.tar.gz"
curl --silent --show-error --fail --location \
  --proto '=https' --proto-redir '=https' \
  --max-time 60 \
  --output "${tarball}" \
  "${url}"

if command -v sha256sum >/dev/null 2>&1; then
  actual_sha256="$(sha256sum "${tarball}" | awk '{print $1}')"
elif command -v shasum >/dev/null 2>&1; then
  actual_sha256="$(shasum -a 256 "${tarball}" | awk '{print $1}')"
else
  echo "No SHA-256 verification tool available." >&2
  exit 1
fi

if [[ "${actual_sha256}" != "${expected_sha256}" ]]; then
  echo "SHA-256 verification failed for age ${AGE_VERSION}." >&2
  exit 1
fi

extract_dir="${tmp_dir}/extract"
mkdir -p "${extract_dir}"
tar -xzf "${tarball}" -C "${extract_dir}" age/age

if [[ ! -f "${extract_dir}/age/age" || -L "${extract_dir}/age/age" ]]; then
  echo "Extracted age binary is missing or invalid." >&2
  exit 1
fi

mkdir -p "${dest_dir}"
chmod 700 "${dest_dir}"
install -m 700 "${extract_dir}/age/age" "${dest_dir}/age"

installed_version="$("${dest_dir}/age" --version 2>/dev/null || true)"
if [[ "${installed_version}" != "${AGE_VERSION}" ]]; then
  rm -f "${dest_dir}/age"
  echo "Unexpected age version after installation." >&2
  exit 1
fi

echo "Installed verified age ${installed_version}."
