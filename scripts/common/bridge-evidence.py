import json
import os
from pathlib import Path
import re
import sys


CONTEXT = "automation-hub/private-ci"
STAGES = set("""
adapter package-json package-lock package-manager install local-git-baseline
unit-tests candidate-contract architecture-json architecture-doc openspec-strict
python-deps skill-sync health-unit-tests metadata-normalizer vault-health followup-radar
stale-fact-audit hub-drift index-drift relation-health memory-health source-link-format
claim-harvest source-backlog portable-ci-entrypoint check:ci lint typecheck test build
""".split())
SETUP = set("package-json package-lock package-manager install local-git-baseline python-deps".split())
# Single source of required stages per alias (names only, public-safe).
REQUIRED = {
    "repo-01": {"check:ci"},
    "repo-02": {"check:ci"},
    "repo-03": {"package-json", "package-lock", "install", "check:ci"},
    "repo-04": {"install", "portable-ci-entrypoint"},
    "repo-05": set("unit-tests candidate-contract architecture-json architecture-doc openspec-strict".split()),
    "repo-06": set("""skill-sync health-unit-tests metadata-normalizer vault-health followup-radar hub-drift
        index-drift relation-health memory-health source-link-format""".split()),
}
ENFORCED = set(REQUIRED)
STATUSES = {"PASS", "FAIL", "ADVISORY", "SKIP", "UNVERIFIED"}


def runner_file(value, *, expected=None, missing_ok=False):
    configured_root = Path(os.environ["RUNNER_TEMP"])
    path = Path(value)
    if not configured_root.is_absolute() or not path.is_absolute() or ".." in path.parts:
        raise ValueError

    root = configured_root.resolve(strict=True)
    if not root.is_dir() or root == root.parent:
        raise ValueError
    # The configured temp directory may itself have an OS-level alias.
    base = configured_root if path.is_relative_to(configured_root) else root
    relative = path.relative_to(base)
    if not relative.parts or (expected is not None and relative != expected):
        raise ValueError

    candidate = root / (expected if expected is not None else relative)
    # Reject symlinks below RUNNER_TEMP, including a symlink at the file itself.
    try:
        if candidate.resolve() != candidate:
            raise ValueError
    except RuntimeError:
        raise ValueError from None
    if (candidate.exists() or not missing_ok) and not candidate.is_file():
        raise ValueError
    return candidate


def read_diagnostic(path):
    if path.stat().st_size > 512:
        raise ValueError
    data = json.loads(path.read_text())
    if (not isinstance(data, dict) or set(data) != {"classification", "stage", "exitCode"}
            or data["classification"] not in {"CLIENT_PREFLIGHT_NONZERO", "UNDETERMINED"}
            or data["stage"] not in STAGES or type(data["exitCode"]) is not int
            or not 0 <= data["exitCode"] <= 255):
        raise ValueError
    if data["classification"] == "CLIENT_PREFLIGHT_NONZERO" and (data["stage"] != "portable-ci-entrypoint" or not 0 < data["exitCode"] < 126):
        raise ValueError
    return data


def status_gate(path, sha, url, phase):
    data = json.loads(path.read_text())
    if data["sha"] != sha or not isinstance(data["statuses"], list):
        raise ValueError
    matching = [entry for entry in data["statuses"] if entry["context"] == CONTEXT]
    if not matching:
        if data["total_count"] != len(data["statuses"]):
            raise ValueError
        return phase == "claim" and url.endswith("/attempts/1")
    if len(matching) != 1:
        raise ValueError
    status = matching[0]
    previous_url = status["target_url"]
    if phase == "report":
        return previous_url == url and status["state"] == "pending"
    run_url, attempt = url.rsplit("/attempts/", 1)
    if attempt == "1" or not isinstance(previous_url, str):
        return False
    if previous_url == run_url:
        return True
    previous = re.fullmatch(re.escape(run_url) + r"/attempts/([1-9][0-9]*)", previous_url)
    return previous is not None and int(previous[1]) < int(attempt)


def read_stages(path, alias):
    if path.stat().st_size > 16384:
        raise ValueError
    data = json.loads(path.read_text())
    if (set(data) != {"schemaVersion", "target", "stages"} or type(data["schemaVersion"]) is not int
            or data["schemaVersion"] != 1
            or data["target"] != alias or not isinstance(data["stages"], list) or not data["stages"]):
        raise ValueError
    stages = data["stages"]
    names = set()
    for stage in stages:
        if (set(stage) != {"name", "status"} or stage["name"] not in STAGES
                or stage["name"] in names or stage["status"] not in STATUSES):
            raise ValueError
        names.add(stage["name"])
    return stages


