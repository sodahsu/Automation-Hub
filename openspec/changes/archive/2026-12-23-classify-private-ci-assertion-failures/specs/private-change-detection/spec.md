# Spec Delta

## MODIFIED Requirements

### Requirement: Private CI MUST publish sanitized stage evidence

Private CI **MUST** serialize the existing stage rows into a versioned JSON evidence file and publish that file as a run-scoped artifact. This behavior follows the cross-repository stage evidence contract.

#### Scenario: Stage evidence is published

- **WHEN** a target CI run reaches its summary publication steps
- **THEN** the CI script **MUST** write UTF-8 JSON from the same rows used by the Markdown summary
- **AND** the JSON **MUST** contain only `schemaVersion`, `target`, and `stages` at the top level
- **AND** each stage **MUST** contain only its name and enumerated status
- **AND** after validating the evidence, the workflow **MUST** attempt to upload one `stage-evidence.json` file as `hub-stage-evidence-<alias>-attempt-<run_attempt>` with `if-no-files-found: warn` and 30-day retention
- **AND** an upload failure **MUST NOT** change the CI job conclusion
- **AND** the security audit **MUST** allow only the two allowlisted artifacts in `private-ci.yml` (sanitized stage evidence and age-encrypted private log) and reject other workflows, additional artifact steps, or path changes

#### Scenario: Failure details and invalid stage names

- **WHEN** a stage status includes a parenthetical reason, or any stage name fails `^[A-Za-z0-9:_-]{1,64}$`
- **THEN** the JSON **MUST NOT** contain the parenthetical reason
- **AND** if a name is invalid, `stages` **MUST** be empty

#### Scenario: Evidence output is disabled

- **WHEN** the optional fourth `run-ci.sh` argument is empty
- **THEN** the script **MUST NOT** write an evidence file
- **AND** existing Markdown output and exit codes **MUST** remain unchanged

#### Scenario: Runtime 仍以 15 分鐘喚醒

- **WHEN** live detector runs 的喚醒本身仍約每 15 分鐘出現
- **THEN** migration status **MUST** 保持 pending
- **AND** 系統 **MUST NOT** 宣稱 5 分鐘 cadence 已在 runtime 生效

### Requirement: Bridge MUST 根據可信證據區分受測失敗與 Hub 故障

Bridge **MUST** 依 Hub 產生的契約 FAIL row、Hub adapter 驗證的 preflight 欄位，或符合 Hub 固定 assertion 證據契約的單行紀錄及執行狀態判定結果。自由文字、退出碼和 target 自報摘要 **MUST NOT** 單獨作為 assertion；沒有有效證據時 **MUST** 維持 UNVERIFIED／INFRASTRUCTURE_ERROR。

#### Scenario: 已證實受測檢查失敗

- **WHEN** 必要檢查輸出恰一行 `HUB_CI_ASSERTION_V1:<CODE>`，且該 stage/code 組合在 Hub 白名單、退出碼為 1 至 123、沒有 Hub setup failure
- **THEN** Bridge **MUST** 將該 stage 記為 `FAIL` 並分類為 `FAILED`
- **AND** sanitized summary **MUST** 顯示 stage 名稱與 Hub 對白名單代碼映射的一行固定繁中原因
- **AND** PR 模式的 `automation-hub/private-ci` **MUST** 為 `failure`
- **AND** Bridge run **MUST NOT** 僅因該受測失敗而失敗

#### Scenario: 證據不足或缺少必要檢查

- **WHEN** 非零結果沒有可信 assertion，必要檢查缺失且沒有已登記的契約 FAIL，或證據不完整、無效、重複或衝突
- **THEN** Bridge **MUST NOT** 將其視為成功或憑非零退出碼判為受測 failure
- **AND** 可回報時 **MUST** 寫入 `error`；未確定歸因期間 Bridge **MUST** fail closed

#### Scenario: Timeout、signal 或執行環境錯誤

- **WHEN** stage 因 timeout、signal、工具不存在、權限或其他執行環境問題失敗，或退出碼為 124、125 或至少 126
- **THEN** Bridge **MUST** 將該 stage 保持為 `UNVERIFIED`，且 **MUST NOT** 以 assertion 證據升格為 `FAILED`
- **AND** PR 模式 status **MUST** 為 `error`

#### Scenario: Hub 失敗與受測失敗同時發生

- **WHEN** checkout、認證、執行環境、必要 evidence 寫入／驗證／發布、狀態回寫或清理失敗，即使另有受測失敗證據
- **THEN** Hub 失敗 **MUST** 優先，Bridge **MUST** fail closed
- **AND** 可選 sanitized artifact 上傳失敗仍遵循既有 best-effort 規則

