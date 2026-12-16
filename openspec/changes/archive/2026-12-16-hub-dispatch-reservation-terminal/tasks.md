# 工作項目

## 評估（已有證據）

- [x] 評估不可重播的可信憑證、可信協調者綁定等候選方案，證明 reservation 與 run 的關聯，排除手動 run 與競態冒領。（`design.md` 第三節；結論：完整性由 bridge claim 保證，建議 A2 run ID 綁定，live 回應形狀仍 `NOT_RUN`）
- [x] 盤點現行 dispatch、run、status 流程與跨 workflow 序列化（concurrency、重跑、取消、延遲、手動 run）。（`design.md` 第一、二節，以 `detect-private-changes.yml`、`private-ci.yml`、`bridge-evidence.py` 行號為證）
- [x] 唯讀核對 Ai-agent 消費端現況：dispatch 標記不計入 CI 結果，`prHead: true` 的 repo 另需 Hub 狀態 success（#1541）。（`design.md` 第一節）
- [x] 列出 live 驗證步驟與 Unknown 清單。（`design.md` 第五、六節；本身尚未執行）

## 待核准後才做

- [x] 實機驗證 `design.md` 第五節 V1 至 V8（需使用者批准，僅用拋棄式 scratch repo 與 scratch token）。**本次不做：改為合併後觀察，實作 fail-closed**——204、無 run id、格式異常、run 核對不符、終態寫入或讀回失敗一律維持 pending 且不重送，live 回應形狀不如預期時安全退回現行行為。
  - 已於正式環境觀察（2026-12-16，見下方合併後觀察證據）：V1 的「帶 `return_run_details` 之 dispatch 回 200 並含可用 run id」部分。
  - 未驗證，維持 Unknown：V1 的 204 與舊 API 版本對照、V2 可見性延遲、V3 concurrency 取代、V4 重跑、V5 取消、V6 同秒排序、V7 原生合併、V8 公開面。實作 fail-closed，不阻擋歸檔，延後觀察。
- [x] 設計 spec delta 並移除 `.openspec.yaml` 的 `skip_specs`；補 `private-change-detection` 對 reservation 終態與 `workflow_run_id` 驗證的要求；`openspec validate hub-dispatch-reservation-terminal --type change --strict` 與 `validate --all --strict` 通過。
- [x] Ai-agent 端先行（另一個 repo，不在本 PR；本 PR 須等它先合併）：`pr-merge-ready.sh` 與 `delivery-advisory.sh` 認得終態 reservation（精確 context 與 description、state 為 pending 或 success 時略過；failure 與 error 不略過），含同秒排序、分頁、description 不符的負例測試。（已由 Ai-agent #1553 合併，`97b40a8b`）
- [x] Hub 實作：detector 保留 200 回應、核對 run、寫終態、讀後驗證；異常維持 pending 且不重送；離線 fixture 涵蓋 200、204、格式異常、run 核對不符、讀後驗證失敗、重複輪次。（`scripts/common/confirm-dispatch-terminal.sh`、`scripts/common/test-dispatch-terminal.sh`；detector 新增 checkout 與 `return_run_details`）
- [x] 更新 README 人工復原流程（以終態保存的 run URL 取代時間推測）。
- [x] 合併後觀察新 PR head 的 reservation 終態與復原流程。
  - 證據：Ai-agent PR #1554、head `70a664cece3bbdc243860b6722027076c0eae93a` 的 commit statuses。
    - 2026-12-16T15:02:39Z `automation-hub/private-ci-dispatch` pending「Dispatch reserved; not a CI result」
    - 2026-12-16T15:02:41Z `automation-hub/private-ci-dispatch` success「Dispatch confirmed; not a CI result」
    - 2026-12-16T15:05:58Z `automation-hub/private-ci` success「Public CI PASSED: PASS 5 / FAIL 0 / SKIP 0」
  - Ai-agent `pr-merge-gated.sh` 對該 SHA 輸出「SKIP：status automation-hub/private-ci-dispatch（Dispatch confirmed; not a CI result）」並判 READY，#1554 已合併（`35cbdd31`）。
  - 結論：run id 可用、核對與終態寫入及讀後驗證成功、消費端正確略過終態，`automation-hub/private-ci` 仍是唯一 CI 結果。人工復原流程未在此次觀察中實際走過。
