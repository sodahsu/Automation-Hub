#!/usr/bin/env python3
from pathlib import Path
import re
import sys
import yaml

ROOT = Path(__file__).resolve().parents[2]
WORKFLOWS = ROOT / ".github" / "workflows"
PRIVATE_CI = WORKFLOWS / "private-ci.yml"
DETECTOR = WORKFLOWS / "detect-private-changes.yml"
RUN_CI = ROOT / "scripts" / "common" / "run-ci.sh"
INSTALL_AGE = ROOT / "scripts" / "common" / "install-age.sh"
ENCRYPT_LOG = ROOT / "scripts" / "common" / "encrypt-private-log.sh"
DECRYPT_LOG = ROOT / "scripts" / "common" / "decrypt-private-log.sh"
RECIPIENTS = ROOT / "config" / "ci-log-recipients.txt"

STAGE_EVIDENCE_PATH = "${{ runner.temp }}/stage-evidence/stage-evidence.json"
PRIVATE_LOG_PATH = "${{ runner.temp }}/encrypted-private-log/private-log.tar.gz.age"
RECIPIENT_LINE = re.compile(r"^(?:age1[02-9ac-hj-np-z]{58}|age1pq1[02-9ac-hj-np-z]{100,})$")

errors: list[str] = []

def require(condition: bool, message: str) -> None:
    if not condition:
        errors.append(message)

workflow_files = sorted(WORKFLOWS.glob("*.yml")) + sorted(WORKFLOWS.glob("*.yaml"))
workflow_text = {p: p.read_text(encoding="utf-8") for p in workflow_files}
workflow_data = {p.name: yaml.safe_load(text) or {} for p, text in workflow_text.items()}

def artifact_upload_steps(workflow: dict) -> list[dict]:
    steps = []
    for job in (workflow.get("jobs") or {}).values():
        steps.extend(
            step for step in job.get("steps", [])
            if isinstance(step, dict) and str(step.get("uses", "")).startswith("actions/upload-artifact@")
        )
    return steps

def artifact_policy_issues(workflows: dict[str, dict]) -> list[str]:
    issues = []
    for name, workflow in workflows.items():
        steps = artifact_upload_steps(workflow)
        if name != "private-ci.yml" and steps:
            issues.append(f"{name}: actions/upload-artifact 僅允許用於 private-ci.yml 的白名單 artifact")

    private_steps = artifact_upload_steps(workflows.get("private-ci.yml", {}))
    if len(private_steps) != 2:
        issues.append("private-ci.yml: 必須恰有兩個白名單 upload-artifact step（stage evidence 與 age 加密日誌）")
        return issues

    stage_steps = []
    log_steps = []
    for artifact in private_steps:
        fields = artifact.get("with") or {}
        name = fields.get("name")
        path = fields.get("path")
        if isinstance(path, str) and ("workspace" in path.lower() or any(char in path for char in "*?[]")):
            issues.append("private-ci.yml: artifact path 不得包含 workspace 路徑或萬用字元")
        if isinstance(name, str) and name.startswith("hub-stage-evidence-"):
            stage_steps.append(artifact)
        elif isinstance(name, str) and name.startswith("hub-private-log-"):
            log_steps.append(artifact)
        else:
            issues.append("private-ci.yml: artifact name 必須以 hub-stage-evidence- 或 hub-private-log- 開頭")

    if len(stage_steps) != 1:
        issues.append("private-ci.yml: 必須恰有一個 hub-stage-evidence- upload-artifact step")
    else:
        fields = stage_steps[0].get("with") or {}
        path = fields.get("path")
        if path != STAGE_EVIDENCE_PATH:
            issues.append("private-ci.yml: stage evidence artifact path 必須精確為 runner.temp 下的 stage-evidence.json")
        retention = fields.get("retention-days")
        if isinstance(retention, bool) or not isinstance(retention, int) or not 1 <= retention <= 30:
            issues.append("private-ci.yml: stage evidence artifact retention-days 必須是 1 至 30 的整數")

    if len(log_steps) != 1:
        issues.append("private-ci.yml: 必須恰有一個 hub-private-log- upload-artifact step")
    else:
        log_step = log_steps[0]
        fields = log_step.get("with") or {}
        path = fields.get("path")
        if path != PRIVATE_LOG_PATH or not isinstance(path, str) or not path.endswith(".age"):
            issues.append("private-ci.yml: encrypted private log artifact path 必須精確為 runner.temp 下的 .age 密文檔")
        retention = fields.get("retention-days")
        if isinstance(retention, bool) or not isinstance(retention, int) or not 1 <= retention <= 7:
            issues.append("private-ci.yml: encrypted private log artifact retention-days 必須是 1 至 7 的整數")
        step_if = log_step.get("if")
        if not isinstance(step_if, str) or "steps.publish.outputs.encrypted_log_ready == 'true'" not in step_if:
            issues.append("private-ci.yml: encrypted private log upload step 必須以 encrypted_log_ready == 'true' 作為 fail-closed 條件")
    return issues

