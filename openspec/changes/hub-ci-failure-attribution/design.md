# 設計

## 已核對的現況與差異

- `private-ci.yml` 的 `private_ci` 使用 `continue-on-error`，`publish` 檢驗 runner 結果與 evidence 後，最後的 `Fail workflow when private CI failed` 對任何非 `PASSED` 都 exit 1；report 又要求 `FAILED` 搭配 `needs.ci.result == failure` 才寫 failure。因此僅移除最後一步會讓既有 failure 變成 error，必須同步調整 report。
- `run-ci.sh` 一般 `run_stage` 的非零結果是 `UNVERIFIED`，通常導致 `INFRASTRUCTURE_ERROR`／status `error`，不是一律已證實的產品失敗。repo-04 有經解析驗證的 preflight 失敗例外；repo-06 的 `vault-health` 非零本身沒有 assertion 證據。背景中的日誌可證明步驟非零，不能單獨證明 12 次皆為產品 CI 失敗；應以實際證據重新分類，不能為消紅燈假設歸因。
- Detector 在派工前建立 `pending` reservation，驗證唯一 ID 後 dispatch；現有程式未見將此 context 更新成終態。Ai-agent 的 `scripts/orca/pr-merge-ready.sh` 僅跳過 context、`pending` 和描述 `Dispatch reserved; not a CI result` 三者完全相符的狀態，並非跳過所有 dispatch 狀態；它是外部消費者，不能替代 GitHub 原生合併判斷。
- 既有 artifact upload 明定 best-effort，失敗不改變 job conclusion；本提案所稱 evidence 寫入失敗是必要的本機產生、驗證或安全發布失敗，並不把既有可選 artifact 上傳升級為必須成功。

## 判別與證據

由可信 Hub adapter 收集並驗證固定格式、白名單 stage、結果與執行完成證據，與步驟 outcome、必要 stage、alias、run attempt 一致後才裁決。不得信任受測程式自行宣稱的通過；隔離 GitHub command files，status credential 不進受測 job。assertion 證據僅限 Hub 自有 adapter（例如 `bridge-evidence.py extract-preflight`）從受測輸出解析並驗證的結構化欄位；repo-04 preflight 非空 `failedStages` 是首個登記來源。自由文字、exit code 與 target 自報 summary 均不算 assertion。其他 alias 沒有登記來源時維持 UNVERIFIED → INFRASTRUCTURE_ERROR。其他 adapter 必須先定義安全、可重現且能區分檢查失敗與啟動／環境失敗的證據契約，不能只憑非零退出碼。格式不合法、缺失、衝突或來源不明均不能升為產品 failure 或 success。

| 條件 | 驗證結果及 PR status | Bridge 結論 |
| --- | --- | --- |
| 必要檢查有可信 assertion failure，且 Hub 的發布、回報及清理成功 | `FAILED`／`failure` | 成功；summary 顯示固定分類與安全 stage |
| 必要檢查通過，必要 stage 均有 PASS | `PASSED`／`success` | 成功 |
| 缺必要檢查、無可驗證 assertion 或其他不確定結果 | `UNVERIFIED`／`error` | 保守維持失敗，直到能可信區分；不得視為產品 failure 或通過 |
| checkout、認證、dispatch、執行環境、必要 evidence 寫入／驗證／發布、狀態回寫或 cleanup 等 Hub 失敗 | `INFRASTRUCTURE_ERROR`／`error`（可回寫且仍持 claim 時） | 失敗 |

多種故障同時發生時 Hub 失敗優先，不能因有產品 failure 證據而掩蓋。report 以可信的 outcome 和明確 Hub 執行結果共同判定，而非把 CI job 的成功當成產品成功；report 自身失敗也須讓 run 失敗。取消或回寫不可用時不可假裝成功，保留可診斷的 pending/error 與既有復原程序。診斷分類本身只作診斷；上述 Hub adapter 解析並驗證的結構化 preflight assertion 是明確登記的證據來源。既有 v1 artifact 結構與安全規則不變。

## Reservation 狀態機與相容性

1. Detector 保持現有精確 alias／SHA、pending reservation、POST ID 確認、完整讀取及競爭時 fail-closed；dispatch 成功不等於 CI 完成。
2. Bridge 在同一 SHA 的 `automation-hub/private-ci` 終態成功寫入並驗證後，由可信、持有 status 專用 credential 的隔離 job，僅在能證明 reservation 與本 run 派工關聯及仍有權完成時，寫入同 context `success`，描述固定為 `Dispatch completed; not a CI result`。手動 run 或舊 reservation 的關聯不明時不得覆寫他人 reservation；實作需設計不洩漏私有資訊的關聯證據並測試重跑、競態及延遲可見性。
3. 寫入／驗證終態失敗時 Bridge 失敗並保留非成功狀態；dispatch 拒絕、claim 失敗、取消及原始 run 不可達時，不得宣稱完成，保留既有人工復原與可觀察告警。對既有孤兒 pending 不自動搶回；需依既有安全程序處理。

成功終態不再符合 Ai-agent 僅限 pending 的跳過條件，應按一般 success 處理；保留既有 pending 描述確保舊版仍可跳過過渡中的 reservation。必須以實際版本測試不同狀態和 GitHub mergeStateStatus；dispatch success 絕不取代真正 CI context，也不修改 branch protection。任何跨 repo 相容性變更另行處理。

## 風險與回滾

錯誤歸因可能掩蓋 Hub 故障或製造假綠燈，故以白名單與負向測試 fail-closed；status API 最終一致性和取消可能留下 pending，需明確監控與人工復原。先在測試環境與合併後以各 alias 的 sanitized evidence 驗收，對照基準並觀察產品 failure、Hub failure、reservation 與 PR status。若回滾實作，恢復原有 Bridge 結論及 report 對 job 結論的映射，維持 claim 去重；已寫出的終態不會自動撤銷，逐筆以安全程序處理未完成 reservation，不刪除證據或放寬權限。

Ai-agent 相容性：目前腳本會把 dispatch success 當一般 CI success 並設定 `has_ci_result=1`，如果真正 CI context 缺失，可能誤判 READY；實際 CI failure 或 error 存在時仍會阻擋。需由 Ai-agent 端修正，Hub 不繞過。