def publish(path):
    alias, mode, outcome, run_id, attempt = (
        os.environ[key] for key in ("TARGET_ALIAS", "RUN_MODE", "RUNNER_OUTCOME", "GITHUB_RUN_ID", "GITHUB_RUN_ATTEMPT")
    )
    if (not re.fullmatch(r"repo-0[1-6]", alias) or mode not in {"pr", "default"}
            or not all(re.fullmatch(r"[1-9][0-9]*", number) for number in (run_id, attempt))):
        raise ValueError
    result = "INFRASTRUCTURE_ERROR"
    stages = []
    missing = []
    try:
        stages = read_stages(path, alias)
        path.write_text(json.dumps({"schemaVersion": 1, "target": alias, "stages": stages}) + "\n")
        failed = [stage["name"] for stage in stages if stage["status"] == "FAIL"]
        unverified = any(stage["status"] == "UNVERIFIED" for stage in stages)
        passed = {stage["name"] for stage in stages if stage["status"] == "PASS"}
        verified = bool(passed - SETUP - {"stale-fact-audit"})
        required = REQUIRED[alias] if alias in ENFORCED else set()
        missing = sorted(REQUIRED[alias] - passed)
        if outcome == "PASSED" and verified and required <= passed and not failed and not unverified:
            result = "PASSED"
        elif outcome == "PASSED" and verified and not required <= passed and not failed and not unverified:
            result = "UNVERIFIED"
        elif outcome == "FAILED" and failed and not SETUP.intersection(failed) and not unverified:
            result = "FAILED"
        elif outcome == "UNVERIFIED" and not verified:
            result = "UNVERIFIED"
    except (OSError, ValueError, TypeError, KeyError):
        stages = []
        missing = []
        path.unlink(missing_ok=True)

    with runner_file(os.environ["GITHUB_STEP_SUMMARY"], missing_ok=True).open("a") as summary:
        kind = "exact PR head" if mode == "pr" else "default branch (not PR evidence)"
        print(f"## {alias}: {result}\n\nRun {run_id}, attempt {attempt} · {kind}\n", file=summary)
        if stages:
            print("| Stage | Status |\n| --- | --- |", file=summary)
            for stage in stages:
                print(f"| {stage['name']} | {stage['status']} |", file=summary)
        if missing and result in {"PASSED", "UNVERIFIED"}:
            print(f"\nRequired stages missing: {len(missing)} ({', '.join(missing)}).", file=summary)
        if result == "INFRASTRUCTURE_ERROR":
            if os.environ.get("HUB_SETUP_FAILED") == "true":
                print("\nDiagnosis: RUNNER_FAILURE", file=summary)
            elif os.environ.get("DIAGNOSTIC_FILE"):
                try:
                    diagnostic = read_diagnostic(runner_file(
                        os.environ["DIAGNOSTIC_FILE"], expected=Path("ci-diagnostic.json")))
                    print(f"\nDiagnosis: {diagnostic['classification']} · {diagnostic['stage']} · exit {diagnostic['exitCode']}", file=summary)
                except (OSError, ValueError, TypeError, KeyError):
                    pass
    with runner_file(os.environ["GITHUB_OUTPUT"], missing_ok=True).open("a") as outputs:
        print(f"ci_outcome={result}", file=outputs)
        print(f"required_missing_count={len(missing) if result in {'PASSED', 'UNVERIFIED'} else 0}", file=outputs)
        for name in ("pass", "fail", "skip"):
            print(f"{name}_count={sum(stage['status'] == name.upper() for stage in stages)}", file=outputs)


try:
    if sys.argv[1] == "publish":
        publish(runner_file(
            sys.argv[2], expected=Path("stage-evidence/stage-evidence.json"), missing_ok=True))
    elif sys.argv[1] in {"claim", "report"}:
        phase, status_path, sha, url = sys.argv[1:]
        name = Path(status_path).name
        if not re.fullmatch(r"status-lookup\.[A-Za-z0-9]{6}", name):
            raise ValueError
        print(str(status_gate(runner_file(status_path, expected=Path(name)), sha, url, phase)).lower())
    else:
        raise ValueError
except (OSError, ValueError, TypeError, KeyError, IndexError):
    sys.exit("Invalid or unavailable bridge evidence.")
