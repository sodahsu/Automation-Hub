## ADDED Requirements

### Requirement: Bridge MUST 根據可信證據區分受測失敗與 Hub 故障

Bridge **MUST** 以可信 Hub adapter 驗證的結構化證據及執行狀態判定結果，並保留必要 stage 規則與既有公開診斷和安全限制。assertion 證據包含 Hub `run-ci.sh` 自身產生的契約 FAIL row（排除 Hub 環境失敗），及 Hub 自有 adapter 從受測輸出解析並驗證的結構化欄位，例如 repo-04 `bridge-evidence.py extract-preflight` 的非空 `failedStages`。自由文字、exit code 與 target 自報 summary **MUST NOT** 作為 assertion；沒有登記 assertion 時 **MUST** 維持 UNVERIFIED → INFRASTRUCTURE_ERROR。

#### Scenario: 已證實受測檢查失敗

- **WHEN** 可信證據證實受測檢查 assertion 失敗，且 Hub 執行、必要證據發布、回報及清理均成功
- **THEN** sanitized summary **MUST** 記錄安全的失敗分類
- **AND** PR 模式的 `automation-hub/private-ci` **MUST** 為 `failure`
- **AND** Bridge run **MUST NOT** 僅因該受測失敗而失敗

#### Scenario: 證據不足或缺少必要檢查

- **WHEN** 非零結果沒有可信 assertion，或必要檢查缺失但沒有已登記的契約 FAIL、證據不完整、無效或衝突
- **THEN** Bridge **MUST NOT** 將其視為成功或憑非零退出碼判為受測 failure
- **AND** 可回報時 **MUST** 寫入 `error`；未確定歸因期間 Bridge **MUST** fail closed

#### Scenario: Hub 失敗與受測失敗同時發生

- **WHEN** checkout、認證、執行環境、必要 evidence 寫入／驗證／發布、狀態回寫或清理失敗，即使另有受測失敗證據
- **THEN** Bridge **MUST** 失敗
- **AND** 若 report 可執行且仍持有 claim，PR status **MUST** 為 `error`
- **AND** 可選 sanitized artifact 上傳失敗仍遵循既有 best-effort 規則

#### Scenario: 全部必要檢查通過

- **WHEN** 所有必要檢查均有可信 PASS 證據且 Hub 步驟成功
- **THEN** Bridge **MUST** 成功，PR 模式 status **MUST** 為 `success`
- **AND** report **MUST NOT** 只依 CI job conclusion 推定受測結果
