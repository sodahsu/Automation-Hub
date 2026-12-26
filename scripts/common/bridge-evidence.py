import json
import os
from pathlib import Path
import re
import sys


CONTEXT = "automation-hub/private-ci"
STAGES = set("""
adapter python-runtime package-json package-lock package-manager install local-git-baseline
unit-tests candidate-contract architecture-json architecture-doc openspec-strict
python-deps entry-sync skill-sync health-unit-tests metadata-normalizer vault-health followup-radar
stale-fact-audit hub-drift index-drift relation-health graph-link-drift memory-health source-link-format
claim-harvest source-backlog portable-ci-entrypoint check:ci lint typecheck test build
""".split())
SETUP = set("package-json package-lock package-manager install local-git-baseline python-deps python-runtime".split())
CONTRACT_FAILURES = {"package-json", "package-lock", "check:ci", "portable-ci-entrypoint", "relation-health"}
# Single source of required stages per alias (names only, public-safe).
REQUIRED = {
    "repo-01": {"check:ci"},
    "repo-02": {"check:ci"},
    "repo-03": {"package-json", "package-lock", "install", "check:ci"},
    "repo-04": {"install", "portable-ci-entrypoint"},
    "repo-05": set("unit-tests candidate-contract architecture-json architecture-doc openspec-strict".split()),
    "repo-06": set("""entry-sync skill-sync health-unit-tests metadata-normalizer vault-health followup-radar hub-drift
        index-drift relation-health graph-link-drift memory-health source-link-format""".split()),
}
ENFORCED = set(REQUIRED)
STATUSES = {"PASS", "FAIL", "ADVISORY", "SKIP", "UNVERIFIED"}
PREFLIGHT_STAGE = re.compile(r"[A-Za-z0-9][A-Za-z0-9 ._()/:+-]{0,79}\Z")
PREFLIGHT_STAGE_HEADING = re.compile(r"── ([A-Za-z0-9][A-Za-z0-9 ._()/:+-]{0,79}) ──\Z")
PREFLIGHT_TOKEN = re.compile(
    r"(?:gh[pousr]_[A-Za-z0-9]{16,}|github"
    r"_pat_[A-Za-z0-9_]{16,}|sk-[A-Za-z0-9_-]{20,}|xox[baprs]-[A-Za-z0-9-]{16,})",
    re.IGNORECASE,
)
PREFLIGHT_FAILURE = re.compile(
    r"\[[0-9]{1,3}/[0-9]{1,3}\] FAIL ([A-Za-z0-9][A-Za-z0-9 ._()/:+-]{0,79}) [0-9]+(?:\.[0-9]+)?s; running: .*\Z"
)
PREFLIGHT_SUMMARY = re.compile(r"Preflight: pass=([0-9]{1,3}) warn=([0-9]{1,3}) fail=([0-9]{1,3}) skip=([0-9]{1,3})\Z")
ASSERTION_MARKER = "HUB_CI_ASSERTION_V1"
ASSERTION_PREFIX = ASSERTION_MARKER + ":"
ASSERTION_REASONS = {
    ("candidate-contract", "ASSERTION_FAILED"): "候選契約檢查 assertion 未通過",
    ("candidate-contract", "CANDIDATE_REVIEW_BY_EXPIRED"): "候選資料中有已過期的 reviewBy 欄位",
    ("metadata-normalizer", "ASSERTION_FAILED"): "metadata 正規化檢查 assertion 未通過",
    ("metadata-normalizer", "METADATA_NORMALIZATION_FAILED"): "metadata 正規化檢查未通過",
}
ASSERTION_LINE = re.compile(re.escape(ASSERTION_PREFIX) + r"([A-Z][A-Z0-9_]{0,47})\Z")
AGE_HEADER = b"age-encryption.org/v1\n"
MAX_ENCRYPTED_LOG_BYTES = 50 * 1024 * 1024


def extract_preflight(path):
    failures = []
    counts = None
    try:
        validated_path = runner_file(path, expected=Path("automation-hub-portable-ci-entrypoint.log"))
        with validated_path.open(encoding="utf-8", errors="strict") as log:
            lines = [line.rstrip("\r\n") for line in log]
            for index, line in enumerate(lines):
                match = PREFLIGHT_FAILURE.fullmatch(line)
                next_line = lines[index + 1] if index + 1 < len(lines) else ""
                structurally_next = (not next_line or next_line.startswith("[")
                                     or PREFLIGHT_SUMMARY.fullmatch(next_line)
                                     or PREFLIGHT_STAGE_HEADING.fullmatch(next_line))
                if (match and structurally_next and len(failures) < 5
                        and not PREFLIGHT_TOKEN.search(match.group(1))):
                    failures.append(match.group(1))
                match = PREFLIGHT_SUMMARY.fullmatch(line)
                if match:
                    counts = {key: int(value) for key, value in zip(("pass", "warn", "fail", "skip"), match.groups())}
    except (OSError, UnicodeError, ValueError):
        return {"failedStages": [], "counts": None}
    return {"failedStages": failures, "counts": counts}


