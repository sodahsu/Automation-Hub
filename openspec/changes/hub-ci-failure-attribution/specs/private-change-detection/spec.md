## ADDED Requirements

### Requirement: Bridge MUST 根據可信證據區分受測失敗與 Hub 故障

Bridge **MUST** 以可信 Hub adapter 驗證的結構化證據及執行狀態判定結果，並保留必要 stage 規則與既有公開診斷和安全限制。assertion 證據僅限 Hub 自有 adapter 從受測輸出解析並驗證的結構化欄位；repo-04 `bridge-evidence.py extract-preflight` 的非空 `failedStages` 是首個登記來源。自由文字、exit code 與 target 自報 summary **MUST NOT** 作為 assertion；其他 alias 無登記來源時 **MUST** 維持 UNVERIFIED → INFRASTRUCTURE_ERROR。

#### Scenario: 已證實受測檢查失敗

- **WHEN** 可信證據證實受測檢查 assertion 失敗，且 Hub 執行、必要證據發布、回報及清理均成功
- **THEN** sanitized summary **MUST** 記錄安全的失敗分類
- **AND** PR 模式的 `automation-hub/private-ci` **MUST** 為 `failure`
- **AND** Bridge run **MUST NOT** 僅因該受測失敗而失敗

#### Scenario: 證據不足或缺少必要檢查

- **WHEN** 非零結果沒有可信 assertion，或必要檢查缺失、證據不完整、無效或衝突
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

### Requirement: Dispatch reservation MUST 在可證明完成後轉為終態

Detector 與 Bridge **MUST** 保留 reservation 去重、唯一 owner 及 fail-closed 語意。只有在同一 SHA 的實際 CI 終態成功寫入並驗證，且可信地確認 reservation 與 run 關聯及完成權限後，才 **MAY** 將 `automation-hub/private-ci-dispatch` 寫為 `success`；其描述 **MUST** 表明不是 CI 結果。

#### Scenario: 結果回報與 reservation 完成

- **WHEN** 擁有者完成並驗證實際 CI status，且 reservation 關聯及權限均已驗證
- **THEN** 系統 **MUST** 將 dispatch context 設為 `success` 並驗證寫入
- **AND** 描述 **MUST** 為 `Dispatch completed; not a CI result`
- **AND** dispatch 終態 **MUST NOT** 代替 `automation-hub/private-ci` 的判定

#### Scenario: 無法證明關聯或回寫失敗

- **WHEN** reservation 關聯不明、出現競爭、dispatch 失敗、run 遭取消或終態寫入／驗證失敗
- **THEN** 系統 **MUST NOT** 假稱 reservation 完成或覆寫其他 owner
- **AND** 回寫失敗的 Bridge **MUST** 失敗；未完成狀態 **MUST NOT** 被視為 CI 通過
- **AND** 孤兒 reservation **MUST** 遵循既有人工復原規則

#### Scenario: 既有消費者相容

- **WHEN** reservation 仍為 pending
- **THEN** 既有描述 **MUST** 保持 `Dispatch reserved; not a CI result`，供舊版 Ai-agent 精確辨識
- **AND** 終態與實際 CI success、failure、error 的消費行為 **MUST** 分別驗證，包含 GitHub 原生 merge 狀態
