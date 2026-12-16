#!/usr/bin/env bash
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
python3 - "$root" <<'PY'
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

import yaml

root = Path(sys.argv[1])
helper = root / 'scripts/common/bridge-evidence.py'
runner = root / 'scripts/common/run-ci.sh'
sha = 'a' * 40
run = 'https://example.invalid/actions/runs/123'
first = run + '/attempts/1'
second = run + '/attempts/2'
other = 'https://example.invalid/actions/runs/456/attempts/1'
marker = 'synthetic-secret-placeholder'

with tempfile.TemporaryDirectory() as directory:
    temp = Path(directory)
    gate_env = dict(os.environ, RUNNER_TEMP=str(temp))
    status = temp / 'status-lookup.Abc123'

    def gate(phase, url, expected, previous=None, state='pending', response_sha=sha, count=None):
        entries = [] if previous is None else [dict(context='automation-hub/private-ci', target_url=previous, state=state)]
        status.write_text(json.dumps(dict(sha=response_sha, statuses=entries, total_count=len(entries) if count is None else count)))
        result = subprocess.run([sys.executable, str(helper), phase, str(status), sha, url],
                                env=gate_env, capture_output=True, text=True)
        if expected is None:
            assert result.returncode != 0 and not result.stdout, result
        else:
            assert result.returncode == 0 and result.stdout.strip() == str(expected).lower(), result

    gate('claim', first, True)
    gate('claim', first, False, first)
    gate('claim', other, False, first)
    gate('claim', other, False, first, 'error')
    gate('claim', second, True, first)
    gate('claim', second, True, run, 'failure')
    gate('claim', second, False, second)
    gate('claim', second, False, other)
    gate('claim', second, False)
    gate('claim', first, None, count=101)
    gate('claim', first, None, response_sha='b' * 40)
    gate('report', first, False, second)
    gate('report', second, True, second)
    gate('report', second, False, second, 'success')
    gate('report', second, False)

    # The workflow serializes identical alias/SHA runs before either can claim.
    workflow = yaml.safe_load((root / '.github/workflows/private-ci.yml').read_text())
    concurrency = workflow['concurrency']
    assert 'private-ci-pr-{0}-{1}' in concurrency['group']
    assert 'inputs.target, inputs.sha' in concurrency['group']
    assert concurrency['cancel-in-progress'] is False
    assert "needs.resolve.outputs.claimed_attempt == format('{0}', github.run_attempt)" in workflow['jobs']['ci']['if']
    assert "needs.resolve.outputs.claimed_attempt == format('{0}', github.run_attempt)" in workflow['jobs']['report']['if']

    # Execute the actual report guard for a non-owner and verify it stops before writing a status.
    report_step = next(step for step in workflow['jobs']['report']['steps']
                       if step.get('name') == 'Write final commit status')
    report_script = report_step['run']
    start = report_script.index('if [[ "${owns_claim}" != "true" ]]; then')
    end = report_script.index('\nfi', start) + len('\nfi')
    guard = report_script[start:end]
    guard_summary = temp / 'non-owner-summary'
    guard_result = subprocess.run(['bash', '-c', guard + '\necho unexpected-status-write'],
                                  env=dict(os.environ, owns_claim='false', GITHUB_STEP_SUMMARY=str(guard_summary)),
                                  capture_output=True, text=True)
    assert guard_result.returncode == 0 and not guard_result.stdout, guard_result
    assert 'SKIP — this attempt does not own a pending status.' in guard_summary.read_text()

    # Exercise simultaneous contenders under the workflow's serialization contract.
    import concurrent.futures
    import threading
    lock, barrier = threading.Lock(), threading.Barrier(2)
    shared = temp / 'status-lookup.Def456'
    shared.write_text(json.dumps(dict(sha=sha, statuses=[], total_count=0)))
    executions, writes = [], []
    def contender(url):
        barrier.wait()
        with lock:
            claim = subprocess.check_output([sys.executable, str(helper), 'claim', str(shared), sha, url],
                                            env=gate_env, text=True).strip()
            if claim == 'true':
                writes.append(url)
                shared.write_text(json.dumps(dict(sha=sha, statuses=[dict(context='automation-hub/private-ci', target_url=url, state='pending')], total_count=1)))
                executions.append(url)
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        list(pool.map(contender, [first, other]))
    assert len(executions) == len(writes) == 1 and executions == writes
    pending_url = executions[0]
    # Cancellation leaves pending; it cannot report success or be claimed by another run.
    result = subprocess.check_output([sys.executable, str(helper), 'report', str(shared), sha, other if pending_url == first else first],
                                     env=gate_env, text=True).strip()
    assert result == 'false' and json.loads(shared.read_text())['statuses'][0]['state'] == 'pending'
    retry_url = pending_url.rsplit('/attempts/', 1)[0] + '/attempts/2'
    assert subprocess.check_output([sys.executable, str(helper), 'claim', str(shared), sha, retry_url],
                                   env=gate_env, text=True).strip() == 'true'

    source = temp / 'fixture'
    source.mkdir()
    binaries = temp / 'bin'
    binaries.mkdir()
    npm = binaries / 'npm'
    npm.write_text(f'#!/bin/bash\necho {marker}\nif [[ "$1" == ci ]]; then exit "${{INSTALL_RC:-0}}"; fi\nexit "${{CHECK_RC:-0}}"\n')
    npm.chmod(0o700)
    summary = temp / 'summary'
    output = temp / 'output'
    stage_evidence = temp / 'stage-evidence' / 'stage-evidence.json'
    outcome = temp / 'outcome'
    env = dict(os.environ, PATH=f'{binaries}:{os.environ["PATH"]}', RUNNER_TEMP=str(temp),
               GITHUB_STEP_SUMMARY=str(summary), GITHUB_OUTPUT=str(output), GITHUB_RUN_ID='123',
               GITHUB_RUN_ATTEMPT='2', RUN_MODE='pr', TARGET_ALIAS='repo-03', INPUT_SHA=sha)

    def publish(expected, runner_result):
        summary.write_text('')
        output.write_text('')
        subprocess.run([sys.executable, str(helper), 'publish', str(stage_evidence)],
                       env=dict(env, RUNNER_OUTCOME=runner_result), check=True)
        text = summary.read_text()
        assert f'repo-03: {expected}' in text and 'Run 123, attempt 2 · exact PR head' in text, text
        assert f'ci_outcome={expected}\n' in output.read_text(), output.read_text()
        assert sha not in text and marker not in text

    def run_case(expected, exit_code, published=None, **overrides):
        result = subprocess.run(['bash', str(runner), str(source), str(temp / 'raw-summary'),
                                 'repo-03', str(stage_evidence), str(outcome)],
                                env=dict(env, **overrides), capture_output=True, text=True)
        assert result.returncode == exit_code and marker not in result.stdout + result.stderr, result
        assert outcome.read_text().strip() == expected, outcome.read_text()
        publish(published or expected, expected)

    run_case('FAILED', 2)
    (source / 'package.json').write_text('{"scripts":{}}')
    (source / 'package-lock.json').write_text('{}')
    run_case('FAILED', 2)
    (source / 'package.json').write_text('{"scripts":{"check:ci":"true"}}')
    run_case('PASSED', 0)
    run_case('INFRASTRUCTURE_ERROR', 1, CHECK_RC='1')
    run_case('INFRASTRUCTURE_ERROR', 7, CHECK_RC='7')
    run_case('INFRASTRUCTURE_ERROR', 7, INSTALL_RC='7')
    run_case('INFRASTRUCTURE_ERROR', 127, CHECK_RC='127')
    publish('INFRASTRUCTURE_ERROR', 'FAILED')
    stages = [dict(name=name, status='PASS') for name in ('package-json', 'package-lock', 'install', 'check:ci')]
    stage_evidence.write_text(json.dumps(dict(schemaVersion=1, target='repo-03',
                                               stages=stages + [dict(name='lint', status='UNVERIFIED')])))
    publish('INFRASTRUCTURE_ERROR', 'PASSED')
    stage_evidence.write_text(json.dumps(dict(schemaVersion=1, target='repo-03',
                                               stages=[dict(name=marker, status='PASS')])))
    publish('INFRASTRUCTURE_ERROR', 'PASSED')
    assert not stage_evidence.exists()
    publish('INFRASTRUCTURE_ERROR', 'PASSED')
    stage_evidence.write_text(json.dumps(dict(schemaVersion=1, target='repo-03',
                                               stages=[dict(name='install', status='PASS')])))
    publish('INFRASTRUCTURE_ERROR', 'PASSED')
    stage_evidence.write_text(json.dumps(dict(schemaVersion=1, target='repo-03',
                                               stages=[dict(name='lint', status='PASS')])))
    publish('UNVERIFIED', 'PASSED')

    diagnostic = temp / 'ci-diagnostic.json'
    def diagnostic_case(payload, expected, setup_failure='false'):
        stage_evidence.write_text(json.dumps(dict(schemaVersion=1, target='repo-03', stages=[dict(name='install', status='UNVERIFIED')])))
        summary.write_text('')
        output.write_text('')
        diagnostic.unlink(missing_ok=True)
        if payload is not None:
            diagnostic.write_text(payload)
        subprocess.run([sys.executable, str(helper), 'publish', str(stage_evidence)],
                       env=dict(env, RUNNER_OUTCOME='INFRASTRUCTURE_ERROR', DIAGNOSTIC_FILE=str(diagnostic), HUB_SETUP_FAILED=setup_failure), check=True)
        text = summary.read_text()
        assert (expected in text) if expected else ('Diagnosis:' not in text), text
        assert marker not in text and 'ci_outcome=INFRASTRUCTURE_ERROR' in output.read_text()
    valid = lambda cls, stage, code: json.dumps(dict(classification=cls, stage=stage, exitCode=code))
    diagnostic_case(valid('CLIENT_PREFLIGHT_NONZERO', 'portable-ci-entrypoint', 1), 'CLIENT_PREFLIGHT_NONZERO · portable-ci-entrypoint · exit 1')
    diagnostic_case(None, 'RUNNER_FAILURE', 'true')
    diagnostic_case(valid('UNDETERMINED', 'portable-ci-entrypoint', 127), 'UNDETERMINED')
    for payload in [None, '{', valid('CLIENT_PREFLIGHT_NONZERO', 'portable-ci-entrypoint', 256),
                    valid('CLIENT_PREFLIGHT_NONZERO', 'portable-ci-entrypoint', -1),
                    valid('CLIENT_PREFLIGHT_NONZERO', 'portable-ci-entrypoint', '1'),
                    valid('CLIENT_PREFLIGHT_NONZERO', '../path', 1),
                    valid('CLIENT_PREFLIGHT_NONZERO', 'portable-ci-entrypoint\n' + marker, 1),
                    valid(marker, 'portable-ci-entrypoint', 1)]:
        diagnostic_case(payload, None)

    # Preflight log input is fixed to RUNNER_TEMP/preflight.log and rejects path escapes.
    outside = temp.parent / (temp.name + '-preflight-outside.log')
    outside.write_text('[1/1] FAIL Outside 1s; running: none\n', encoding='utf-8')
    preflight = temp / 'automation-hub-portable-ci-entrypoint.log'
    preflight.write_text('[1/2] FAIL Inside 12.345678s; running: none\n'
                         '── Next stage ──\n', encoding='utf-8')
    def extract(path):
        result = subprocess.run([sys.executable, str(helper), 'extract-preflight', str(path)],
                                env=dict(os.environ, RUNNER_TEMP=str(temp)), capture_output=True,
                                text=True, check=True)
        return json.loads(result.stdout)
    empty = {'failedStages': [], 'counts': None}
    assert extract(preflight) == {'failedStages': ['Inside'], 'counts': None}
    preflight.write_text('[1/2] FAIL Inside 12.345678s; running: none\n'
                         'arbitrary following text\n', encoding='utf-8')
    assert extract(preflight) == empty
    assert extract(temp.parent / temp.name / '..' / outside.name) == empty
    assert extract(outside) == empty
    preflight.unlink()
    preflight.symlink_to(outside)
    assert extract(preflight) == empty
    outside.unlink()

    # A validated portable preflight failure is a test failure and is included only as safe labels/counts.
    repo04_evidence = temp / 'stage-evidence' / 'stage-evidence.json'
    repo04_evidence.write_text(json.dumps(dict(schemaVersion=1, target='repo-04', stages=[
        dict(name='install', status='PASS'), dict(name='portable-ci-entrypoint', status='UNVERIFIED')])) + '\n')
    diagnostic.write_text(json.dumps(dict(classification='CLIENT_PREFLIGHT_NONZERO', stage='portable-ci-entrypoint',
                                           exitCode=1, preflight=dict(failedStages=['package manager'],
                                                                      counts={'pass': 2, 'warn': 0, 'fail': 1, 'skip': 0}))))
    summary.write_text('')
    output.write_text('')
    subprocess.run([sys.executable, str(helper), 'publish', str(repo04_evidence)],
                   env=dict(env, TARGET_ALIAS='repo-04', RUNNER_OUTCOME='FAILED',
                            DIAGNOSTIC_FILE=str(diagnostic), HUB_SETUP_FAILED='false'), check=True)
    assert 'repo-04: FAILED' in summary.read_text(), summary.read_text()
    assert 'Portable preflight failed stages: package manager.' in summary.read_text()
    assert 'ci_outcome=FAILED\n' in output.read_text()
    assert 'preflight_failed_stages=package manager\n' in output.read_text()
    published = json.loads(repo04_evidence.read_text(encoding='utf-8'))
    assert published['portablePreflight'] == dict(failedStages=['package manager'],
                                                   counts={'pass': 2, 'warn': 0, 'fail': 1, 'skip': 0})
    assert marker not in summary.read_text() + repo04_evidence.read_text(encoding='utf-8')

    # A Hub failure or conflicting runner outcome must override the same assertion.
    for runner_outcome, setup_failed in [('FAILED', 'true'), ('INFRASTRUCTURE_ERROR', 'false')]:
        repo04_evidence.write_text(json.dumps(dict(schemaVersion=1, target='repo-04', stages=[
            dict(name='install', status='PASS'), dict(name='portable-ci-entrypoint', status='UNVERIFIED')])))
        summary.write_text('')
        output.write_text('')
        subprocess.run([sys.executable, str(helper), 'publish', str(repo04_evidence)],
                       env=dict(env, TARGET_ALIAS='repo-04', RUNNER_OUTCOME=runner_outcome,
                                DIAGNOSTIC_FILE=str(diagnostic), HUB_SETUP_FAILED=setup_failed), check=True)
        assert 'ci_outcome=INFRASTRUCTURE_ERROR' in output.read_text()
    # Explicit contract failures are product failures; mixed or Hub failures remain errors.
    def classify(rows, outcome='FAILED', setup='false', alias='repo-03'):
        stage_evidence.write_text(json.dumps(dict(schemaVersion=1, target=alias, stages=rows)))
        summary.write_text('')
        output.write_text('')
        subprocess.run([sys.executable, str(helper), 'publish', str(stage_evidence)],
                       env=dict(env, TARGET_ALIAS=alias, RUNNER_OUTCOME=outcome, HUB_SETUP_FAILED=setup), check=True)
        return dict(line.split('=', 1) for line in output.read_text().splitlines())['ci_outcome']
    contract = [dict(name='check:ci', status='FAIL')]
    assert classify(contract) == 'FAILED'
    assert classify(contract, setup='true') == 'INFRASTRUCTURE_ERROR'
    assert classify([dict(name='python-runtime', status='FAIL')], alias='repo-05') == 'INFRASTRUCTURE_ERROR'
    assert classify(contract + [dict(name='lint', status='UNVERIFIED')]) == 'INFRASTRUCTURE_ERROR'
    assert classify([dict(name='package-json', status='FAIL')]) == 'FAILED'
    assert classify([dict(name='package-lock', status='FAIL')]) == 'FAILED'
    assert classify([dict(name='relation-health', status='FAIL')], alias='repo-06') == 'FAILED'
    assert classify([dict(name='portable-ci-entrypoint', status='FAIL')], alias='repo-04') == 'FAILED'

    ci_steps = workflow['jobs']['ci']['steps']
    final_gate = next(step for step in ci_steps if step['name'] == 'Fail workflow on Hub or unverified failure')
    assert "ci_outcome != 'FAILED'" in final_gate['if']
    report_script = workflow['jobs']['report']['steps'][-1]['run']
    assert '"${CI_OUTCOME}" == "FAILED" && "${CI_RESULT}" == "success"' in report_script

    # Enforce phase: missing required stages downgrade passing evidence.
    source_text = helper.read_text()
    namespace = {}
    exec(compile(source_text[:source_text.index('def status_gate')], 'bridge-evidence', 'exec'), namespace)
    exec(compile(source_text[source_text.index('def runner_file'):source_text.index('def read_diagnostic')],
                 'bridge-evidence', 'exec'), namespace)
    from unittest.mock import patch

    runner_file = namespace['runner_file']
    with tempfile.TemporaryDirectory() as sibling, patch.dict(os.environ, RUNNER_TEMP=str(temp)):
        outside = Path(sibling) / status.name
        outside.write_text('{}')
        link = temp / 'status-lookup.Ghi789'
        link.symlink_to(outside)
        missing = temp / 'missing.json'
        assert runner_file(str(status)) == status.resolve()
        assert runner_file(str(missing), missing_ok=True) == temp.resolve() / missing.name
        invalid = [
            (outside, {}),
            (temp / '..' / temp.name / status.name, {}),
            (link, {}),
            (temp, {}),
            (missing, {}),
            (status, dict(expected=Path('ci-diagnostic.json'))),
        ]
        for path, options in invalid:
            try:
                runner_file(str(path), **options)
            except ValueError:
                pass
            else:
                raise AssertionError(f'Unexpectedly accepted {path}')

    assert all(names <= namespace['STAGES'] for names in namespace['REQUIRED'].values())
    assert set(namespace['REQUIRED']) == {f'repo-0{n}' for n in range(1, 7)}
    assert namespace['REQUIRED']['repo-01'] == namespace['REQUIRED']['repo-02'] == {'check:ci'}

    def warn_case(alias, stage_map, runner_result, expected):
        stage_evidence.write_text(json.dumps(dict(schemaVersion=1, target=alias,
                                                   stages=[dict(name=n, status=s) for n, s in stage_map.items()])))
        summary.write_text('')
        output.write_text('')
        subprocess.run([sys.executable, str(helper), 'publish', str(stage_evidence)],
                       env=dict(env, TARGET_ALIAS=alias, RUNNER_OUTCOME=runner_result), check=True)
        text, out = summary.read_text(), output.read_text()
        assert f'{alias}: {expected}' in text and f'ci_outcome={expected}\n' in out, (text, out)
        return text, out

    def expect_warning(alias, stage_map, expected, names):
        text, out = warn_case(alias, stage_map, expected, 'UNVERIFIED')
        assert f'Required stages missing: {len(names)} ({", ".join(sorted(names))})' in text, text
        assert f'required_missing_count={len(names)}\n' in out, out

    def expect_no_warning(alias, stage_map, runner_result='PASSED', expected='PASSED'):
        text, out = warn_case(alias, stage_map, runner_result, expected)
        assert 'Required stages missing' not in text and 'required_missing_count=0\n' in out, (text, out)

    required = namespace['REQUIRED']
    expect_warning('repo-01', dict(lint='PASS', typecheck='SKIP', test='SKIP'), 'PASSED', ['check:ci'])
    expect_warning('repo-02', dict(lint='PASS', test='PASS', typecheck='PASS'), 'PASSED', ['check:ci'])
    expect_warning('repo-01', {'check:ci': 'SKIP', 'lint': 'PASS'}, 'PASSED', ['check:ci'])
    expect_warning('repo-02', {'check:ci': 'ADVISORY', 'lint': 'PASS'}, 'PASSED', ['check:ci'])
    full05 = {name: 'PASS' for name in required['repo-05']}
    expect_warning('repo-05', {k: v for k, v in full05.items() if k != 'openspec-strict'}, 'PASSED', ['openspec-strict'])
    expect_warning('repo-05', dict(full05, **{'unit-tests': 'SKIP', 'architecture-doc': 'ADVISORY'}), 'PASSED',
                   ['architecture-doc', 'unit-tests'])
    full06 = {name: 'PASS' for name in required['repo-06']}
    expect_warning('repo-06', {k: v for k, v in full06.items() if k != 'vault-health'}, 'PASSED', ['vault-health'])
    expect_warning('repo-06', dict(full06, **{'memory-health': 'SKIP'}), 'PASSED', ['memory-health'])
    for alias, complete in [('repo-05', full05), ('repo-06', full06)]:
        for missing_name in complete:
            expect_warning(alias, {k: v for k, v in complete.items() if k != missing_name}, 'PASSED', [missing_name])
    # An UNVERIFIED run keeps its result and also shows the gap.
    text, out = warn_case('repo-01', dict(lint='SKIP'), 'UNVERIFIED', 'UNVERIFIED')
    assert 'Required stages missing: 1 (check:ci)' in text
    # Stage evidence stays untouched: no gap leaks into the evidence schema.
    assert set(json.loads(stage_evidence.read_text())) == {'schemaVersion', 'target', 'stages'}

    # No warning when every required stage passes (non-required stages do not matter).
    expect_no_warning('repo-01', {'check:ci': 'PASS', 'install': 'PASS', 'lint': 'SKIP'})
    expect_no_warning('repo-02', {'check:ci': 'PASS'})
    expect_no_warning('repo-03', {name: 'PASS' for name in required['repo-03']})
    expect_no_warning('repo-04', {name: 'PASS' for name in required['repo-04']})
    expect_no_warning('repo-05', full05)
    expect_no_warning('repo-06', dict(full06, **{'stale-fact-audit': 'ADVISORY', 'claim-harvest': 'SKIP',
                                                   'source-backlog': 'SKIP', 'python-deps': 'PASS'}))
    # FAILED and infrastructure results never gain a warning.
    expect_no_warning('repo-05', dict(full05, **{'unit-tests': 'FAIL'}), 'FAILED', 'INFRASTRUCTURE_ERROR')

    detector = yaml.safe_load((root / '.github/workflows/detect-private-changes.yml').read_text())
    detector_body = next(step['run'] for step in detector['jobs']['detect']['steps'] if step.get('name') == 'Detect private push activity')
    detector_script = 'set -Eeuo pipefail\naliases=(repo-01)\n' + detector_body[detector_body.index('pr_failures=0'):]
    mock_curl = binaries / 'curl'
    mock_curl.write_text('''#!/bin/bash
set -eu
while (( $# )); do
  case "$1" in
    --output) output="$2"; shift ;;
    --data) payload="$2"; shift ;;
    https://*) url="$1" ;;
  esac
  shift
done
case "$url" in
  */pulls\?*) printf '[{"draft":false,"head":{"sha":"%s","repo":{"full_name":"example/fixture"}}},{"draft":false,"head":{"sha":"%s","repo":{"full_name":"EXAMPLE/FIXTURE"}}},{"draft":false,"head":{"sha":"unexpected-fork-sha","repo":{"full_name":"example/fork"}}}]' "$FIXTURE_SHA" "$FIXTURE_SHA" > "$output" ;;
  */commits/"$FIXTURE_SHA"/status\?*)
    if [[ -f "$CLAIM" && "${STALE_COMBINED:-0}" == 0 ]]; then
      jq --slurpfile claim "$CLAIM" '.statuses += [$claim[-1]] | .total_count += 1' <<<"$FIXTURE_STATUS" > "$output"
    else
      printf '%s' "$FIXTURE_STATUS" > "$output"
    fi ;;
  */commits/"$FIXTURE_SHA"/statuses\?*)
    if [[ "${HIDE_CLAIM:-0}" == 0 ]]; then
      jq -s '.' "$CLAIM" > "$output"
    elif [[ "${HIDE_CLAIM:-0}" =~ ^[0-9]+$ ]]; then
      reads=0
      [[ -f "$CLAIM_READS" ]] && reads="$(cat "$CLAIM_READS")"
      ((reads += 1))
      printf '%s' "$reads" > "$CLAIM_READS"
      if (( reads > HIDE_CLAIM )); then jq -s '.' "$CLAIM" > "$output"; else printf '[]' > "$output"; fi
    else
      printf '[]' > "$output"
    fi
    if [[ "${INJECT_COMPETING:-0}" == 1 && -f "$CLAIM" ]]; then
      jq '. + [{id:999,context:"automation-hub/private-ci-dispatch",state:"pending",target_url:"https://example.invalid/other"}]' "$output" > "$output.tmp"
      mv "$output.tmp" "$output"
    fi ;;
  */statuses/"$FIXTURE_SHA")
    rm -f "$CLAIM_READS"
    printf '%s\\n' "$payload" >> "$CLAIM_WRITES"
    if [[ "${REJECT_CLAIM:-0}" == 1 ]]; then printf 403; exit 0; fi
    jq -c --argjson id "$(wc -l < "$CLAIM_WRITES")" '. + {id: $id}' <<<"$payload" > "$output"
    cat "$output" >> "$CLAIM"
    printf 201; exit 0 ;;
  */dispatches)
    [[ -f "$CLAIM" ]] || exit 98
    printf '%s\\n' "$payload" >> "$DISPATCHES"
    if [[ "${LOSE_DISPATCH_RESPONSE:-0}" == 1 ]]; then exit 28; fi
    printf 204; exit 0 ;;
  *) exit 99 ;;
esac
printf 200
''')
    mock_curl.chmod(0o700)
    dispatches = temp / 'dispatches'
    claim = temp / 'claim.json'
    claim_reads = temp / 'claim-reads'
    claim_writes = temp / 'claim-writes'
    detector_env = dict(env, PRIVATE_REPOS_JSON='{"repo-01":"example/fixture"}', PRIVATE_REPOS_READ_TOKEN='fixture',
                        STATUS_TOKEN='fixture', HUB_TOKEN='fixture', GITHUB_SERVER_URL='https://example.invalid',
                        GITHUB_REPOSITORY='example/hub', GITHUB_WORKSPACE=str(root), FIXTURE_SHA=sha, DISPATCHES=str(dispatches),
                        CLAIM=str(claim), CLAIM_WRITES=str(claim_writes), CLAIM_READS=str(claim_reads))

    def sweep(expected_rc, statuses=(), count=0, **overrides):
        fixture = json.dumps(dict(sha=sha, statuses=list(statuses), total_count=count))
        result = subprocess.run(['bash', '-c', detector_script], env=dict(detector_env, FIXTURE_STATUS=fixture, **overrides),
                                capture_output=True, text=True)
        assert result.returncode == expected_rc, result
        assert not any(value in summary.read_text() for value in (sha, 'example/fixture'))

    def assert_counts(claim_count, dispatch_count):
        assert len(claim_writes.read_text().splitlines() if claim_writes.exists() else []) == claim_count
        assert [json.loads(line) for line in (dispatches.read_text().splitlines() if dispatches.exists() else [])] == [
            dict(ref='main', inputs=dict(target='repo-01', sha=sha), return_run_details=True)] * dispatch_count

    sweep(0, [dict(context='automation-hub/private-ci')], 1)
    sweep(1, count=101)
    assert_counts(0, 0)
    sweep(1, REJECT_CLAIM='1')
    assert_counts(1, 0)
    sweep(0, HIDE_CLAIM='2')
    assert_counts(2, 1)
    claim.unlink()
    sweep(1, HIDE_CLAIM='99')
    sweep(0)
    assert_counts(3, 1)
    claim.unlink()
    sweep(1, INJECT_COMPETING='1')
    assert_counts(4, 1)
    claim.unlink()
    sweep(0)
    sweep(0)
    sweep(0, GITHUB_RUN_ID='124', GITHUB_RUN_ATTEMPT='1')
    assert_counts(5, 2)
    sweep(1, STALE_COMBINED='1')
    assert_counts(6, 2)
    claim.unlink()
    sweep(1, LOSE_DISPATCH_RESPONSE='1')
    sweep(0)
    assert_counts(7, 3)

    # repo-06 participates in the same PR enumeration and exact-SHA claim path.
    detector_script_06 = 'set -Eeuo pipefail\naliases=(repo-06)\n' + detector_body[detector_body.index('pr_failures=0'):]
    dispatches_06 = temp / 'dispatches-06'
    claim_06 = temp / 'claim-06.json'
    claim_writes_06 = temp / 'claim-writes-06'
    env_06 = dict(detector_env, PRIVATE_REPOS_JSON='{"repo-06":"example/fixture"}',
                  DISPATCHES=str(dispatches_06), CLAIM=str(claim_06), CLAIM_WRITES=str(claim_writes_06))
    result_06 = subprocess.run(['bash', '-c', detector_script_06],
                               env=dict(env_06, FIXTURE_STATUS=json.dumps(dict(sha=sha, statuses=[], total_count=0))),
                               capture_output=True, text=True)
    assert result_06.returncode == 0, result_06
    assert [json.loads(line) for line in dispatches_06.read_text().splitlines()] == [
        dict(ref='main', inputs=dict(target='repo-06', sha=sha), return_run_details=True)]
    assert not any(value in summary.read_text() for value in (sha, 'example/fixture'))

print('bridge evidence tests passed')
PY