def read_preflight(data):
    if not isinstance(data, dict) or set(data) != {"failedStages", "counts"}:
        raise ValueError
    stages = data["failedStages"]
    if (not isinstance(stages, list) or len(stages) > 5
            or any(not isinstance(stage, str) or len(stage) > 80 or not PREFLIGHT_STAGE.fullmatch(stage)
                   or PREFLIGHT_TOKEN.search(stage) for stage in stages)
            or len(stages) != len(set(stages))):
        raise ValueError
    counts = data["counts"]
    if counts is not None and (not isinstance(counts, dict) or set(counts) != {"pass", "warn", "fail", "skip"}
                               or any(type(value) is not int or not 0 <= value <= 999 for value in counts.values())):
        raise ValueError
    return {"failedStages": stages, "counts": counts}


def extract_assertion(path, stage, exit_code):
    if not any(item_stage == stage for item_stage, _ in ASSERTION_REASONS):
        return ""
    if type(exit_code) is not int or not 0 < exit_code < 124:
        return ""

    safe_stage = re.sub(r"[^A-Za-z0-9_-]+", "-", stage)
    expected = Path(f"automation-hub-{safe_stage}.log")
    marker = None
    try:
        validated_path = runner_file(path, expected=expected)
        with validated_path.open(encoding="utf-8", errors="strict") as log:
            for raw_line in log:
                line = raw_line.rstrip("\r\n")
                if line.startswith(ASSERTION_MARKER):
                    match = ASSERTION_LINE.fullmatch(line)
                    if match is None or marker is not None:
                        return ""
                    marker = match.group(1)
    except (OSError, UnicodeError, ValueError):
        return ""

    if marker is None or (stage, marker) not in ASSERTION_REASONS:
        return ""
    return marker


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
    if path.stat().st_size > 1024:
        raise ValueError
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict) or data.get("classification") not in {
            "CLIENT_PREFLIGHT_NONZERO", "TARGET_ASSERTION_NONZERO", "UNDETERMINED"}:
        raise ValueError
    classification = data["classification"]
    if classification == "TARGET_ASSERTION_NONZERO":
        if (set(data) != {"classification", "stage", "exitCode", "assertionCode"}
                or type(data["exitCode"]) is not int or not 0 < data["exitCode"] < 124
                or data.get("assertionCode") is None
                or (data.get("stage"), data.get("assertionCode")) not in ASSERTION_REASONS):
            raise ValueError
    elif classification == "CLIENT_PREFLIGHT_NONZERO":
        if (set(data) not in ({"classification", "stage", "exitCode"},
                              {"classification", "stage", "exitCode", "preflight"})
                or data.get("stage") != "portable-ci-entrypoint"
                or type(data.get("exitCode")) is not int or not 0 < data["exitCode"] < 124):
            raise ValueError
    elif (set(data) != {"classification", "stage", "exitCode"}
          or data.get("stage") not in STAGES or type(data.get("exitCode")) is not int
          or not 0 <= data["exitCode"] <= 255):
        raise ValueError
    if "preflight" in data:
        data["preflight"] = read_preflight(data["preflight"])
    return data


def status_gate(path, sha, url, phase):
    data = json.loads(path.read_text(encoding="utf-8"))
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
    data = json.loads(path.read_text(encoding="utf-8"))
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


