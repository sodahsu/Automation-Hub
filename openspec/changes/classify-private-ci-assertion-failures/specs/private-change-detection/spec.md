# Spec Delta

## MODIFIED Requirements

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
