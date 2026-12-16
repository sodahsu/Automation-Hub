#!/usr/bin/env bash
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
python3 - "$root" <<'PY'
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile

root = Path(sys.argv[1]).resolve()
runner = root / "scripts/common/run-ci.sh"
helper = root / "scripts/common/bridge-evidence.py"
install_age = root / "scripts/common/install-age.sh"
decrypt_tool = root / "scripts/common/decrypt-private-log.sh"
real_recipients = root / "config/ci-log-recipients.txt"

age_bin = shutil.which("age")
age_keygen_bin = shutil.which("age-keygen")
assert age_bin and age_keygen_bin, "age and age-keygen (>= v1.4.0) are required to run encrypted log tests"

sentinel_out = "PRIVATE_SENTINEL_STDOUT_9b41e20a"
sentinel_err = "PRIVATE_SENTINEL_STDERR_7c13d84f"
assertion_code = "CANDIDATE_REVIEW_BY_EXPIRED"


def make_pq_keypair(temp: Path) -> tuple[Path, Path]:
    key_file = temp / "test-pq.key"
    proc = subprocess.run(
        [age_keygen_bin, "-pq", "-o", str(key_file)],
        text=True, capture_output=True, check=True,
    )
    pub_line = ""
    for line in key_file.read_text(encoding="utf-8").splitlines():
        if line.startswith("# public key: "):
            pub_line = line.split(": ", 1)[1].strip()
            break
    assert pub_line.startswith("age1pq1"), (pub_line, proc.stderr)
    rec_file = temp / "recipients.txt"
    rec_file.write_text(pub_line + "\n", encoding="utf-8")
    return key_file, rec_file


def make_repo05_workspace(base: Path, *, should_pass: bool) -> Path:
    ws = base / "workspace"
    (ws / "tests").mkdir(parents=True)
    (ws / "scripts").mkdir()
    (ws / "architecture").mkdir()
    (ws / "docs").mkdir()
    (ws / "tests/test_basic.py").write_text(
        "import unittest\nclass BasicTests(unittest.TestCase):\n"
        f" def test_ok(self):\n  print({sentinel_out!r})\n  self.assertTrue(True)\n",
        encoding="utf-8",
    )
    if should_pass:
        (ws / "scripts/check-candidates.py").write_text(
            f"import sys\nprint({sentinel_out!r})\nprint({sentinel_err!r}, file=sys.stderr)\n",
            encoding="utf-8",
        )
    else:
        (ws / "scripts/check-candidates.py").write_text(
            "import sys\n"
            f"print({sentinel_out!r}, flush=True)\n"
            f"print({sentinel_err!r}, file=sys.stderr, flush=True)\n"
            f"print('HUB_CI_ASSERTION_V1:{assertion_code}', flush=True)\n"
            "raise SystemExit(1)\n",
            encoding="utf-8",
        )
    (ws / "architecture/contract.json").write_text('{"ok":true}\n', encoding="utf-8")
    (ws / "docs/CANDIDATE-CONTRACT.md").write_text("# Contract\n", encoding="utf-8")
    return ws


def make_repo03_workspace(base: Path, *, should_pass: bool) -> tuple[Path, Path]:
    ws = base / "workspace"
    ws.mkdir(parents=True)
    (ws / "package.json").write_text('{"name":"enc-test","version":"1.0.0","scripts":{"check:ci":"true"}}\n', encoding="utf-8")
    (ws / "package-lock.json").write_text('{"name":"enc-test","version":"1.0.0","lockfileVersion":3}\n', encoding="utf-8")
    bins = base / "bin"
    bins.mkdir()
    npm = bins / "npm"
    rc = 0 if should_pass else 1
    npm.write_text(
        "#!/usr/bin/env bash\n"
        f"echo {sentinel_out}\n"
        f"echo {sentinel_err} >&2\n"
        'if [[ "$1" == ci ]]; then exit 0; fi\n'
        f"exit {rc}\n",
        encoding="utf-8",
    )
    npm.chmod(0o700)
    return ws, bins


def assert_no_plaintext_leftovers(temp: Path) -> None:
    leftovers = list(temp.glob("automation-hub-*.log")) + list(temp.glob("automation-hub-raw-logs.*"))
    assert not leftovers, f"plaintext logs remained in RUNNER_TEMP: {leftovers}"