def verify_encrypted_log():
    log_env = os.environ.get("ENCRYPTED_LOG_FILE")
    status_env = os.environ.get("ENCRYPTED_LOG_STATUS_FILE")
    if not log_env and not status_env:
        return None

    try:
        if status_env:
            status_path = runner_file(status_env, expected=Path("encrypted-log-status.txt"))
            if status_path.read_text(encoding="utf-8").strip() != "AVAILABLE":
                raise ValueError
        if not log_env:
            raise ValueError
        candidate = runner_file(log_env, expected=Path("encrypted-private-log/private-log.tar.gz.age"))
        size = candidate.stat().st_size
        if size <= len(AGE_HEADER) or size > MAX_ENCRYPTED_LOG_BYTES:
            raise ValueError
        with candidate.open("rb") as handle:
            if handle.read(len(AGE_HEADER)) != AGE_HEADER:
                raise ValueError
        return True
    except (OSError, ValueError, UnicodeError):
        if log_env:
            try:
                bad = runner_file(
                    log_env,
                    expected=Path("encrypted-private-log/private-log.tar.gz.age"),
                    missing_ok=True,
                )
                bad.unlink(missing_ok=True)
            except (OSError, ValueError):
                pass
        return False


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
    preflight = None
    assertion_failure = None
    diagnostic = None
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
        elif outcome == "FAILED" and failed and set(failed) <= CONTRACT_FAILURES and not unverified:
            result = "FAILED"
        elif outcome == "UNVERIFIED" and not verified:
            result = "UNVERIFIED"
        diagnostic_path = os.environ.get("DIAGNOSTIC_FILE")
        if diagnostic_path:
            try:
                diagnostic = read_diagnostic(runner_file(diagnostic_path, expected=Path("ci-diagnostic.json")))
            except (OSError, ValueError, TypeError, KeyError):
                diagnostic = None
        if (diagnostic and diagnostic["classification"] == "TARGET_ASSERTION_NONZERO"
                and outcome == "FAILED" and os.environ.get("HUB_SETUP_FAILED") != "true"
                and not unverified and failed == [diagnostic["stage"]]):
            result = "FAILED"
            assertion_failure = {
                "stage": diagnostic["stage"],
                "reason": ASSERTION_REASONS[(diagnostic["stage"], diagnostic["assertionCode"])],
            }
        if alias == "repo-04" and diagnostic_path:
            if (diagnostic and diagnostic["classification"] == "CLIENT_PREFLIGHT_NONZERO"
                    and "preflight" in diagnostic):
                preflight = read_preflight(diagnostic["preflight"])
                if (preflight["failedStages"] and outcome == "FAILED"
                        and os.environ.get("HUB_SETUP_FAILED") != "true"
                        and {stage["name"]: stage["status"] for stage in stages}.get("portable-ci-entrypoint") == "UNVERIFIED"
                        and all(stage["status"] == "PASS" for stage in stages if stage["name"] == "install")
                        and any(stage["name"] == "install" for stage in stages)
                        and all(stage["status"] != "UNVERIFIED" for stage in stages if stage["name"] != "portable-ci-entrypoint")
                        and not failed):
                    result = "FAILED"
        if os.environ.get("HUB_SETUP_FAILED") == "true":
            result = "INFRASTRUCTURE_ERROR"
            assertion_failure = None
        if preflight:
            evidence = json.loads(path.read_text(encoding="utf-8"))
            evidence["portablePreflight"] = preflight
            path.write_text(json.dumps(evidence, separators=(",", ":")) + "\n", encoding="utf-8")
    except (OSError, ValueError, TypeError, KeyError):
        stages = []
        missing = []
        path.unlink(missing_ok=True)

    encrypted_log_ready = verify_encrypted_log()

    with runner_file(os.environ["GITHUB_STEP_SUMMARY"], missing_ok=True).open("a") as summary:
        kind = "exact PR head" if mode == "pr" else "default branch (not PR evidence)"
        print(f"## {alias}: {result}\n\nRun {run_id}, attempt {attempt} · {kind}\n", file=summary)
        if stages:
            print("| Stage | Status |\n| --- | --- |", file=summary)
            for stage in stages:
                print(f"| {stage['name']} | {stage['status']} |", file=summary)
        if missing and result in {"PASSED", "UNVERIFIED"}:
            print(f"\nRequired stages missing: {len(missing)} ({', '.join(missing)}).", file=summary)
        if result == "FAILED" and assertion_failure:
            print(f"\nFailure: {assertion_failure['stage']} — {assertion_failure['reason']}。", file=summary)
        if result == "INFRASTRUCTURE_ERROR":
            if os.environ.get("HUB_SETUP_FAILED") == "true":
                print("\nDiagnosis: RUNNER_FAILURE", file=summary)
            elif diagnostic:
                print(f"\nDiagnosis: {diagnostic['classification']} · {diagnostic['stage']} · exit {diagnostic['exitCode']}", file=summary)
        if preflight:
            print(f"\nPortable preflight failed stages: {', '.join(preflight['failedStages'])}.", file=summary)
            counts = preflight["counts"]
            if counts:
                print("Preflight counts: " + " / ".join(f"{key.upper()} {counts[key]}" for key in ("pass", "warn", "fail", "skip")), file=summary)
        if encrypted_log_ready is False:
            print("\n加密日誌不可用", file=summary)
    with runner_file(os.environ["GITHUB_OUTPUT"], missing_ok=True).open("a") as outputs:
        print(f"ci_outcome={result}", file=outputs)
        if encrypted_log_ready is not None:
            print(f"encrypted_log_ready={'true' if encrypted_log_ready else 'false'}", file=outputs)
        if preflight and preflight["failedStages"]:
            print("preflight_failed_stages=" + ",".join(preflight["failedStages"]), file=outputs)
        print(f"required_missing_count={len(missing) if result in {'PASSED', 'UNVERIFIED'} else 0}", file=outputs)
        for name in ("pass", "fail", "skip"):
            print(f"{name}_count={sum(stage['status'] == name.upper() for stage in stages)}", file=outputs)


try:
    if sys.argv[1] == "extract-preflight":
        print(json.dumps(extract_preflight(sys.argv[2]), separators=(",", ":")))
    elif sys.argv[1] == "extract-assertion":
        print(extract_assertion(sys.argv[2], sys.argv[3], int(sys.argv[4])))
    elif sys.argv[1] == "publish":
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