def check_artifact_policy_self_test() -> None:
    def workflow(*steps: dict) -> dict:
        return {"jobs": {"ci": {"steps": list(steps)}}}

    valid_stage_step = {
        "uses": "actions/upload-artifact@" + "a" * 40,
        "with": {
            "name": "hub-stage-evidence-repo-01",
            "path": STAGE_EVIDENCE_PATH,
            "retention-days": 30,
        },
    }
    valid_log_step = {
        "if": "${{ always() && steps.publish.outcome == 'success' && steps.publish.outputs.encrypted_log_ready == 'true' }}",
        "uses": "actions/upload-artifact@" + "a" * 40,
        "with": {
            "name": "hub-private-log-repo-01-attempt-1",
            "path": PRIVATE_LOG_PATH,
            "retention-days": 7,
        },
    }
    valid = {"private-ci.yml": workflow(valid_stage_step, valid_log_step)}
    if artifact_policy_issues(valid):
        raise RuntimeError("security audit artifact policy self-check rejected its valid fixture")

    other_workflow = {**valid, "detect-private-changes.yml": workflow(valid_stage_step)}
    if not any("detect-private-changes.yml" in issue for issue in artifact_policy_issues(other_workflow)):
        raise RuntimeError("security audit artifact policy self-check accepted an upload in another workflow")

    single = {"private-ci.yml": workflow(valid_stage_step)}
    if not any("恰有兩個" in issue for issue in artifact_policy_issues(single)):
        raise RuntimeError("security audit artifact policy self-check accepted missing encrypted log upload step")

    extra = {"private-ci.yml": workflow(valid_stage_step, valid_log_step, valid_log_step)}
    if not any("恰有兩個" in issue for issue in artifact_policy_issues(extra)):
        raise RuntimeError("security audit artifact policy self-check accepted extra upload steps")

    duplicate_stage = {"private-ci.yml": workflow(valid_stage_step, valid_stage_step)}
    if not any("hub-private-log-" in issue for issue in artifact_policy_issues(duplicate_stage)):
        raise RuntimeError("security audit artifact policy self-check accepted duplicate stage upload steps")

    wrong_path_step = {**valid_stage_step, "with": {**valid_stage_step["with"], "path": "workspace/**"}}
    wrong_path = {"private-ci.yml": workflow(wrong_path_step, valid_log_step)}
    if not any("artifact path" in issue for issue in artifact_policy_issues(wrong_path)):
        raise RuntimeError("security audit artifact policy self-check accepted an unsafe stage path")

    plaintext_log_step = {
        **valid_log_step,
        "with": {**valid_log_step["with"], "path": "${{ runner.temp }}/encrypted-private-log/private-log.tar.gz"},
    }
    if not any(".age" in issue for issue in artifact_policy_issues({"private-ci.yml": workflow(valid_stage_step, plaintext_log_step)})):
        raise RuntimeError("security audit artifact policy self-check accepted a non-.age private log path")

    long_retention_step = {**valid_log_step, "with": {**valid_log_step["with"], "retention-days": 8}}
    if not any("1 至 7" in issue for issue in artifact_policy_issues({"private-ci.yml": workflow(valid_stage_step, long_retention_step)})):
        raise RuntimeError("security audit artifact policy self-check accepted retention > 7 for encrypted log")

    ungated_log_step = {k: v for k, v in valid_log_step.items() if k != "if"}
    if not any("fail-closed" in issue for issue in artifact_policy_issues({"private-ci.yml": workflow(valid_stage_step, ungated_log_step)})):
        raise RuntimeError("security audit artifact policy self-check accepted an ungated encrypted log upload")

check_artifact_policy_self_test()
for issue in artifact_policy_issues(workflow_data):
    require(False, issue)

for path, text in workflow_text.items():
    require("pull_request_target:" not in text, f"{path.name}: 禁止 pull_request_target")
    require("actions/cache" not in text, f"{path.name}: 禁止 source/workspace cache")
    require("persist-credentials: true" not in text, f"{path.name}: persist-credentials 不得為 true")

    for line in text.splitlines():
        stripped = line.strip()
        if not stripped.startswith("uses: actions/"):
            continue
        ref = stripped.split("@", 1)[1].split()[0] if "@" in stripped else ""
        require(
            len(ref) == 40 and all(ch in "0123456789abcdef" for ch in ref.lower()),
            f"{path.name}: GitHub Actions 必須固定到 immutable commit SHA"
        )

