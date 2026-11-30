## ADDED Requirements

### Requirement: Repo-04 strict 全量證據不得掩蓋未執行項目

系統 **MUST** 只有在 repo-04 的 canonical `ciEntrypoint` 對目標 exact SHA 實際執行，且全量契約所需工具、檢查及證據皆已驗證時，才將 strict stage 標為 PASS。fixture 只能證明其覆蓋的行為，不得聲稱真實主機狀態已通過；不適用或未執行項目 **MUST NOT** 計入 PASS 或自行視為等價。

#### Scenario: strict 缺少工具

- **WHEN** strict 所需工具缺失、無法執行或版本不符，即使程序回傳成功或 warning
- **THEN** strict stage **MUST NOT** 標為 PASS
- **AND** 該次執行 **MUST NOT** 產生 full baseline green 證據

#### Scenario: 不適用項目

- **WHEN** 本機狀態檢查在 Hub 上不適用或未執行
- **THEN** 系統 **MUST** 明確區分該狀態與 PASS
- **AND** 若無已確認的全量等價證據，**MUST NOT** 宣稱 full coverage 或 baseline green

#### Scenario: SHA 或 artifact 無法驗證

- **WHEN** checkout SHA、activity 與證據關聯不成立，或同 run attempt 的必要 stage artifact 缺失、過期或不合契約
- **THEN** 系統 **MUST** 視為 unverified，**MUST NOT** 宣稱 baseline green

### Requirement: Repo-04 strict 遷移維持安全證據

系統 **MUST** 在切換前先以相同 SHA 的 shadow strict 與既有 portable gate 觀察至少一輪，並維持公開輸出的既有 sanitized evidence 契約。

#### Scenario: shadow 尚未證明等價

- **WHEN** shadow 有失敗、未執行項目或等價性尚未確認
- **THEN** 系統 **MUST** 保留 portable gate 與 partial coverage，**MUST NOT** 因 shadow 成功而標記 full baseline

#### Scenario: strict 產生私有輸出

- **WHEN** strict 或其安裝、fixture、失敗路徑產生私有資料
- **THEN** public logs、annotations、summary 與 artifact **MUST NOT** 包含該資料
- **AND** 僅允許既有白名單 stage 名稱與狀態進入 sanitized evidence

#### Scenario: 回滾至 portable

- **WHEN** strict 切換後回滾
- **THEN** Hub **MUST** 恢復 portable 必要 stage，並協調消費端恢復 partial coverage
- **AND** 任一過渡期間缺少匹配證據 **MUST** 保持 unverified
