> 註：本 change 的 spec delta 已在 2026-12-13 隨 Hub PR #67 同步進 `openspec/specs/private-change-detection/spec.md`，程式也已 enforce。6.1–6.3 完成後歸檔時，改用 `openspec archive strengthen-bridge-eligibility --skip-specs --yes`，避免重複套用。

# Tasks: strengthen-bridge-eligibility

## 1. 基準與盤點（改動前）

- [x] 1.1 對六個 alias 各取一份變更前的 sanitized stage evidence（`hub-stage-evidence-<alias>-attempt-<n>`），記錄 stage 名稱與狀態，作為影響清單的事實依據。
- [x] 1.2 D1 已於 2026-11-30 runtime 確認，repo-01／02 皆宣告 `check:ci`。
- [x] 1.3 依 1.1／1.2 更新 `design.md` 的影響清單；若有 alias 會變 `UNVERIFIED`，先與使用者決定修目標倉或調整集合。

## 2. Warning 期實作

- [x] 2.1 在 `bridge-evidence.py` 新增必要集合（單一集合，無替代組合）與缺口計算，單一來源。
- [x] 2.2 缺口只寫進 job summary 與 job output（stage 名稱與計數），`ci_outcome`、commit status、exit code 不變。
- [x] 2.3 測試：集合內名稱皆在 `STAGES` 白名單；only-lint、必要 stage 為 `SKIP`／`ADVISORY`、repo-05／06 缺 stage 皆有 warning 且 outcome 不變；完整時無 warning。

## 3. Enforce 期實作（D1 確認後才進行）

- [x] 3.1 缺口使 `PASSED` 降為 `UNVERIFIED`；`FAILED`／`INFRASTRUCTURE_ERROR` 判定不變。
- [x] 3.2 負向測試：只有 `lint` PASS 為 `UNVERIFIED`；`check:ci` 為 `SKIP` 或 `ADVISORY` 為 `UNVERIFIED`；repo-05／06 缺任一必要 stage 為 `UNVERIFIED`。
- [x] 3.3 正向測試：各 alias 的完整必要集合為 `PASSED`；repo-06 的 `claim-harvest`／`source-backlog` 為 `SKIP`、`stale-fact-audit` 為 `ADVISORY` 仍可 `PASSED`。
- [x] 3.4 確認 `run-ci.sh` 的 exit code 與既有輸出不變，`test-run-ci-portable.sh`、`test-stage-evidence.sh`、`test-bridge-evidence.sh` 皆通過。

## 4. 並發與取消測試

- [x] 4.1 補「同一 sha 兩個並發 claim」測試：只有一個取得 claim，另一個不執行目標、不改寫 status。
- [x] 4.2 補取消情境測試：report 被取消時 pending 留存，且不被任何路徑當成通過；較新 attempt 可重新取得 claim。

## 5. 文件

- [x] 5.1 README 回滾段：把「revert #34 的橋接變更」改為實際 PR 編號（#35、#43、#44）。
- [x] 5.2 README 補必要 stage 規則與 warning／enforce 兩階段說明（warning 期說明已補，enforce 期待 D1 後更新），並與「SKIP 不等於已驗證」表格一致。
- [x] 5.3 `SECURITY.md` 確認無需變更；若必要集合需出現在文件，只寫 stage 名稱，不寫 private repository 名稱。
- [x] 5.4 跑 `scripts/security` 稽核與 `openspec validate --all --strict`，記錄結果。

## 6. 使用者端線上驗證（merge 後，需使用者執行）

- [ ] 6.1 repo-06 PR 模式：以實際 PR head SHA dispatch，確認 pending 與最終 status 寫回同一 SHA。
- [ ] 6.2 取消後 pending 不被當成通過：中途取消 report，確認 status 停在 pending，且分支保護或人工檢查不放行。
- [ ] 6.3 重複 dispatch：對同一 alias／SHA 連續 dispatch 兩次，確認第二次不執行目標、不改寫 status。
- [x] 6.4 Warning 期至少一輪六倉 regression 與一個 detector 週期，記錄 summary 中缺口計數皆為 0，再進 enforce 期。
- [x] 6.5 Enforce 後六倉 regression 的必要 stage 全部 PASS；與 1.1 的六 alias stage/status 基準相同（並與 #48 合併後 run 相同，見 `evidence/enforce-46575187910/verification-2026-12-01.md`）。

## 7. 審查與歸檔

- [x] 7.1 由使用者批准的獨立 review（機器證據＋使用者批准；不自動派審查代理）；審查結論與限制見 `evidence/independent-review-7-1.md`。
- [ ] 7.2 在 6 的線上驗證與 7.1 完成前，本 change 保持 active，不歸檔、不把沒有證據的項目勾成完成。

## 驗證紀錄（2026-11-30）

- 六倉 regression 第二次 attempt：六個必要集合皆 PASS；detector 週期成功，後續 repo-04 evidence 必要集合亦 PASS。
- `bash scripts/common/test-run-ci-portable.sh`：exit 0。
- `bash scripts/common/test-stage-evidence.sh`：exit 2；本機預設 Python 為 3.9，測試 mock 被較新版實際 Python 取代。
- `PYTHON_BIN=python3 bash scripts/common/test-stage-evidence.sh`（PATH 優先使用 Python 3.13）：exit 0。
- `bash scripts/common/test-bridge-evidence.sh`：exit 0。
- `python3 scripts/security/audit.py`：exit 0。
- `openspec validate --all --strict`：exit 0。
- 並發測試以本機鎖模擬 workflow concurrency，實際服務端行為留待 6.2／6.3 線上驗證。