def run_and_publish(
    temp: Path,
    workspace: Path,
    alias: str,
    *,
    recipients: Path | None,
    age_path: str,
    extra_path: str = "",
) -> dict:
    evidence = temp / "stage-evidence/stage-evidence.json"
    diagnostic = temp / "ci-diagnostic.json"
    result_file = temp / "ci-result.txt"
    raw_summary = temp / "runner-summary.md"
    enc_log = temp / "encrypted-private-log/private-log.tar.gz.age"
    enc_status = temp / "encrypted-log-status.txt"

    run_env = dict(
        os.environ,
        RUNNER_TEMP=str(temp),
        PYTHON_BIN=sys.executable,
        ENCRYPTED_LOG_FILE=str(enc_log),
        ENCRYPTED_LOG_RECIPIENTS=str(recipients) if recipients is not None else str(temp / "does-not-exist.txt"),
        ENCRYPTED_LOG_STATUS_FILE=str(enc_status),
        AGE_BIN=age_path,
    )
    if extra_path:
        run_env["PATH"] = f"{extra_path}:{run_env['PATH']}"

    run = subprocess.run(
        ["bash", str(runner), str(workspace), str(raw_summary), alias,
         str(evidence), str(result_file), str(diagnostic)],
        env=run_env, text=True, capture_output=True,
    )
    assert_no_plaintext_leftovers(temp)

    runner_outcome = result_file.read_text(encoding="utf-8").strip()
    public_summary = temp / "public-summary.md"
    command_output = temp / "github-output.txt"
    publish_env = dict(
        os.environ,
        RUNNER_TEMP=str(temp),
        TARGET_ALIAS=alias,
        RUN_MODE="pr",
        RUNNER_OUTCOME=runner_outcome,
        GITHUB_RUN_ID="456",
        GITHUB_RUN_ATTEMPT="1",
        GITHUB_STEP_SUMMARY=str(public_summary),
        GITHUB_OUTPUT=str(command_output),
        DIAGNOSTIC_FILE=str(diagnostic),
        ENCRYPTED_LOG_FILE=str(enc_log),
        ENCRYPTED_LOG_STATUS_FILE=str(enc_status),
        HUB_SETUP_FAILED="false",
    )
    published = subprocess.run(
        [sys.executable, str(helper), "publish", str(evidence)],
        env=publish_env, text=True, capture_output=True,
    )
    assert published.returncode == 0, published.stderr

    summary_text = public_summary.read_text(encoding="utf-8")
    evidence_text = evidence.read_text(encoding="utf-8")
    outputs_text = command_output.read_text(encoding="utf-8")
    public_blob = "\n".join((
        summary_text, evidence_text, outputs_text,
        run.stdout, run.stderr, published.stdout, published.stderr,
    ))
    assert sentinel_out not in public_blob, public_blob
    assert sentinel_err not in public_blob, public_blob
    assert assertion_code not in public_blob, public_blob

    return {
        "run": run,
        "runner_outcome": runner_outcome,
        "summary": summary_text,
        "evidence": json.loads(evidence_text),
        "outputs": dict(line.split("=", 1) for line in outputs_text.splitlines() if "=" in line),
        "enc_log": enc_log,
        "enc_status": enc_status,
    }


def decrypt_archive(age_file: Path, key_file: Path, out_dir: Path) -> dict[str, str]:
    tar_path = out_dir / "decrypted.tar.gz"
    subprocess.run([age_bin, "-d", "-i", str(key_file), "-o", str(tar_path), str(age_file)], check=True)
    files = {}
    with tarfile.open(tar_path, "r:gz") as tf:
        for member in tf.getmembers():
            if member.isfile():
                extracted = tf.extractfile(member)
                assert extracted is not None
                files[Path(member.name).name] = extracted.read().decode("utf-8", errors="replace")
    return files


