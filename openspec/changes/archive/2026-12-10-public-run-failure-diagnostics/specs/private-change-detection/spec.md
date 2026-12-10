## ADDED Requirements

### Requirement: Private CI 公開固定失敗診斷

Private CI 的公開 run 摘要 MAY 顯示固定失敗分類、白名單 stage 名稱與 0 至 255 的整數 exit code；診斷 MUST NOT 改變 CI 或 commit status 判定。

#### Scenario: 診斷安全發布

- **WHEN** CI 結論為 INFRASTRUCTURE_ERROR 且診斷證據有效
- **THEN** 摘要 MUST 只顯示固定分類與驗證過的欄位
- **AND** 不得輸出原始 stdout、stderr 或子檢查名稱
- **AND** artifact MUST 維持既有 v1 結構，不包含診斷資訊

#### Scenario: 診斷無效

- **WHEN** 暫存診斷缺失、損壞或欄位不符合白名單
- **THEN** 摘要 MUST NOT 顯示該診斷資料
