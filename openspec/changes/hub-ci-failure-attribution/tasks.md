# 工作項目

## 實作

- [ ] 盤點各 adapter 可可信驗證的 assertion、未定義契約及現有結果基準；不以 exit code 單獨歸因。
- [ ] 定義並實作安全的結果證據契約、Hub 故障優先判定和 sanitized summary；保留必要 stage、診斷限制及 v1 artifact 契約。
- [ ] 同步調整 Bridge 與 report，使可信產品 failure 對應 failure status 且 Bridge 成功，Hub 故障仍失敗；涵蓋 default、PR 與 matrix。
- [ ] 設計 reservation 與 run 的可信關聯、終態回寫與讀後驗證，維持單一 owner、去重和既有人工復原。
- [ ] 更新操作、回滾與安全文件，確認獨立 status credential、read-only checkout、清理及私有資料隔離。

## 測試

- [ ] 驗證可信產品 failure、全部 PASS、缺必要 stage／入口、非零但沒有 assertion、無效／偽造／衝突 evidence、Hub checkout／認證／環境／必要 evidence 失敗，以及產品與 Hub 同時失敗。
- [ ] 驗證 report API 失敗、取消、cleanup 失敗、可選 artifact 上傳失敗；不得產生假成功或洩漏私有內容。
- [ ] 測試兩個 detector 並發、狀態延遲、競爭 claim、重跑 attempt、手動 run、孤兒 reservation、dispatch 拒絕與終態回寫失敗。
- [ ] 檢查舊版 Ai-agent 對 pending 的精確跳過，以及終態 success 與真正 CI failure/error 的行為；另驗證 GitHub 原生 merge 狀態。
- [ ] 執行相關離線測試、安全檢查與 OpenSpec strict validation，記錄結果。

- [ ] Ai-agent 端跟進：排除 dispatch success 作為 CI 結果，避免真正 CI context 缺失時誤判 READY。

## 合併後觀察

- [ ] 觀察至少一輪六 alias regression、detector 週期及可安全驗證的 PR 成功／受測失敗／Hub 失敗；記錄 sanitized evidence 和 run 結論，不洩漏私有識別資訊。
- [ ] 確認 reservation 終態、PR status、GitHub mergeStateStatus 與 Ai-agent 判斷一致；盤點遺留 pending 並依既有程序復原。
- [ ] 依觀察結果完成 review 或回滾，未完成的驗收不得勾選或歸檔。
