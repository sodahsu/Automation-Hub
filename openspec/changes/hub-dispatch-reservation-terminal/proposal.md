# 提案：安全完成 dispatch reservation

## Why

`automation-hub/private-ci-dispatch` reservation 目前可能永久維持 pending，影響 PR 的合併狀態。需要在維持去重及單一 owner 的前提下，設計可驗證的終態與復原方式。

## What Changes

- 研究 reservation 與派工 run 的可信關聯、競態保護、終態回寫與讀後驗證；本提案不實作。
- 可重播的 reservation ID 作為 workflow input 無法排除手動 run 或並行競態冒領，不能單獨當成擁有權證據。候選方案包含不可重播的可信憑證或由可信協調者記錄並驗證 dispatch 與 run 的綁定；須評估平台能力、權限與失敗復原後選擇。
- 終態只代表 dispatch 完成，不代表實際 CI 結果。Ai-agent 的 `scripts/orca/pr-merge-ready.sh` 目前會把 dispatch success 當作 CI 結果，缺少真正 CI context 時可能誤判 READY；需另行修正並驗證 GitHub 原生合併狀態。

## Impact

可能影響 detector、Bridge status、GitHub merge 狀態與 Ai-agent 消費者；保留既有 pending 去重與人工復原，避免擴大私有倉庫權限。