private_ci = PRIVATE_CI.read_text(encoding="utf-8")
detector = DETECTOR.read_text(encoding="utf-8")
run_ci = RUN_CI.read_text(encoding="utf-8")

require("permissions:\n  contents: read" in private_ci, "private-ci.yml 必須維持 contents: read")
require("actions: write" not in private_ci, "private-ci.yml 不得擁有 actions: write")
require("actions: write" in detector, "detector 必須明確宣告 actions: write 以 dispatch Public Hub workflow")

for path, text in workflow_text.items():
    if path != DETECTOR:
        require("actions: write" not in text, f"{path.name}: actions: write 只能存在 detector")

require("rm -rf workspace" in private_ci, "private-ci.yml 必須 cleanup private workspace")
require("private-ci-command-files" in private_ci, "private-ci.yml 必須 cleanup command-file isolation directory")
require("automation-hub-git-askpass.sh" in private_ci, "private-ci.yml 必須 cleanup temporary Git askpass")
require("encrypted-private-log" in private_ci, "private-ci.yml 必須 cleanup encrypted-private-log directory")
require("automation-hub-raw-logs" in private_ci, "private-ci.yml 必須 cleanup raw log directory")
require("age-bin" in private_ci, "private-ci.yml 必須 cleanup age-bin directory")
require("set -x" not in private_ci, "private-ci.yml 禁止 set -x")
require("set -x" not in detector, "detector 禁止 set -x")
require("set -x" not in run_ci, "run-ci.sh 禁止 set -x")
for script_path in (INSTALL_AGE, ENCRYPT_LOG, DECRYPT_LOG):
    if script_path.is_file():
        require("set -x" not in script_path.read_text(encoding="utf-8"), f"{script_path.name} 禁止 set -x")
if INSTALL_AGE.is_file():
    install_age_text = INSTALL_AGE.read_text(encoding="utf-8")
    require("apt-get" not in install_age_text, "install-age.sh 禁止使用 apt-get 安裝舊版 age")
    require("sha256sum" in install_age_text and "shasum" in install_age_text, "install-age.sh 必須進行 SHA-256 驗證")
require("GITHUB_STEP_SUMMARY" in private_ci and "GITHUB_OUTPUT" in private_ci and "GITHUB_ENV" in private_ci and "GITHUB_PATH" in private_ci,
        "private-ci.yml 必須保留 GitHub command-file isolation")

# Validate public recipients file contains only valid age public keys.
require(RECIPIENTS.is_file() and not RECIPIENTS.is_symlink(), "config/ci-log-recipients.txt 必須存在且為一般檔案")
if RECIPIENTS.is_file() and not RECIPIENTS.is_symlink():
    recipient_lines = [
        line.strip()
        for line in RECIPIENTS.read_text(encoding="utf-8").splitlines()
        if line.strip() and not line.strip().startswith("#")
    ]
    require(len(recipient_lines) >= 1, "config/ci-log-recipients.txt 必須至少包含一把 age 公鑰")
    for line in recipient_lines:
        require(bool(RECIPIENT_LINE.fullmatch(line)), "config/ci-log-recipients.txt 包含無效的收件者格式")

# Scan text files for common token or secret-key prefixes without embedding the literal prefix in source.
forbidden_prefixes = ["gh" + "p_", "github" + "_pat_", "AGE-SECRET-" + "KEY-"]
scan_suffixes = {".md", ".yml", ".yaml", ".sh", ".py", ".json", ".txt"}
for path in ROOT.rglob("*"):
    if not path.is_file() or path.suffix.lower() not in scan_suffixes:
        continue
    if ".git" in path.parts:
        continue
    text = path.read_text(encoding="utf-8", errors="ignore")
    for prefix in forbidden_prefixes:
        require(prefix not in text, f"{path.relative_to(ROOT)}: 發現疑似敏感憑證或私鑰前綴")

if errors:
    print("Security audit: FAIL")
    for error in errors:
        print(f"- {error}")
    sys.exit(1)

print("Security audit: PASS")
print(f"- workflows checked: {len(workflow_files)}")
print("- private CI permission boundary: PASS")
print("- detector actions permission scope: PASS")
print("- allowlisted artifact policy (sanitized stage evidence + age ciphertext only) / cache prohibitions: PASS")
print("- age recipient public-key validation: PASS")
print("- command-file isolation / cleanup: PASS")
print("- common token & secret-key prefix scan: PASS")
print("- third-party GitHub Actions immutable SHA pinning: PASS")