# 1. End-to-end FAIL (assertion) with PQ test key: ciphertext hides sentinel, round-trip restores full raw output
with tempfile.TemporaryDirectory(prefix="hub-enc-fail-") as directory:
    temp = Path(directory)
    key_file, rec_file = make_pq_keypair(temp)
    ws = make_repo05_workspace(temp, should_pass=False)
    res = run_and_publish(temp, ws, "repo-05", recipients=rec_file, age_path=age_bin)

    assert res["run"].returncode == 1
    assert res["runner_outcome"] == "FAILED"
    assert res["outputs"]["ci_outcome"] == "FAILED"
    assert res["outputs"]["encrypted_log_ready"] == "true"
    assert "加密日誌不可用" not in res["summary"], res["summary"]
    assert set(res["evidence"]) == {"schemaVersion", "target", "stages"}

    cipher_bytes = res["enc_log"].read_bytes()
    assert cipher_bytes.startswith(b"age-encryption.org/v1\n")
    assert sentinel_out.encode() not in cipher_bytes
    assert sentinel_err.encode() not in cipher_bytes

    decrypted_dir = temp / "check-decrypt"
    decrypted_dir.mkdir()
    decrypted_files = decrypt_archive(res["enc_log"], key_file, decrypted_dir)
    assert "00-run-meta.txt" in decrypted_files
    assert "01-unit-tests.log" in decrypted_files
    assert "02-candidate-contract.log" in decrypted_files
    cand_log = decrypted_files["02-candidate-contract.log"]
    assert sentinel_out in cand_log and sentinel_err in cand_log and assertion_code in cand_log

    # 9. Also verify scripts/common/decrypt-private-log.sh using this exact encrypted artifact!
    mock_bin = temp / "mock-gh-bin"
    mock_bin.mkdir()
    mock_gh = mock_bin / "gh"
    mock_gh.write_text(
        "#!/usr/bin/env bash\n"
        "set -Eeuo pipefail\n"
        'out_dir=""\n'
        'while (( $# )); do\n'
        '  if [[ "$1" == "--dir" ]]; then out_dir="$2"; shift 2; continue; fi\n'
        '  shift\n'
        'done\n'
        'mkdir -p "${out_dir}/hub-private-log-repo-05-attempt-1"\n'
        f'cp "{res["enc_log"]}" "${{out_dir}}/hub-private-log-repo-05-attempt-1/private-log.tar.gz.age"\n',
        encoding="utf-8",
    )
    mock_gh.chmod(0o700)

    # Deliberately set TMPDIR inside the repo to verify decrypt-private-log.sh refuses to write plaintext into the repo!
    repo_before = subprocess.check_output(["git", "-C", str(root), "status", "--porcelain"], text=True)
    dec_env = dict(
        os.environ,
        PATH=f"{mock_bin}:{os.environ['PATH']}",
        HUB_CI_AGE_KEY=str(key_file),
        TMPDIR=str(root),
    )
    dec_proc = subprocess.run(
        ["bash", str(decrypt_tool), "987654321"],
        env=dec_env, text=True, capture_output=True,
    )
    assert dec_proc.returncode == 0, dec_proc.stderr
    printed_path = Path(dec_proc.stdout.strip()).resolve()
    try:
        assert printed_path.is_dir(), printed_path
        assert not printed_path.is_relative_to(root), f"decrypted path leaked inside repo: {printed_path}"
        restored = (printed_path / "hub-private-log-repo-05-attempt-1/02-candidate-contract.log").read_text(encoding="utf-8")
        assert sentinel_out in restored and sentinel_err in restored
    finally:
        shutil.rmtree(printed_path.parent, ignore_errors=True)
    repo_after = subprocess.check_output(["git", "-C", str(root), "status", "--porcelain"], text=True)
    assert repo_before == repo_after, "decrypt-private-log.sh modified repo working tree"

    # Negative tests for decrypt-private-log.sh: invalid run-id and missing key
    bad_id = subprocess.run(["bash", str(decrypt_tool), "../evil"], env=dec_env, text=True, capture_output=True)
    assert bad_id.returncode != 0
    missing_key = subprocess.run(
        ["bash", str(decrypt_tool), "12345"],
        env=dict(dec_env, HUB_CI_AGE_KEY=str(temp / "missing.key")),
        text=True, capture_output=True,
    )
    assert missing_key.returncode != 0

