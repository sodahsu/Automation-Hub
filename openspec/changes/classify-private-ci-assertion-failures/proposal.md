# 提案：辨識 Private CI 的 assertion 失敗

## Why

Private CI 目前會把沒有 Hub 登記證據的非零退出歸為 `UNVERIFIED`／`INFRASTRUCTURE_ERROR`，即使測試已完成且只因資料或 assertion 不符而失敗，公開摘要也無法說明應修哪一項。run 49564826156 的 `candidate-contract` 與三次 repo-06 的 `metadata-normalizer` 都留下 `UNVERIFIED` stage evidence；直接採信 exit code 或自由文字會把依賴、環境錯誤與檢查失敗混在一起，也會跨越既有隱私邊界。

## What Changes

- 定義 Hub 驗證的單行 assertion 證據契約：固定前綴、版本及 stage 專屬白名單代碼；由 Hub 映射成固定繁中原因，不接收或公開任意文字。
- 只在 assertion 證據格式、stage、代碼和退出狀態皆有效，且沒有 Hub setup failure 時，將該 stage 記為 `FAIL`、總結果記為 `FAILED`，並在摘要列出 stage 與一行淨化原因。
- 工具／權限錯誤、timeout、signal、exit 124／125／126 以上、缺證據或無效／衝突證據仍維持 `UNVERIFIED`／`INFRASTRUCTURE_ERROR`；不以一般 exit 1–123 單獨判定 assertion failure。
- 保留 stage evidence v1 的欄位與 artifact 邊界，不寫入 assertion code、原因或原始 stdout/stderr；不調整 workflow 權限、secrets 或既有淨化範圍。
- 只改 Automation-Hub 並記錄目標 repo 後續契約需求，不修改 private repositories。

## Capabilities

### New Capabilities

無。

### Modified Capabilities

- `private-change-detection`：規定 assertion 證據、失敗歸類、公開摘要及私有輸出隔離。

## Impact

影響 `scripts/common/run-ci.sh`、`scripts/common/bridge-evidence.py`、相關離線測試、`SECURITY.md` 與 `private-change-detection` 規格。目標檢查需後續自行輸出符合 Hub 契約的證據行，否則其失敗仍為未驗證；本 change 不改其他 repo。
