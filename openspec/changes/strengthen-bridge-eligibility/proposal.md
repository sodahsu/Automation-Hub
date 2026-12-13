# Proposal

## Why

Issue #34 要求橋接 CI 的綠燈必須代表「該 alias 的必要檢查都跑過」。#35、#43、#44 已補上 stage evidence、重複 claim 防護與 repo-06 PR 模式，剩下的缺口是：

- 一般 npm adapter 只驗證目標倉「有宣告」的 scripts。目標倉若只宣告 `lint`，只有 lint 通過就會得到 `PASSED`。
- `scripts/common/bridge-evidence.py` 目前只對 `repo-03`、`repo-04` 硬編必要 stage；`repo-01`、`repo-02`、`repo-05`、`repo-06` 沒有任何機制要求「必要 stage 必須出現且 PASS」。
- README 已寫「不能以單一 stage PASS 代替必要檢查」，但沒有任何規格或程式強制。

使用者 2026-11-29 選擇方案 (a)：在規格中為每個 alias 規定必要 stage 集合，缺少時 fail-closed（`UNVERIFIED`，不是 `PASSED`）。

## What Changes

- 在 `private-change-detection` 規格新增 requirement：每個 alias 都有必要 stage 集合；整輪要 `PASSED`，集合內的 stage 必須全部為 `PASS`。缺少、`SKIP`、`ADVISORY` 都不算滿足，結果為 `UNVERIFIED`（PR status `error`）。
- 必要 stage 集合只含 public-safe 的 stage 名稱，單一來源放在 `bridge-evidence.py`，不得出現 private repository 名稱。
- 必要集合為單一固定集合，不設「任一組」替代組合：repo-01、02 只要求 `check:ci`（使用者 2026-11-29 決定 D2，刪除 `lint`+`typecheck`+`test` 替代組合）。`build` 不列為必要（D3）。
- 導入採兩階段（D5）：warning 期（只在 summary 與 job output 標示「缺必要 stage」，結果不變）→ enforce 期（fail-closed）。本變更目前只交付 warning 期，enforce 期待 D1（repo-01、02 實際對應哪兩個倉）確認後才進行。
- 補測試：warning 期的負向測試（只有 lint、必要 stage 為 `SKIP`／`ADVISORY`、repo-05／06 缺 stage）斷言有 warning 且 outcome 不變，並有「全部通過時無 warning」；enforce 期再補 `UNVERIFIED` 斷言、同一 SHA 兩個並發 claim、取消後 pending 不被當成通過。
- 文件：README 回滾段把 `#34` 改為實際 PR 編號（#35、#43、#44），並說明必要 stage 規則與 warning 期。

## Impact

- 預期 `PASSED` 可能變為 `UNVERIFIED` 的情境見 `design.md`「影響清單」。已盤點的本機資料顯示，目前宣告的 stage 與草案集合一致，預期沒有 alias 在導入當下改變結果；實際確認須靠變更前基準 evidence（task 1）。
- 不改變：workflow inputs、status context、permissions、evidence schema（`schemaVersion` 維持 1）、alias 對照（仍只在 runtime secret）。
- 風險：目標倉日後移除或改名必要 script 時，Hub 會轉為 `UNVERIFIED`；這是刻意行為，維護者須同步更新 Hub 的必要集合。