# 2. End-to-end PASS with PQ test key
with tempfile.TemporaryDirectory(prefix="hub-enc-pass-") as directory:
    temp = Path(directory)
    key_file, rec_file = make_pq_keypair(temp)
    ws, bins = make_repo03_workspace(temp, should_pass=True)
    res = run_and_publish(temp, ws, "repo-03", recipients=rec_file, age_path=age_bin, extra_path=str(bins))

    assert res["run"].returncode == 0
    assert res["outputs"]["ci_outcome"] == "PASSED"
    assert res["outputs"]["encrypted_log_ready"] == "true"
    assert "加密日誌不可用" not in res["summary"]
    assert sentinel_out.encode() not in res["enc_log"].read_bytes()
    decrypted_dir = temp / "check-decrypt"
    decrypted_dir.mkdir()
    decrypted_files = decrypt_archive(res["enc_log"], key_file, decrypted_dir)
    assert any(sentinel_out in content and sentinel_err in content for content in decrypted_files.values())

# 3. Smoke test with real repo config/ci-log-recipients.txt (post-quantum public key)
with tempfile.TemporaryDirectory(prefix="hub-enc-real-rec-") as directory:
    temp = Path(directory)
    ws, bins = make_repo03_workspace(temp, should_pass=True)
    res = run_and_publish(temp, ws, "repo-03", recipients=real_recipients, age_path=age_bin, extra_path=str(bins))
    assert res["outputs"]["ci_outcome"] == "PASSED"
    assert res["outputs"]["encrypted_log_ready"] == "true"
    cipher = res["enc_log"].read_bytes()
    assert cipher.startswith(b"age-encryption.org/v1\n")
    assert sentinel_out.encode() not in cipher and sentinel_err.encode() not in cipher

# 4. Fail closed: missing recipients file must not upload and must not change PASS or FAIL
for should_pass, expected_outcome in [(True, "PASSED"), (False, "FAILED")]:
    with tempfile.TemporaryDirectory(prefix="hub-enc-missing-rec-") as directory:
        temp = Path(directory)
        if should_pass:
            ws, bins = make_repo03_workspace(temp, should_pass=True)
            res = run_and_publish(temp, ws, "repo-03", recipients=None, age_path=age_bin, extra_path=str(bins))
        else:
            ws = make_repo05_workspace(temp, should_pass=False)
            res = run_and_publish(temp, ws, "repo-05", recipients=None, age_path=age_bin)
        assert not res["enc_log"].exists(), "ciphertext must not exist when recipients file is missing"
        assert res["outputs"]["ci_outcome"] == expected_outcome
        assert res["outputs"]["encrypted_log_ready"] == "false"
        assert "加密日誌不可用" in res["summary"], res["summary"]

# 5. Fail closed: malformed recipients file (empty, invalid text, secret key line)
with tempfile.TemporaryDirectory(prefix="hub-enc-bad-rec-") as directory:
    temp = Path(directory)
    key_file, _ = make_pq_keypair(temp)
    secret_line = next(line for line in key_file.read_text(encoding="utf-8").splitlines() if not line.startswith("#"))
    for label, content in [("empty", ""), ("garbage", "not-an-age-key\n"), ("secret", secret_line + "\n")]:
        case_dir = temp / label
        case_dir.mkdir()
        bad_rec = case_dir / "bad-recipients.txt"
        bad_rec.write_text(content, encoding="utf-8")
        ws, bins = make_repo03_workspace(case_dir, should_pass=True)
        res = run_and_publish(case_dir, ws, "repo-03", recipients=bad_rec, age_path=age_bin, extra_path=str(bins))
        assert not res["enc_log"].exists(), label
        assert res["outputs"]["ci_outcome"] == "PASSED", label
        assert res["outputs"]["encrypted_log_ready"] == "false", label
        assert "加密日誌不可用" in res["summary"], (label, res["summary"])

# 6. Fail closed: missing age, old age (v1.1.1), or failing age command
with tempfile.TemporaryDirectory(prefix="hub-enc-bad-age-") as directory:
    temp = Path(directory)
    _, rec_file = make_pq_keypair(temp)

    fake_bins = temp / "fake-age-bins"
    fake_bins.mkdir()
    old_age = fake_bins / "old-age"
    old_age.write_text("#!/usr/bin/env bash\nif [[ \"$1\" == --version ]]; then echo v1.1.1; exit 0; fi\nexit 0\n", encoding="utf-8")
    old_age.chmod(0o700)

    failing_age = fake_bins / "failing-age"
    failing_age.write_text("#!/usr/bin/env bash\nif [[ \"$1\" == --version ]]; then echo v1.4.0; exit 0; fi\nexit 1\n", encoding="utf-8")
    failing_age.chmod(0o700)

    for label, bad_age_path in [
        ("missing-age", str(temp / "nonexistent-age")),
        ("old-age", str(old_age)),
        ("failing-age", str(failing_age)),
    ]:
        case_dir = temp / label
        case_dir.mkdir()
        ws, bins = make_repo03_workspace(case_dir, should_pass=True)
        res = run_and_publish(case_dir, ws, "repo-03", recipients=rec_file, age_path=bad_age_path, extra_path=str(bins))
        assert not res["enc_log"].exists(), label
        assert res["outputs"]["ci_outcome"] == "PASSED", label
        assert res["outputs"]["encrypted_log_ready"] == "false", label
        assert "加密日誌不可用" in res["summary"], (label, res["summary"])

