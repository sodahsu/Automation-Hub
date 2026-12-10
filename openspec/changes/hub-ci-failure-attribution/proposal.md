# 提案：區分受測倉 CI 與 Hub 基礎設施失敗

## Why

協調者提供的 2026-12-08 起統計：Hub 15 次失敗中，12 次與 Bridge 受測倉 CI 非零退出有關，2 次是 detector HTTP 503。前者讓 Hub run 紅燈與產品驗證結果混在一起；PR 的 dispatch reservation 也持續 pending，使 GitHub 的 merge 狀態受影響。此統計為背景資訊，本提案未獨立重算。503 已由 `detector-history-retry` 處理，不納入本變更。

## What Changes

- 根據可信、可驗證的結構化證據區分受測檢查失敗、未驗證及 Hub 基礎設施失敗；確認的受測失敗寫入 PR 的 `automation-hub/private-ci` failure 與 sanitized summary，但不單獨使 Bridge run 失敗。
- 保持未驗證與基礎設施錯誤的 fail-closed；調整 report 對 job conclusion 的依賴，避免錯報成功。
- 受控地完成 `automation-hub/private-ci-dispatch` reservation，保留去重及競態防護，並明確標示終態只表示派工流程完成，並非 CI 結果。
- 保留精確 SHA、必要 stage、受限 credential、隔離、清理及公開輸出安全邊界。

## Impact

影響 Bridge、detector、結果證據與 PR status 的後續實作和測試；default branch／matrix run 也須按 alias 判別。這份 PR 只建立規格，不修改執行行為。既有已歸檔的公開診斷限制、`strengthen-bridge-eligibility` 的必要 stage 規則及 `repo-06-pr-ci` 的 exact-SHA sparse checkout 均須保留。Ai-agent merge-ready 與 GitHub 原生 merge 狀態須分別驗證；不擴大 private repository 讀寫權限。
