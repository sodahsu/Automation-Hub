#!/usr/bin/env bash
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
python3 - "$root" <<'PY'
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile

root = Path(sys.argv[1])
runner = root / "scripts/common/run-ci.sh"
helper = root / "scripts/common/bridge-evidence.py"
sentinel = "PRIVATE_SENTINEL_8f77f29a"
code = "CANDIDATE_REVIEW_BY_EXPIRED"


def invoke_parser(temp, stage, exit_code, contents, path=None):
    safe_stage = stage.replace(":", "-")
    log = path or (temp / f"automation-hub-{safe_stage}.log")
    log.write_text(contents, encoding="utf-8")
    env = dict(os.environ, RUNNER_TEMP=str(temp))
    result = subprocess.run(
        [sys.executable, str(helper), "extract-assertion", str(log), stage, str(exit_code)],
        env=env, text=True, capture_output=True, check=True,
    )
    return result.stdout.rstrip("\n")


def check_parser_contract():
    with tempfile.TemporaryDirectory(prefix="hub-assertion-parser-") as directory:
        temp = Path(directory)
        valid = f"hidden {sentinel}\nHUB_CI_ASSERTION_V1:{code}\n"
        assert invoke_parser(temp, "candidate-contract", 1, valid) == code
        assert invoke_parser(temp, "metadata-normalizer", 1, "HUB_CI_ASSERTION_V1:METADATA_NORMALIZATION_FAILED\n") == "METADATA_NORMALIZATION_FAILED"
        assert invoke_parser(temp, "candidate-contract", 1, "ordinary failure text\n") == ""
        assert invoke_parser(temp, "candidate-contract", 1, f"HUB_CI_ASSERTION_V1:{code}:private\n") == ""
        assert invoke_parser(temp, "candidate-contract", 1, f"HUB_CI_ASSERTION_V1:UNKNOWN_CODE\n") == ""
        assert invoke_parser(temp, "candidate-contract", 1, f"HUB_CI_ASSERTION_V1:{code}\nHUB_CI_ASSERTION_V1:{code}\n") == ""
        assert invoke_parser(temp, "metadata-normalizer", 1, f"HUB_CI_ASSERTION_V1:{code}\n") == ""
        assert invoke_parser(temp, "candidate-contract", 124, f"HUB_CI_ASSERTION_V1:{code}\n") == ""
        assert invoke_parser(temp, "candidate-contract", 127, f"HUB_CI_ASSERTION_V1:{code}\n") == ""
        outside = temp.parent / (temp.name + "-outside.log")
        outside.write_text(f"HUB_CI_ASSERTION_V1:{code}\n", encoding="utf-8")
        assert invoke_parser(temp, "candidate-contract", 1, "", path=outside) == ""
        outside.unlink()


def make_workspace(base, behavior, exit_code):
    workspace = base / "workspace"
    (workspace / "tests").mkdir(parents=True)
    (workspace / "scripts").mkdir()
    (workspace / "tests/test_basic.py").write_text(
        "import unittest\nclass BasicTests(unittest.TestCase):\n def test_ok(self): self.assertTrue(True)\n",
        encoding="utf-8",
    )
    script = [
        "import os, signal, sys",
        f"print({sentinel!r}, flush=True)",
    ]
    if behavior == "valid-marker":
        script.append(f"print('HUB_CI_ASSERTION_V1:{code}', flush=True)")
    elif behavior == "timeout-marker":
        script.append(f"print('HUB_CI_ASSERTION_V1:{code}', flush=True)")
    elif behavior == "signal-marker":
        script.extend([f"print('HUB_CI_ASSERTION_V1:{code}', flush=True)", "os.kill(os.getpid(), signal.SIGTERM)"])
    script.append(f"raise SystemExit({exit_code})")
    (workspace / "scripts/check-candidates.py").write_text("\n".join(script) + "\n", encoding="utf-8")
    return workspace


