# 工作項目

- [ ] 評估不可重播的可信憑證、可信協調者綁定等候選方案，證明 reservation 與 run 的關聯，排除手動 run 與競態冒領。
- [ ] 設計並實作單一 owner、終態回寫與讀後驗證，涵蓋重跑、延遲、取消、dispatch 失敗及孤兒 reservation 復原。
- [ ] Ai-agent 端跟進：排除 dispatch success 作為 CI 結果，避免真正 CI context 缺失時誤判 READY；驗證既有 pending、實際 CI failure/error 與 GitHub 原生 merge 狀態。
- [ ] 測試安全邊界及併發後，合併後觀察 reservation 終態與復原流程。
