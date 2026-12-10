# 設計

## 已核對的現況與差異

- `private-ci.yml` 的 `private_ci` 使用 `continue-on-error`，`publish` 檢驗 runner 結果與 evidence 後，最後的 `Fail workflow when private CI failed` 對任何非 `PASSED` 都 exit 1；report 又要求 `FAILED` 搭配 `needs.ci.result == failure` 才寫 failure。因此僅移除最後一步會讓既有 failure 變成 error，必須同步調整 report。
- `run-ci.sh` 一般 `run_stage` 的非零結果是 `UNVERIFIED`，通常導致 `INFRASTRUCTURE_ERROR`／status `error`，不是一律已證實的產品失敗。repo-04 有經解析驗證的 preflight 失敗例外；repo-06 的 `vault-health` 非零本身沒有 assertion 證據。背景中的日誌可證明步驟非零，不能單獨證明 12 次皆為產品 CI 失敗；應以實際證據重新分類，不能為消紅燈假設歸因。
- 既有 artifact upload 明定 best-effort，失敗不改變 job conclusion；本提案所稱 evidence 寫入失敗是必要的本機產生、驗證或安全發布失敗，並不把既有可選 artifact 上傳升級為必須成功。

## 判別與證據

由可信 Hub adapter 收集並驗證固定格式、白名單 stage、結果與執行完成證據，與步驟 outcome、必要 stage、alias、run attempt 一致後才裁決。不得信任受測程式自行宣稱的通過；隔離 GitHub command files，status credential 不進受測 job。已登記的 assertion 來源包含 Hub 的 `run-ci.sh` 自身產生的契約 FAIL row（排除 Hub 環境類）及 Hub 自有 adapter 解析驗證的結構化欄位，例如 repo-04 preflight 非空 `failedStages`。自由文字、exit code 與 target 自報 summary 均不算 assertion。非零退出沒有登記 assertion 時維持 UNVERIFIED → INFRASTRUCTURE_ERROR。其他 adapter 必須先定義安全、可重現且能區分檢查失敗與啟動／環境失敗的證據契約，不能只憑非零退出碼。格式不合法、缺失、衝突或來源不明均不能升為產品 failure 或 success。

各 FAIL row 的分類依產生原因區分：

| Stage／情況 | 分類 |
| --- | --- |
| `package-json`、`package-lock` 缺少或不符合契約；`check:ci` 缺少 | 受測失敗 |
| `portable-ci-entrypoint` 的 registry entry 缺少或入口無效 | 受測失敗 |
| `relation-health` 契約違反 | 受測失敗 |
| `python-runtime` 版本不足 | Hub 失敗 |
| `portable-ci-entrypoint` 的目標 slug 無法取得 | Hub 失敗（row 為 UNVERIFIED） |
| 一般指令非零、套件安裝或其他環境失敗 | Hub 失敗／未驗證，不依 exit code 判為 assertion |

| 條件 | 驗證結果及 PR status | Bridge 結論 |
| --- | --- | --- |
| 必要檢查有可信 assertion failure，且 Hub 的發布、回報及清理成功 | `FAILED`／`failure` | 成功；summary 顯示固定分類與安全 stage |
| 必要檢查通過，必要 stage 均有 PASS | `PASSED`／`success` | 成功 |
| 缺必要檢查、無可驗證 assertion 或其他不確定結果 | `UNVERIFIED`／`error` | 保守維持失敗，直到能可信區分；不得視為產品 failure 或通過 |
| checkout、認證、dispatch、執行環境、必要 evidence 寫入／驗證／發布、狀態回寫或 cleanup 等 Hub 失敗 | `INFRASTRUCTURE_ERROR`／`error`（可回寫且仍持 claim 時） | 失敗 |

多種故障同時發生時 Hub 失敗優先，不能因有產品 failure 證據而掩蓋。report 以可信的 outcome 和明確 Hub 執行結果共同判定，而非把 CI job 的成功當成產品成功；report 自身失敗也須讓 run 失敗。取消或回寫不可用時不可假裝成功，保留可診斷的 pending/error 與既有復原程序。診斷分類本身只作診斷；上述 Hub 契約 FAIL row 與解析驗證的結構化 preflight assertion 是明確登記的證據來源。既有 v1 artifact 結構與安全規則不變。

## Non-Goals

另立變更 `hub-dispatch-reservation-terminal` 處理 dispatch reservation 終態；阻礙是 reservation 與 run 的可信關聯。

## 風險與回滾

錯誤歸因可能掩蓋 Hub 故障或製造假綠燈，故以白名單與負向測試 fail-closed；status API 最終一致性和取消可能留下 pending，需明確監控與人工復原。先在測試環境與合併後以各 alias 的 sanitized evidence 驗收，對照基準並觀察產品 failure、Hub failure 與 PR status。若回滾實作，恢復原有 Bridge 結論及 report 對 job 結論的映射，維持 claim 去重，不刪除證據或放寬權限。
