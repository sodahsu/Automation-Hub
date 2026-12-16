# 提案：安全完成 dispatch reservation

## Why

`automation-hub/private-ci-dispatch` reservation 目前可能永久維持 pending，影響 PR 的合併狀態。需要在維持去重及單一 owner 的前提下，設計可驗證的終態與復原方式。

## What Changes

- 研究 reservation 與派工 run 的可信關聯、競態保護、終態回寫與讀後驗證；本提案不實作。
- 可重播的 reservation ID 作為 workflow input 無法排除手動 run 或並行競態冒領，不能單獨當成擁有權證據。候選方案包含不可重播的可信憑證或由可信協調者記錄並驗證 dispatch 與 run 的綁定；須評估平台能力、權限與失敗復原後選擇。
- 終態只代表 dispatch 完成，不代表實際 CI 結果。Ai-agent 的 `scripts/orca/pr-merge-ready.sh` 目前會把 dispatch success 當作 CI 結果，缺少真正 CI context 時可能誤判 READY；需另行修正並驗證 GitHub 原生合併狀態。

## Impact

可能影響 detector、Bridge status、GitHub merge 狀態與 Ai-agent 消費者；保留既有 pending 去重與人工復原，避免擴大私有倉庫權限。


## 2026-12-16 候選設計（待核准，非實作）

官方契約：https://docs.github.com/en/rest/actions/workflows?apiVersion=2026-03-10#create-a-workflow-dispatch-event
現行 detector 已使用 2026-03-10，但丟棄 dispatch response。官方文件列出 HTTP 200 與 workflow_run_id；實際 runtime 尚未驗證。

優先候選：由既有 detector 作為可信協調者，保留 API 回傳 run ID，驗證 run 屬於本 Hub、指定 workflow、受信任 ref 與 event；在 private exact-SHA status 歷史中持久化 reservation 與 run 的綁定，禁止在 public artifact 保存 private metadata。不得信任使用者輸入的 reservation ID 或 URL。只有 detector 擁有 reservation 終態寫入責任；bridge 不改寫 reservation。bridge 在 reservation 存在時須等待可信綁定並核對自身 run ID；無綁定、超時、不同 run 均不執行目標。保留無 reservation 的人工派工路徑，但需證明其與 detector claim 不競爭，否則 fail closed。跨 workflow 的原子性尚未證明，屬阻擋性設計問題。

狀態：pending 表示未確認派工；success 僅表示已確認可信 run 綁定，不代表 CI 通過。HTTP timeout、204、格式異常、讀後驗證失敗或 detector crash 保持 pending，不自動重送；人工復原須核對完整歷史及原 run，不能以時間相近推定所有權。既有 reservation 不自動改寫。CI 結果仍只由 automation-hub/private-ci 提供。

反面論證：
- API 成功但 response 遺失：不能保證 exactly-once，禁止自動重送。
- bridge 先於綁定啟動：有界等待，逾時 fail closed；須驗證原 run rerun 可復原。
- 手動 run 或重播 input：run ID 不符則拒絕；不得搶占。
- status API 無 compare-and-swap：須證明所有 writer 的序列化及舊 attempt 無法覆寫，未證明前不實作。
- dispatch success 但 CI pending/failure/missing：消費端及原生合併規則不得放行；現有消費端修正需重新驗證，不重複開發。
- 公開 Hub：不得新增私有名稱、SHA 或 mapping 的公開持久化；不擴大 PAT scope。

驗收計畫：以合成 fixture 覆蓋上述負例、成功綁定、取消、重跑、重複 dispatch、完整歷史分頁與 API 讀後驗證；再經使用者批准進行隔離 live 驗收。先完成 design/spec delta 與 strict validation，獨立審查後才核准實作。現階段 tasks 保持未勾選。
