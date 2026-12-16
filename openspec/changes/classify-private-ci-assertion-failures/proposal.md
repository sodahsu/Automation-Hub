# 提案：辨識 Private CI 的 assertion 失敗與加密原始日誌上傳

## Why

Private CI 目前會把沒有 Hub 登記證據的非零退出歸為 `UNVERIFIED`／`INFRASTRUCTURE_ERROR`，即使測試已完成且只因資料或 assertion 不符而失敗，公開摘要也無法說明應修哪一項。run 49564826156 的 `candidate-contract` 與三次 repo-06 的 `metadata-normalizer` 都留下 `UNVERIFIED` stage evidence；直接採信 exit code 或自由文字會把依賴、環境錯誤與檢查失敗混在一起，也會跨越既有隱私邊界。

同時，單靠公開摘要的一行靜態白名單原因仍無法取代完整錯誤堆疊與細節。維護者需要能在不讓任何明文原始輸出出現在公開 log、summary、annotation 或 artifact 的前提下，取回完整原始輸出進行除錯。

## What Changes

- **第一層（公開白名單原因）**：
  - 定義 Hub 驗證的單行 assertion 證據契約：固定前綴、版本及 stage 專屬白名單代碼；由 Hub 映射成固定繁中原因，不接收或公開任意文字。
  - 只在 assertion 證據格式、stage、代碼和退出狀態皆有效，且沒有 Hub setup failure 時，將該 stage 記為 `FAIL`、總結果記為 `FAILED`，並在摘要列出 stage 與一行淨化原因。
  - 工具／權限錯誤、timeout、signal、exit 124／125／126 以上、缺證據或無效／衝突證據仍維持 `UNVERIFIED`／`INFRASTRUCTURE_ERROR`；不以一般 exit 1–123 單獨判定 assertion failure。
  - 保留 stage evidence v1 的欄位，不寫入 assertion code、原因或原始 stdout/stderr。
- **第二層（age 公鑰加密原始輸出上傳）**：
  - 在 `config/ci-log-recipients.txt` 放置維護者的後量子 age 公鑰（`age1pq1...`，公開資訊，非 secret）。
  - Runner 透過 `scripts/common/install-age.sh` 從官方 GitHub Release 下載指定版本 `age`（>= v1.4.0）並以固定 SHA-256 驗證後才使用，絕不用 `apt` 舊版。
  - `run-ci.sh` 收集每個 stage 在 runner temp 產生的原始 stdout/stderr，於清除前以 `scripts/common/encrypt-private-log.sh` 串流打包並用 `age -R` 加密為單一 `.age` 密文檔；明文於同一個 step 內立即清除，絕不落入可上傳路徑。
  - `bridge-evidence.py` 驗證密文檔存在且具備標準 `age-encryption.org/v1` 標頭後才開啟獨立的 `Upload encrypted private log` step（artifact 名稱以 `hub-private-log-` 開頭，`retention-days` <= 7）。
  - Fail closed：收件者檔缺失／格式錯誤、`age` 下載或驗證失敗、或加密／標頭驗證失敗時，刪除異常檔、不上傳任何內容，且不影響 CI PASS/FAIL 判定，只在 summary 加一行「加密日誌不可用」。
  - 同步更新 `scripts/security/audit.py` 的 artifact 白名單（允許 stage evidence 與 age 加密日誌兩項，且強制驗證路徑、retention 與 fail-closed 條件）與 `SECURITY.md`。
  - 新增維護者本機解密工具 `scripts/common/decrypt-private-log.sh <run-id>`，透過 `gh run download` 下載 `hub-private-log-*` 並以 `${HUB_CI_AGE_KEY:-$HOME/.config/ai-agent/hub-ci-age.key}` 解密到 repo 以外的暫存目錄。
- 只改 Automation-Hub 並記錄目標 repo 後續契約需求，不修改 private repositories，也不增加 workflow 權限或 secrets。

## Capabilities

### New Capabilities

無。

### Modified Capabilities

- `private-change-detection`：規定 assertion 證據、失敗歸類、公開摘要、私有輸出隔離，以及 age 加密原始日誌上傳與本機解密邊界。

## Impact

影響 `config/ci-log-recipients.txt`、`scripts/common/install-age.sh`、`scripts/common/encrypt-private-log.sh`、`scripts/common/decrypt-private-log.sh`、`scripts/common/run-ci.sh`、`scripts/common/bridge-evidence.py`、`.github/workflows/private-ci.yml`、`.github/workflows/security-audit.yml`、`scripts/security/audit.py`、相關離線測試、`SECURITY.md` 與 `private-change-detection` 規格。目標檢查需後續自行輸出符合 Hub 契約的證據行，否則第一層分類仍為未驗證；第二層加密日誌對所有已執行的 stage 立即生效。本 change 不改其他 repo。