def run_case(name, behavior, exit_code, expected_result, expected_stage_status,
             hub_setup_failed="false", expected_published_result=None):
    expected_published_result = expected_published_result or expected_result
    with tempfile.TemporaryDirectory(prefix=f"hub-ci-{name}-") as directory:
        temp = Path(directory)
        workspace = make_workspace(temp, behavior, exit_code)
        evidence = temp / "stage-evidence/stage-evidence.json"
        diagnostic = temp / "ci-diagnostic.json"
        result_file = temp / "ci-result.txt"
        raw_summary = temp / "runner-summary.md"
        run_env = dict(os.environ, RUNNER_TEMP=str(temp), PYTHON_BIN=sys.executable)
        run = subprocess.run(
            ["bash", str(runner), str(workspace), str(raw_summary), "repo-05",
             str(evidence), str(result_file), str(diagnostic)],
            env=run_env, text=True, capture_output=True,
        )
        assert run.returncode != 0, (name, run.returncode)
        assert result_file.read_text().strip() == expected_result, (name, result_file.read_text())
        data = json.loads(evidence.read_text(encoding="utf-8"))
        assert set(data) == {"schemaVersion", "target", "stages"}, data
        assert data["schemaVersion"] == 1 and data["target"] == "repo-05", data
        assert all(set(stage) == {"name", "status"} for stage in data["stages"]), data
        candidate = next(stage for stage in data["stages"] if stage["name"] == "candidate-contract")
        assert candidate["status"] == expected_stage_status, (name, candidate)
        diagnostic_data = json.loads(diagnostic.read_text(encoding="utf-8"))
        assert sentinel not in diagnostic.read_text(encoding="utf-8"), diagnostic_data
        if expected_result == "FAILED":
            assert diagnostic_data == {
                "classification": "TARGET_ASSERTION_NONZERO",
                "stage": "candidate-contract",
                "exitCode": 1,
                "assertionCode": code,
            }, diagnostic_data

        public_summary = temp / "public-summary.md"
        command_output = temp / "github-output.txt"
        publish_env = dict(
            run_env,
            TARGET_ALIAS="repo-05",
            RUN_MODE="pr",
            RUNNER_OUTCOME=expected_result,
            GITHUB_RUN_ID="123",
            GITHUB_RUN_ATTEMPT="1",
            GITHUB_STEP_SUMMARY=str(public_summary),
            GITHUB_OUTPUT=str(command_output),
            DIAGNOSTIC_FILE=str(diagnostic),
            HUB_SETUP_FAILED=hub_setup_failed,
        )
        published = subprocess.run(
            [sys.executable, str(helper), "publish", str(evidence)],
            env=publish_env, text=True, capture_output=True,
        )
        assert published.returncode == 0, (name, published.stderr)
        summary = public_summary.read_text(encoding="utf-8")
        artifact = evidence.read_text(encoding="utf-8")
        outputs = command_output.read_text(encoding="utf-8")
        public = "\n".join((summary, artifact, outputs, run.stdout, run.stderr,
                              published.stdout, published.stderr))
        assert sentinel not in public, (name, public)
        assert code not in public, (name, public)

        if expected_published_result == "FAILED":
            assert "## repo-05: FAILED" in summary, summary
            assert "Failure: candidate-contract — 候選資料中有已過期的 reviewBy 欄位。" in summary, summary
            assert "ci_outcome=FAILED" in outputs, outputs
        else:
            assert "## repo-05: INFRASTRUCTURE_ERROR" in summary, summary
            if expected_stage_status == "UNVERIFIED":
                assert "candidate-contract" in summary and "UNVERIFIED" in summary, summary
            assert "Failure: candidate-contract" not in summary, summary
            assert "ci_outcome=INFRASTRUCTURE_ERROR" in outputs, outputs
            if hub_setup_failed == "true":
                assert "Diagnosis: RUNNER_FAILURE" in summary, summary


check_parser_contract()
run_case("assertion", "valid-marker", 1, "FAILED", "FAIL")
run_case("hub-failure-precedence", "valid-marker", 1, "FAILED", "FAIL",
         hub_setup_failed="true", expected_published_result="INFRASTRUCTURE_ERROR")
run_case("plain-exit-one", "plain-output", 1, "INFRASTRUCTURE_ERROR", "UNVERIFIED")
run_case("timeout", "timeout-marker", 124, "INFRASTRUCTURE_ERROR", "UNVERIFIED")
run_case("signal", "signal-marker", 1, "INFRASTRUCTURE_ERROR", "UNVERIFIED")
print("CI failure classification and privacy tests passed")
PY