# 7. Defense-in-depth: tampered plaintext planted at ciphertext path must be rejected and unlinked by publish
with tempfile.TemporaryDirectory(prefix="hub-enc-tampered-") as directory:
    temp = Path(directory)
    evidence = temp / "stage-evidence/stage-evidence.json"
    evidence.parent.mkdir(parents=True)
    evidence.write_text(json.dumps({
        "schemaVersion": 1,
        "target": "repo-03",
        "stages": [
            {"name": "package-json", "status": "PASS"},
            {"name": "package-lock", "status": "PASS"},
            {"name": "install", "status": "PASS"},
            {"name": "check:ci", "status": "PASS"},
        ],
    }) + "\n", encoding="utf-8")
    planted = temp / "encrypted-private-log/private-log.tar.gz.age"
    planted.parent.mkdir(parents=True)
    planted.write_text(f"plaintext {sentinel_out}\n", encoding="utf-8")
    status_file = temp / "encrypted-log-status.txt"
    status_file.write_text("AVAILABLE\n", encoding="utf-8")
    summary_file = temp / "public-summary.md"
    output_file = temp / "github-output.txt"

    pub = subprocess.run(
        [sys.executable, str(helper), "publish", str(evidence)],
        env=dict(
            os.environ,
            RUNNER_TEMP=str(temp),
            TARGET_ALIAS="repo-03",
            RUN_MODE="pr",
            RUNNER_OUTCOME="PASSED",
            GITHUB_RUN_ID="789",
            GITHUB_RUN_ATTEMPT="1",
            GITHUB_STEP_SUMMARY=str(summary_file),
            GITHUB_OUTPUT=str(output_file),
            ENCRYPTED_LOG_FILE=str(planted),
            ENCRYPTED_LOG_STATUS_FILE=str(status_file),
            HUB_SETUP_FAILED="false",
        ),
        text=True, capture_output=True,
    )
    assert pub.returncode == 0, pub.stderr
    assert not planted.exists(), "publish must unlink non-age file at ciphertext path"
    assert "encrypted_log_ready=false" in output_file.read_text(encoding="utf-8")
    assert "ci_outcome=PASSED" in output_file.read_text(encoding="utf-8")
    assert "加密日誌不可用" in summary_file.read_text(encoding="utf-8")
    assert sentinel_out not in summary_file.read_text(encoding="utf-8")

# 8. install-age.sh fail closed on SHA-256 mismatch and download failure
with tempfile.TemporaryDirectory(prefix="hub-install-age-test-") as directory:
    temp = Path(directory)
    for label, curl_body in [
        ("sha-mismatch", 'while (( $# )); do if [[ "$1" == "--output" ]]; then printf "tampered" > "$2"; shift 2; continue; fi; shift; done; exit 0'),
        ("download-error", "exit 22"),
    ]:
        case_dir = temp / label
        mock_bin = case_dir / "bin"
        dest_dir = case_dir / "age-bin"
        mock_bin.mkdir(parents=True)
        mock_curl = mock_bin / "curl"
        mock_curl.write_text("#!/usr/bin/env bash\n" + curl_body + "\n", encoding="utf-8")
        mock_curl.chmod(0o700)
        proc = subprocess.run(
            ["bash", str(install_age), str(dest_dir)],
            env=dict(os.environ, RUNNER_TEMP=str(case_dir), PATH=f"{mock_bin}:{os.environ['PATH']}"),
            text=True, capture_output=True,
        )
        assert proc.returncode != 0, label
        assert not (dest_dir / "age").exists(), label

print("Encrypted private log tests passed")
PY
