# Tasks

## 1. Assertion 證據驗證

- [x] 1.1 在 Hub evidence helper 加入固定前綴、stage/code 白名單、靜態繁中原因映射與 runner-temp 路徑驗證；測試合法行、自由文字、格式錯誤、重複行、錯誤 stage/code、超出退出碼範圍及路徑逃逸。
- [x] 1.2 更新 `run-ci.sh`，有效 assertion 將 stage 記為 FAIL 並寫入僅含固定欄位的暫存診斷；無證據、exit 124／125／126+ 和 signal 維持 UNVERIFIED；離線測試驗證結果及私有 sentinel 未進 stdout 或診斷。

## 2. Bridge 裁決與公開輸出

- [x] 2.1 更新 Bridge 重新驗證診斷與 FAIL row 一致性、Hub failure 優先及 sanitized summary 的 stage／固定原因；測試合法 assertion、無效／不一致證據與 Hub setup failure。
- [x] 2.2 測試 assertion artifact 僅含既有 stage evidence v1 欄位，且私有 sentinel／原始輸出／assertion code 不會出現在 summary、artifact、command output 或公開 annotation。

## 3. 加密原始日誌上傳與 Fail-Closed 機制

- [x] 3.1 建立 `config/ci-log-recipients.txt`（維護者後量子 `age1pq1...` 公鑰）與 `scripts/common/install-age.sh`（從官方 GitHub Release 下載 `age` v1.4.0 並以固定 SHA-256 驗證，禁用 `apt`）。
- [x] 3.2 建立 `scripts/common/encrypt-private-log.sh` 並更新 `scripts/common/run-ci.sh`，在清除前收集各 stage 原始 stdout/stderr 串流打包加密為單一 `.age` 密文，並於同一個 step 內清除所有明文。
- [x] 3.3 更新 `scripts/common/bridge-evidence.py` 與 `.github/workflows/private-ci.yml`，驗證密文標頭與狀態後才觸發獨立的 `hub-private-log-*`（`retention-days: 7`）upload step；任何失敗一律 fail closed、不改變 CI 判定並只在 summary 加註「加密日誌不可用」。
- [x] 3.4 建立本機解密腳本 `scripts/common/decrypt-private-log.sh <run-id>`，透過 `gh run download` 下載 `hub-private-log-*` 並以 `${HUB_CI_AGE_KEY:-$HOME/.config/ai-agent/hub-ci-age.key}` 解密到 repo 以外的暫存目錄。

## 4. 安全政策、稽核與整合驗證

- [x] 4.1 更新 `scripts/security/audit.py`（雙白名單 artifact 檢查、路徑與 retention 上限、fail-closed 條件、收件者格式檢查、私鑰前綴掃描）、`.github/workflows/security-audit.yml` 與 `SECURITY.md`（明文記載只允許上傳 age 密文邊界）。
- [x] 4.2 新增 `scripts/common/test-encrypted-private-log.sh`，涵蓋密文不含 sentinel 明文、公開輸出全部不含 sentinel、收件者缺失／格式錯誤／`age` 失敗時 fail closed 不上傳且不影響 PASS/FAIL、SHA-256 驗證失敗測試、PQ 測試金鑰解密還原及本機解密腳本隔離驗證。
- [x] 4.3 執行全部相關測試、`scripts/security/audit.py`、語法檢查、OpenSpec strict validation 與 `git diff --check`，記錄各指令結束碼。

## Workflow follow-up

- PR 合併後，由 repo-05 在 `check-candidates.py` 對確認的 reviewBy assertion 失敗輸出 `HUB_CI_ASSERTION_V1:CANDIDATE_REVIEW_BY_EXPIRED`；原始候選內容與數量不得輸出為 Hub 證據。
- PR 合併後，由 repo-06 的 metadata-normalizer 僅在完成 assertion 檢查且確定失敗時輸出 `HUB_CI_ASSERTION_V1:ASSERTION_FAILED`；若要公開更具體原因，先協調 Hub 增列固定 stage/code 映射。
- PR 合併後，逐一盤點其他 alias 的檢查 assertion 失敗契約；未完成 Hub 白名單映射前維持 UNVERIFIED。
- 2026-12-23 歸檔時的狀態：repo-05 已完成；repo-06 與其他 alias 的盤點屬後續開發，已記在 sodahsu/Ai-agent#1448。
