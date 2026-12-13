# 工作項目

## 實作與單元測試

- [x] 盤點 adapter 證據契約，實作可信 assertion、Hub 故障優先判定及 sanitized summary，保留必要 stage 與安全邊界。
- [x] 調整 Bridge 與 report，並以離線測試驗證產品 failure、證據不足、Hub 故障及非 owner attempt 的 SKIP。
- [x] 更新操作、回滾與安全文件，執行離線測試、ShellCheck 比對與 OpenSpec strict validation。

## 合併後觀察

- [x] 已移至 sodahsu/Ai-agent#1448 追蹤：觀察至少一輪六 alias regression、detector 週期及可安全驗證的 PR 成功／受測失敗／Hub 失敗；記錄 sanitized evidence 和 run 結論，不洩漏私有識別資訊。
- [x] 已移至 sodahsu/Ai-agent#1448 追蹤：依觀察結果完成 review 或回滾，未完成的驗收不得勾選或歸檔。
