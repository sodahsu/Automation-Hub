## ADDED Requirements

### Requirement: 沒有建立 job 的 bridge run MUST 僅在條件全部成立時人工復原

維護者 **MAY** 對同一 alias 與完整 PR head SHA 手動派工一次，但 **MUST** 先確認下列條件全部成立：

1. 該 SHA 沒有任何 `automation-hub/private-ci` status。
2. 最新的 `automation-hub/private-ci-dispatch` 是終態 `success`，且 `target_url` 指向的 bridge run 仍是 `queued`。
3. 該 run 建立已超過 15 分鐘，且 jobs `total_count` 為 0。

任一項不成立或無法查證，**MUST NOT** 以此情境派工。每個 SHA 依此情境 **MUST** 最多派工一次。終態 reservation 本身仍不構成授權；detector **MUST NOT** 因此自動重派或取代 reservation。

#### Scenario: 條件全部成立

- **WHEN** 完整的 status、run 與 jobs 查詢顯示三項條件全部成立
- **THEN** 維護者 **MAY** 依 README 手動派工一次

#### Scenario: 任一條件不成立或無法查證

- **WHEN** 任一條件不成立，或查詢失敗、資料不完整
- **THEN** 維護者 **MUST NOT** 以此情境派工

#### Scenario: 派工後仍沒有結果

- **WHEN** 已依此情境派工一次，該 SHA 仍沒有 `automation-hub/private-ci` status
- **THEN** 維護者 **MUST NOT** 依此情境再次派工
