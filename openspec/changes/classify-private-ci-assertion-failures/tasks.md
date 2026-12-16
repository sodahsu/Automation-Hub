# Tasks

## 1. Assertion 證據驗證

- [x] 1.1 在 Hub evidence helper 加入固定前綴、stage/code 白名單、靜態繁中原因映射與 runner-temp 路徑驗證；測試合法行、自由文字、格式錯誤、重複行、錯誤 stage/code、超出退出碼範圍及路徑逃逸。
- [x] 1.2 更新 `run-ci.sh`，有效 assertion 將 stage 記為 FAIL 並寫入僅含固定欄位的暫存診斷；無證據、exit 124／125／126+ 和 signal 維持 UNVERIFIED；離線測試驗證結果及私有 sentinel 未進 stdout 或診斷。

## 2. Bridge 裁決與公開輸出

- [x] 2.1 更新 Bridge 重新驗證診斷與 FAIL row 一致性、Hub failure 優先及 sanitized summary 的 stage／固定原因；測試合法 assertion、無效／不一致證據與 Hub setup failure。
- [x] 2.2 測試 assertion artifact 僅含既有 stage evidence v1 欄位，且私有 sentinel／原始輸出／assertion code 不會出現在 summary、artifact、command output 或公開 annotation。

## 3. 契約與整合驗證

- [x] 3.1 更新 `SECURITY.md` 說明證據行、白名單原因與輸出邊界，並記錄需目標 repo 配合；確認 workflow 權限、secrets、artifact 路徑與保留規則未變。
- [x] 3.2 執行相關 run-ci、Bridge、stage-evidence 與安全稽核測試，執行 OpenSpec strict validation 及 `git diff --check`，記錄各指令結束碼。

## Workflow follow-up

- PR 合併後，由 repo-05 在 `check-candidates.py` 對確認的 reviewBy assertion 失敗輸出 `HUB_CI_ASSERTION_V1:CANDIDATE_REVIEW_BY_EXPIRED`；原始候選內容與數量不得輸出為 Hub 證據。
- PR 合併後，由 repo-06 的 metadata-normalizer 僅在完成 assertion 檢查且確定失敗時輸出 `HUB_CI_ASSERTION_V1:ASSERTION_FAILED`；若要公開更具體原因，先協調 Hub 增列固定 stage/code 映射。
- PR 合併後，逐一盤點其他 alias 的檢查 assertion 失敗契約；未完成 Hub 白名單映射前維持 UNVERIFIED。