#### Scenario: 全部必要檢查通過

- **WHEN** 所有必要檢查均有可信 PASS 證據且 Hub 步驟成功
- **THEN** Bridge **MUST** 成功，PR 模式 status **MUST** 為 `success`
- **AND** report **MUST NOT** 只依 CI job conclusion 推定受測結果

### Requirement: Private CI 公開固定失敗診斷

Private CI 的公開 run 摘要 **MAY** 顯示固定失敗分類、白名單 stage 名稱、0 至 255 的整數 exit code，及有效 assertion 對應的 Hub 固定原因；診斷 **MUST NOT** 改變 CI 或 commit status 判定。原始輸出及 assertion code **MUST NOT** 公開，stage evidence **MUST** 保留既有 v1 與去敏 preflight 行為。

#### Scenario: 診斷安全發布

- **WHEN** CI 結論為 INFRASTRUCTURE_ERROR 且診斷證據有效，或 Bridge 驗證有效的 assertion 證據
- **THEN** 摘要 **MUST** 只顯示固定分類、驗證過的欄位與 Hub 固定原因
- **AND** 不得輸出原始 stdout、stderr、assertion code 或子檢查名稱
- **AND** artifact **MUST** 維持既有 v1 stage 欄位與去敏 preflight 行為，不得加入 assertion code 或原因

#### Scenario: 診斷無效

- **WHEN** 暫存診斷缺失、損壞或欄位不符合白名單
- **THEN** 摘要 **MUST NOT** 顯示該診斷資料
- **AND** 無效 assertion 證據 **MUST NOT** 將結果升格為 FAILED

## ADDED Requirements

### Requirement: Private CI MUST 僅以 age 公鑰加密上傳完整原始日誌

Private CI **MUST** 將各 stage 在 runner temp 產生的原始 stdout/stderr 打包，並以 repo 內公鑰檔（`config/ci-log-recipients.txt`）及官方 GitHub Release 下載且通過 SHA-256 驗證的 `age`（>= v1.4.0，支援 `age1pq1...` 後量子公鑰）串流加密為單一 `.age` 密文檔後，才透過獨立 upload step 上傳為 `hub-private-log-*` artifact（`retention-days` 不超過 7）。明文原始輸出 **MUST** 在同一個 step 內清除，且 **MUST NOT** 落到任何可上傳路徑或公開輸出。

#### Scenario: 正常加密並上傳密文 artifact

- **WHEN** 收件者公鑰檔有效、已驗證的 `age`（>= v1.4.0）可用，且 CI 執行產生 stage 原始輸出
- **THEN** runner **MUST** 在清除明文前將各 stage 原始輸出串流打包並用 `age -R` 加密為單一 `.age` 檔
- **AND** 所有明文 stage 日誌 **MUST** 在同一個 step 結束前清除
- **AND** Bridge **MUST** 驗證密文檔位於受控路徑且具備 `age-encryption.org/v1` 標頭，才允許獨立 upload step 上傳 `hub-private-log-*`（`retention-days <= 7`）
- **AND** 密文 artifact 與所有公開輸出（log、annotation、summary、job output、stage evidence）**MUST NOT** 包含私有原始輸出的明文
- **AND** 持有對應私鑰的測試或本機解密流程 **MUST** 能將密文解回完整原始輸出

#### Scenario: 收件者檔缺失、格式錯誤或 age 驗證／加密失敗時 fail closed

- **WHEN** 收件者檔不存在或格式錯誤、`age` 下載或 SHA-256 驗證失敗、版本低於 v1.4.0、加密失敗，或產出檔未通過 `age` 標頭驗證
- **THEN** 系統 **MUST** fail closed，刪除任何不完整或異常輸出檔，且 **MUST NOT** 上傳加密日誌 artifact
- **AND** CI 的 PASS／FAIL／UNVERIFIED／INFRASTRUCTURE_ERROR 判定與 commit status **MUST** 維持不變
- **AND** 公開 summary **MUST** 只加註一行「加密日誌不可用」

#### Scenario: 本機解密工具將明文隔離在 repo 之外

- **WHEN** 維護者執行本機解密工具（`scripts/common/decrypt-private-log.sh <run-id>`）下載 `hub-private-log-*` 並以 `${HUB_CI_AGE_KEY:-$HOME/.config/ai-agent/hub-ci-age.key}` 解密
- **THEN** 工具 **MUST** 只將解密後的明文寫入 repo 以外的暫存目錄並印出該路徑
- **AND** 工具 **MUST NOT** 將任何明文寫入 repository 工作目錄
