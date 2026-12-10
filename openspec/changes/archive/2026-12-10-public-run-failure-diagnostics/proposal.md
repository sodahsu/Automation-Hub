## 為什麼

兩次 INFRASTRUCTURE_ERROR 被統一標籤遮住，維護者需要知道是否已進入 portable preflight。

## 變更

公開 run 摘要只發布固定分類、既有白名單 stage 與數字 exit code；診斷不影響狀態判定，artifact 維持 v1。不公開原始輸出或子檢查名稱。

使用者同意：「我同意在 Hub 公開 run 摘要發布固定失敗分類、既有 stage 名稱及數字 exit code，保留 artifact v1 和原有狀態判定。」

## Capabilities

### New Capabilities

無。

### Modified Capabilities

- `private-change-detection`: 公開摘要的固定診斷資訊。

## 影響

私有 CI runner、摘要發布與測試；不改 artifact 或 commit status 契約。
