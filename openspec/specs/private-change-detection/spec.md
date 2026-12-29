# private-change-detection Specification

## Purpose

定義 Public Automation-Hub 如何以外部排程偵測六個 private repositories 的變更、只對需要的 alias dispatch CI，並在不暴露 private branch/ref 的前提下驗證 default branch 與 Ready PR head。

## Requirements

### Requirement: Detector MUST 只對有新 push 的 alias dispatch CI

Detector **MUST** 以 private repository 的 `pushed_at` 與該 alias 最近一次 Public CI job 的 `started_at` 比較，只有新 push 尚未被既有 CI 涵蓋時才 dispatch。

#### Scenario: 沒有新 push

- **WHEN** 最近一次 CI job 的 `started_at` 晚於或等於 private repository 的 `pushed_at`
- **THEN** detector **MUST** 標記該 alias 為 `SKIP`
- **AND** **MUST NOT** dispatch 新的 CI run

#### Scenario: 有新的 push

- **WHEN** private repository 的 `pushed_at` 晚於最近一次 CI job 的 `started_at`
- **THEN** detector **MUST** dispatch `private-ci.yml`
- **AND** dispatch input **MUST** 只包含該 public-safe alias

### Requirement: 執行中的 alias MUST 避免重複排隊

Detector **MUST** 檢查最近 CI job 的 execution status，避免同一 alias 在既有 CI 尚未結束時無限制重複 dispatch。

#### Scenario: CI 正在執行且尚未涵蓋最新 push

- **WHEN** alias 有 CI job 尚未完成
- **AND** 該 CI job 的 `started_at` 早於最新 `pushed_at`
- **THEN** detector **MUST** 標記為 `WAIT`
- **AND** **MUST NOT** 在本輪重複 dispatch
- **AND** 下一輪 detector **MUST** 重新判斷

### Requirement: Private CI MUST 只驗證 default branch 或具名 PR head SHA

由 detector 因 push activity 觸發的 private CI **MUST** 取得 private repository 的 default branch。PR head 驗證 **MUST** 只以 40 碼 commit SHA 作為 Public workflow input，且 **MUST NOT** 將 private branch 或 ref 名稱作為 Public workflow input。

#### Scenario: 非 default branch 有新 push

- **WHEN** private repository 的非 default branch 有新 push，使 `pushed_at` 更新
- **THEN** detector **MAY** dispatch 該 alias 的 default branch CI
- **AND** 該 CI **MUST** 驗證 default branch，而非被 push 的 branch
- **AND** CI 結果 **MUST** 被解讀為 default branch 健康狀態，不作為 feature branch 的驗證結果

#### Scenario: 以 SHA 驗證 PR head

- **WHEN** private CI 以 `sha` input 被 dispatch
- **THEN** `sha` **MUST** 符合 `^[0-9a-f]{40}$`，否則 **MUST** 在任何網路請求前失敗
- **AND** CI **MUST** 驗證該 commit 的內容
- **AND** job 名稱 **MUST** 與 default branch CI 區分，使 detector 的 default branch 追蹤不把它當成 default branch 結果

### Requirement: Private repository access MUST 維持 read-only

Detector 與 CI job **MUST** 沿用 selected-repository read-only credential 讀取 private repository，且 **MUST NOT** 增加 private repository 的 Contents 或 Pull requests write permission。唯一允許的寫入是以獨立 credential 寫 commit status。

#### Scenario: 讀取 private repository metadata

- **WHEN** detector 查詢 private repository metadata、open PR 或 commit status
- **THEN** private read credential **MUST** 只用於 read-only GitHub API request
- **AND** private repository identifier **MUST** 在後續 log 使用前 masking
- **AND** detector **MUST NOT** 對 private repository 建立 commit、branch、tag、PR 或其他 mutation

#### Scenario: 回寫 commit status

- **WHEN** PR 模式需要回寫驗證結果
- **THEN** 寫入 **MUST** 使用只具 Commit statuses 權限的獨立 credential
- **AND** 該 credential **MUST NOT** 出現在執行 private repository 程式碼的 job 中
- **AND** status description **MUST** 只包含固定結果列舉與經過清理的 PASS／FAIL／SKIP 計數

### Requirement: Public Hub dispatch permission MUST 與 private credential 分離

Detector 對 Public Automation-Hub 的 `actions: write` **MUST** 只用於 dispatch Hub 自己的 CI workflow，且 **MUST NOT** 傳遞給 private target code。

#### Scenario: Detector 發現新 push

- **WHEN** detector 需要啟動對應 alias 的 CI
- **THEN** Public Hub token **MUST** 只呼叫 Automation-Hub 的 workflow dispatch endpoint
- **AND** private target CI execution **MUST NOT** 取得該 dispatch credential

### Requirement: Detector MUST 不長期保存 private commit metadata

Detector **MUST NOT** 將 private commit SHA、真實 repository mapping 或 private source 長期保存到 Public repository、Artifact 或 cache。

#### Scenario: Detector 完成一輪 polling

- **WHEN** metadata comparison 完成
- **THEN** 暫存 metadata file **MUST** 留在 ephemeral runner
- **AND** Public summary **MUST** 只包含 alias 與 `RUN` / `SKIP` / `WAIT` decision

### Requirement: Detector MUST 對 Ready PR head 去重，bridge MUST 防止重複驗證

Detector **MUST** 對 repo-01～repo-06 的 open、非 Draft PR，在每次掃描依 alias／完整 head SHA 去重，且僅在該 SHA 尚無 `automation-hub/private-ci` status 時 dispatch PR 模式 CI。

#### Scenario: repo-06 Ready PR

- **WHEN** repo-06 有 open、非 Draft PR，且其 head SHA 尚無 `automation-hub/private-ci` status
- **THEN** detector **MUST** 以 repo-06 alias 與完整 head SHA dispatch PR 模式 CI
- **AND** bridge **MUST** 以該完整 SHA 寫入 pending 與最終 status

#### Scenario: 新的 Ready PR

- **WHEN** private repository 有 open、非 Draft PR，其 head SHA 沒有 `automation-hub/private-ci` status
- **THEN** detector **MUST** 以該 alias 與 head SHA dispatch 一次 PR 模式 CI

#### Scenario: Draft PR

- **WHEN** PR 仍為 Draft
- **THEN** detector **MUST NOT** dispatch PR 模式 CI

#### Scenario: 已有 status 的 head

- **WHEN** head SHA 已有任何狀態的 `automation-hub/private-ci` status
- **THEN** detector **MUST NOT** 重複 dispatch

#### Scenario: 重送與原始 run 重跑

- **WHEN** 同一 alias／SHA 的請求在 pending 可見前被重送
- **THEN** bridge **MUST** 序列化同一 alias／SHA 的 workflow，且已有 claim 時，新 run 不執行目標或改寫狀態
- **AND** 只允許原始 run 的較新 attempt 重新取得 claim；同一 attempt 不得重複執行或完成同一 claim

#### Scenario: Summary 不洩漏 PR 資訊

- **WHEN** detector 寫入 step summary
- **THEN** summary **MUST** 只包含 alias 與計數
- **AND** **MUST NOT** 包含 PR 編號、標題、分支名或作者

### Requirement: PR 模式 MUST 把結果回寫為 commit status

PR 模式 CI **MUST** 在開始時對指定的完整 head SHA 寫入 `pending`，且僅由該 claim 的擁有者在結束時向同一 SHA 寫入 `success`、`failure` 或 `error`。context 為 `automation-hub/private-ci`，`target_url` 指向 Public run attempt；公開摘要與 artifact 不得包含私有 SHA。

#### Scenario: repo-06 PR head 使用 sparse exact-SHA checkout

- **WHEN** `target` 為 `repo-06` 且帶有格式正確的 `sha`
- **THEN** workflow **MUST** 以與 default 模式相同的 sparse path 清單 checkout 該完整 SHA
- **AND** workflow **MUST** 在執行 adapter 前確認 checkout 的 HEAD 與輸入 SHA 完全相同
- **AND** 公開摘要與 artifact **MUST NOT** 包含該 SHA 或 private repository 資料

#### Scenario: CI 通過

- **WHEN** PR 模式的 CI job 成功
- **THEN** head SHA 的 `automation-hub/private-ci` status **MUST** 為 `success`

#### Scenario: CI 失敗或未完成

- **WHEN** 必要檢查回報失敗
- **THEN** status **MUST** 為 `failure`
- **WHEN** 缺少有效檢查／必要入口，或發生基礎設施錯誤
- **THEN** report 能執行且仍持有 claim 時 **MUST** 寫入 `error`，並以 `UNVERIFIED` 或 `INFRASTRUCTURE_ERROR` 區分
- **AND** report 遭取消或無法回寫時，未完成的 `pending` 不得視為通過

### Requirement: Detector reservation MUST 在派工前完成驗證

PR detector **MUST** 在派發 bridge CI 前，驗證 POST 回傳的確切 pending reservation。只有完整 status 回應尚未包含競爭 claim 或實際 CI 結果時，才 **MAY** 對同一 reservation ID 做有界的寫後重讀；若出現競爭 status、回應不完整、API 失敗或重試耗盡，**MUST** 停止派工。Reservation 不代表 CI 證據，且 **MUST NOT** 授權其他 run。派工後 reservation 只能依「Detector MUST 只在確認可信 run 後才把 reservation 收成終態」收斂；其餘情況 **MUST** 維持 `pending`。

#### Scenario: Reservation 延遲顯示

- **WHEN** reservation POST 成功，但完整 status 讀取尚未顯示 POST 回傳的 reservation ID
- **THEN** detector **MAY** 在有界期間內重讀 status
- **AND** 只有確認唯一的 reservation ID 後才 **MUST** 派工，且最多派工一次

#### Scenario: 出現競爭 claim 或 CI status

- **WHEN** status 讀取顯示不同的 reservation ID 或實際 CI status
- **THEN** detector **MUST NOT** 派工

#### Scenario: Reservation 持續不可見或 status 證據不完整

- **WHEN** 有界重讀已耗盡、分頁資料不完整或 status 查詢失敗
- **THEN** detector **MUST** fail closed 並停止派工

#### Scenario: 遺留 reservation 需要復原

- **WHEN** 維護者確認 detector run 已終止，且該完整 SHA 只有 `automation-hub/private-ci-dispatch` detector reservation 且最新一筆仍為 `pending`
- **AND** 找不到該 SHA 已啟動或已完成的 bridge run，且沒有 `automation-hub/private-ci` status
- **THEN** 維護者 **MAY** 依 README 說明，使用相同 alias 與完整 PR head SHA 執行手動 bridge 復原
- **AND** 若找到原始 bridge run，維護者 **MUST** 依既有規則對該 run 選 **Re-run all jobs**
- **AND** 若原始 bridge run 結果已是 `PASS`，維護者 **MUST** 停止且 **MUST NOT** 再派工
- **AND** 自動化 **MUST NOT** 搶回、取代該 reservation，或將其視為授權

#### Scenario: 已有終態的 reservation

- **WHEN** 該 SHA 最新的 `automation-hub/private-ci-dispatch` 為終態，其 `target_url` 指向一個 Hub run
- **THEN** 維護者 **MUST** 以該 run URL 查原 run，而不是以時間相近推定歸屬
- **AND** 終態不代表 CI 通過，結果仍只看 `automation-hub/private-ci`

### Requirement: Private repository 變更偵測 MUST 每 5 分鐘執行

系統 **MUST** 每 5 分鐘喚醒 Public Automation-Hub 的 detector workflow，檢查六個 private repository aliases 的 push activity。喚醒來源為外部 scheduler 呼叫 detector 的 `workflow_dispatch`；外部 scheduler **MUST** 使用只具 Automation-Hub Actions read/write 權限的專用 token。標準 minutes **MUST** 為每 5 分鐘，即 `0,5,10,15,20,25,30,35,40,45,50,55`。

#### Scenario: 排程時間到達

- **WHEN** 外部 scheduler 在排程時間呼叫 detector 的 `workflow_dispatch`
- **THEN** detector **MUST** 檢查 `repo-01`～`repo-06`
- **AND** detector **MUST NOT** 因為排程本身就固定執行六倉完整 CI

#### Scenario: 未帶 force 且 UTC 分鐘是 5 的倍數

- **WHEN** detector 被 `workflow_dispatch` 喚醒，且 `force` 不是 `true`
- **AND** 喚醒當下的 UTC 分鐘是 5 的倍數
- **THEN** detector **MUST** 做完整掃描

#### Scenario: 未帶 force 且 UTC 分鐘不是 5 的倍數

- **WHEN** detector 被 `workflow_dispatch` 喚醒，且 `force` 不是 `true`
- **AND** 喚醒當下的 UTC 分鐘不是 5 的倍數
- **THEN** detector **MUST** 在 step summary 記錄 `SKIP` 並立即結束
- **AND** **MUST NOT** 讀取 private API 或 dispatch CI

#### Scenario: 帶 force 的喚醒

- **WHEN** detector 被 `workflow_dispatch` 喚醒，且 `force` 為 `true`
- **THEN** detector **MUST** 略過節流並做完整掃描，不論 UTC 分鐘

#### Scenario: Cadence migration 被宣告完成

- **WHEN** 系統宣告 detector 的完整掃描 cadence 已從舊 cadence 切換為 5 分鐘
- **THEN** 驗收證據 **MUST** 包含至少六個連續 `workflow_dispatch` detector runs 的 live timestamps，且這些 run **MUST** 都做了完整掃描（不是節流 `SKIP`）
- **AND** 相鄰 run 間隔 **MUST** 符合約 5 分鐘 cadence
- **AND** repository 文件或 spec 更新 **MUST NOT** 單獨被視為 runtime migration 已完成

#### Scenario: Runtime 仍以 5 分鐘喚醒

- **WHEN** live detector runs 約每 5 分鐘被喚醒，但完整掃描仍約每 15 分鐘出現（其餘喚醒被節流為 `SKIP`）
- **THEN** migration status **MUST** 保持 pending
- **AND** 系統 **MUST NOT** 宣稱 5 分鐘 cadence 已在 runtime 生效

### Requirement: Private CI MUST publish sanitized stage evidence

Private CI **MUST** serialize the existing stage rows into a versioned JSON evidence file and publish that file as a run-scoped artifact. This behavior follows the cross-repository stage evidence contract.

#### Scenario: Stage evidence is published

- **WHEN** a target CI run reaches its summary publication steps
- **THEN** the CI script **MUST** write UTF-8 JSON from the same rows used by the Markdown summary
- **AND** the JSON **MUST** contain only `schemaVersion`, `target`, and `stages` at the top level
- **AND** each stage **MUST** contain only its name and enumerated status
- **AND** after validating the evidence, the workflow **MUST** attempt to upload one `stage-evidence.json` file as `hub-stage-evidence-<alias>-attempt-<run_attempt>` with `if-no-files-found: warn` and 30-day retention
- **AND** an upload failure **MUST NOT** change the CI job conclusion
- **AND** the security audit **MUST** allow only the two allowlisted artifacts in `private-ci.yml` (sanitized stage evidence and age-encrypted private log) and reject other workflows, additional artifact steps, or path changes

#### Scenario: Failure details and invalid stage names

- **WHEN** a stage status includes a parenthetical reason, or any stage name fails `^[A-Za-z0-9:_-]{1,64}$`
- **THEN** the JSON **MUST NOT** contain the parenthetical reason
- **AND** if a name is invalid, `stages` **MUST** be empty

#### Scenario: Evidence output is disabled

- **WHEN** the optional fourth `run-ci.sh` argument is empty
- **THEN** the script **MUST NOT** write an evidence file
- **AND** existing Markdown output and exit codes **MUST** remain unchanged

#### Scenario: Runtime 仍以 15 分鐘喚醒

- **WHEN** live detector runs 的喚醒本身仍約每 15 分鐘出現
- **THEN** migration status **MUST** 保持 pending
- **AND** 系統 **MUST NOT** 宣稱 5 分鐘 cadence 已在 runtime 生效

### Requirement: Private CI 公開固定失敗診斷

Private CI 的公開 run 摘要 **MAY** 顯示固定失敗分類、白名單 stage 名稱、0 至 255 的整數 exit code，及有效 assertion 對應的 Hub 固定原因；診斷 **MUST NOT** 改變 CI 或 commit status 判定。原始輸出及 assertion code **MUST NOT** 公開，stage evidence **MUST** 保留既有 v1 與去敏 preflight 行為。

#### Scenario: 診斷安全發布

- **WHEN** CI 結論為 INFRASTRUCTURE_ERROR 且診斷證據有效，或 Bridge 驗證有效的 assertion 證據
- **THEN** 摘要 **MUST** 只顯示固定分類、驗證過的欄位與 Hub 固定原因
- **AND** 不得輸出原始 stdout、stderr、assertion code 或子檢查名稱
- **AND** artifact **MUST** 維持既有 v1 stage 欄位與去敏 preflight 行為，不得加入 assertion code 或原因

#### Scenario: 診斷無效

- **WHEN** 暫存診斷缺失、損壞或欄位不符合白名單
- **THEN** 摘要 **MUST NOT** 顯示該診斷資料
- **AND** 無效 assertion 證據 **MUST NOT** 將結果升格為 FAILED

### Requirement: Private CI dependency setup MUST use locked versions

Private CI **MUST** install project dependencies only from a supported, unambiguous lockfile using the package manager's frozen mode. A missing, conflicting, or inconsistent lockfile **MUST** fail setup without retrying an unlocked installation. A recognized package manager without an implemented adapter **MUST** remain skipped and **MUST NOT** install dependencies or run scripts. Bridge-managed Python dependencies **MUST** use pinned versions and package hashes.

#### Scenario: Implemented package manager lockfile is valid

- **WHEN** an alias uses an implemented package manager and has exactly one supported lockfile that agrees with the project manifest
- **THEN** setup **MUST** use the matching frozen install command
- **AND** a successful install **MUST** proceed to that alias's existing required stages

#### Scenario: Lockfile is missing, conflicting, or inconsistent

- **WHEN** a Node-family alias has no supported lockfile, more than one supported lockfile, or a lockfile that does not match its manifest
- **THEN** setup **MUST** fail
- **AND** setup **MUST NOT** attempt an unlocked install

#### Scenario: Bun adapter remains unimplemented

- **WHEN** an alias has a Bun lockfile and no conflicting supported lockfile
- **THEN** the Bun adapter **MUST** remain skipped
- **AND** setup **MUST NOT** install dependencies or run scripts

#### Scenario: Bridge-managed Python dependency is absent

- **WHEN** the content health adapter needs its bridge-managed Python dependency
- **THEN** installation **MUST** use the pinned requirements lock with hash verification
- **AND** an unavailable or mismatched locked artifact **MUST** fail the dependency stage

### Requirement: 每個 alias MUST 有必要 stage 集合，缺少時 MUST fail-closed

Bridge **MUST** 為 `repo-01`～`repo-06` 各自維護只含 public-safe stage 名稱的必要 stage 集合。整輪要成為 `PASSED`，集合內每個 stage **MUST** 為 `PASS`；缺少、`SKIP`、`ADVISORY` 或 `UNVERIFIED` 時結果 **MUST** 為 `UNVERIFIED`，PR status **MUST** 為 `error`。

#### Scenario: 各 alias 的必要集合

- **WHEN** 判定任一 alias 的結果
- **THEN** 必要集合 **MUST** 為下表（單一集合，不設替代組合）
- **AND** 集合 **MUST NOT** 含 private repository 名稱，且名稱 **MUST** 全部屬於 stage evidence 白名單

| Alias | 必要 stage |
| --- | --- |
| repo-01、repo-02 | `check:ci` |
| repo-03 | `package-json`、`package-lock`、`install`、`check:ci` |
| repo-04 | `install`、`portable-ci-entrypoint` |
| repo-05 | `unit-tests`、`candidate-contract`、`architecture-json`、`architecture-doc`、`openspec-strict` |
| repo-06 | `entry-sync`、`skill-sync`、`health-unit-tests`、`metadata-normalizer`、`vault-health`、`followup-radar`、`hub-drift`、`index-drift`、`relation-health`、`graph-link-drift`、`memory-health`、`source-link-format` |

#### Scenario: 只有 lint 通過

- **WHEN** 一般 npm adapter 的 evidence 只有 `lint` 為 `PASS`，其餘為 `SKIP`
- **THEN** 結果 **MUST** 為 `UNVERIFIED`
- **AND** **MUST NOT** 為 `PASSED`
- **AND** PR 模式的 status **MUST** 為 `error`

#### Scenario: 沒有 check:ci 的一般 adapter

- **WHEN** 一般 npm adapter 沒有 `check:ci`，即使 `lint`、`typecheck`、`test` 皆為 `PASS`
- **THEN** 結果 **MUST** 為 `UNVERIFIED`（不接受 `lint`+`typecheck`+`test` 作為替代組合）

#### Scenario: 必要 stage 為 advisory 或 skip

- **WHEN** 必要集合內的某個 stage 為 `ADVISORY` 或 `SKIP`，其餘必要 stage 皆為 `PASS`
- **THEN** 結果 **MUST** 為 `UNVERIFIED`

#### Scenario: 專屬 adapter 缺必要 stage

- **WHEN** repo-05 或 repo-06 的 evidence 少了其必要集合內的任一 stage，且沒有 `FAIL`
- **THEN** 結果 **MUST** 為 `UNVERIFIED`

#### Scenario: 非必要 stage 不影響結果

- **WHEN** repo-06 的 `stale-fact-audit` 為 `ADVISORY`、`claim-harvest` 與 `source-backlog` 為 `SKIP`，且必要集合皆為 `PASS`
- **THEN** 結果 **MUST** 為 `PASSED`

#### Scenario: 有失敗 stage 時維持 FAILED

- **WHEN** 必要集合內的某個 stage 為 `FAIL`
- **THEN** 結果 **MUST** 為 `FAILED`，不得因必要集合規則降為 `UNVERIFIED`

#### Scenario: 規則不得放寬結果

- **WHEN** 必要集合檢查執行
- **THEN** 它 **MUST** 只能把 `PASSED` 降為 `UNVERIFIED`
- **AND** **MUST NOT** 把 `UNVERIFIED`、`FAILED` 或 `INFRASTRUCTURE_ERROR` 升為 `PASSED`

### Requirement: 必要 stage 規則 MUST 先以 warning 期導入

在 enforce 啟用前，bridge **MUST** 先以 warning 期運行：只在 job summary 與 job output 標示必要 stage 缺口（stage 名稱與計數），且 **MUST NOT** 改變 `ci_outcome` 或 commit status。進入 enforce 期 **MUST** 以獨立變更進行，並以變更前基準 evidence 證明沒有非預期的結果改變。

#### Scenario: Warning 期缺必要 stage

- **WHEN** warning 期的 evidence 缺少某必要 stage
- **THEN** summary **MUST** 顯示缺口的 stage 名稱與計數
- **AND** `ci_outcome` 與 commit status **MUST** 與未導入此規則時相同

#### Scenario: Summary 不洩漏私有資訊

- **WHEN** summary 顯示必要 stage 缺口
- **THEN** 內容 **MUST** 只含 alias、stage 名稱與計數
- **AND** **MUST NOT** 含 private repository 名稱、SHA、script 內容或目標輸出

### Requirement: 重複 claim 與取消情境 MUST 有自動化測試

同一 alias／完整 SHA 的並發 claim，以及 report 被取消後的 pending，其安全行為 **MUST** 有離線測試涵蓋。

#### Scenario: 同一 SHA 兩個並發 claim

- **WHEN** 同一 alias／SHA 有兩個 run 同時嘗試 claim
- **THEN** 只有一個 **MUST** 取得 claim 並執行目標
- **AND** 另一個 **MUST NOT** 執行目標或改寫 status

#### Scenario: report 被取消

- **WHEN** report 在寫入最終 status 前被取消
- **THEN** `pending` **MUST** 保留，且 **MUST NOT** 被任何判斷路徑視為通過
- **AND** 同一 run 的較新 attempt **MAY** 重新取得 claim

### Requirement: Hub workflow 歷史讀取 MUST 有界重試暫時性錯誤

Detector **MUST** 僅對 Hub 自身 `private-ci.yml` workflow runs 清單 GET 與各 run 的 jobs GET，在 HTTP 5xx 或無回應的傳輸錯誤時最多嘗試三次，間隔依序為 2 與 5 秒；4xx **MUST NOT** 重試。其他讀取不受此規則影響，reservation 相關讀取 **MUST NOT** 因 API 失敗重試，所有 POST、PUT、PATCH **MUST NOT** 自動重試。

#### Scenario: 暫時性錯誤後恢復

- **WHEN** 上述任一歷史 GET 前兩次回應 502，第三次回應 200
- **THEN** detector **MUST** 使用成功回應繼續既有流程

#### Scenario: 歷史讀取未恢復

- **WHEN** 歷史 GET 的重試耗盡，或回應 4xx
- **THEN** detector **MUST** 記錄最後 HTTP code 與嘗試次數並以失敗結束
- **AND** 該輪 **MUST NOT** 派工

### Requirement: Bridge MUST 根據可信證據區分受測失敗與 Hub 故障

Bridge **MUST** 依 Hub 產生的契約 FAIL row、Hub adapter 驗證的 preflight 欄位，或符合 Hub 固定 assertion 證據契約的單行紀錄及執行狀態判定結果。自由文字、退出碼和 target 自報摘要 **MUST NOT** 單獨作為 assertion；沒有有效證據時 **MUST** 維持 UNVERIFIED／INFRASTRUCTURE_ERROR。

#### Scenario: 已證實受測檢查失敗

- **WHEN** 必要檢查輸出恰一行 `HUB_CI_ASSERTION_V1:<CODE>`，且該 stage/code 組合在 Hub 白名單、退出碼為 1 至 123、沒有 Hub setup failure
- **THEN** Bridge **MUST** 將該 stage 記為 `FAIL` 並分類為 `FAILED`
- **AND** sanitized summary **MUST** 顯示 stage 名稱與 Hub 對白名單代碼映射的一行固定繁中原因
- **AND** PR 模式的 `automation-hub/private-ci` **MUST** 為 `failure`
- **AND** Bridge run **MUST NOT** 僅因該受測失敗而失敗

#### Scenario: 證據不足或缺少必要檢查

- **WHEN** 非零結果沒有可信 assertion，必要檢查缺失且沒有已登記的契約 FAIL，或證據不完整、無效、重複或衝突
- **THEN** Bridge **MUST NOT** 將其視為成功或憑非零退出碼判為受測 failure
- **AND** 可回報時 **MUST** 寫入 `error`；未確定歸因期間 Bridge **MUST** fail closed

#### Scenario: Timeout、signal 或執行環境錯誤

- **WHEN** stage 因 timeout、signal、工具不存在、權限或其他執行環境問題失敗，或退出碼為 124、125 或至少 126
- **THEN** Bridge **MUST** 將該 stage 保持為 `UNVERIFIED`，且 **MUST NOT** 以 assertion 證據升格為 `FAILED`
- **AND** PR 模式 status **MUST** 為 `error`

#### Scenario: Hub 失敗與受測失敗同時發生

- **WHEN** checkout、認證、執行環境、必要 evidence 寫入／驗證／發布、狀態回寫或清理失敗，即使另有受測失敗證據
- **THEN** Hub 失敗 **MUST** 優先，Bridge **MUST** fail closed
- **AND** 可選 sanitized artifact 上傳失敗仍遵循既有 best-effort 規則

#### Scenario: 全部必要檢查通過

- **WHEN** 所有必要檢查均有可信 PASS 證據且 Hub 步驟成功
- **THEN** Bridge **MUST** 成功，PR 模式 status **MUST** 為 `success`
- **AND** report **MUST NOT** 只依 CI job conclusion 推定受測結果

### Requirement: Detector MUST 只在確認可信 run 後才把 reservation 收成終態

PR detector **MUST** 是 `automation-hub/private-ci-dispatch` 的唯一寫入者，PR 模式 dispatch 請求 **MUST** 帶 `return_run_details: true` 並保留回應內文。只有 dispatch 回應與 run 核對皆通過，才 **MAY** 在同一 context 追加終態：`state: success`、description 為 `Dispatch confirmed; not a CI result`、`target_url` 為該 run 的 `html_url`。寫入後 **MUST** 以單次完整 statuses 讀取驗證該終態是此 context 最新一筆；任何一步失敗，reservation **MUST** 維持 `pending`。

#### Scenario: 200 回應且 run 核對通過

- **WHEN** reservation 已通過讀後驗證，dispatch 回 200 與有效 `workflow_run_id`，且 run 核對全部相符
- **AND** 通過的條件為：回應 HTTP 200、`workflow_run_id` 為正整數、`html_url` 精確等於本 Hub 的 `{server}/{repo}/actions/runs/{id}`；以 Hub 自己的 `github.token` 唯讀 GET 該 run，且 `id`、`path`（`.github/workflows/private-ci.yml`）、`event`（`workflow_dispatch`）、`head_branch`（`main`）、`html_url`、`repository.full_name` 全部相符
- **THEN** detector **MUST** 追加一筆終態，`target_url` 指向該 run，終態 POST 回應 **MUST** 為 HTTP 201 且內容與送出者一致
- **AND** 讀後驗證通過才視為確認；整個流程對同一 SHA **MUST** 只送一次 dispatch 與一次終態 POST

#### Scenario: dispatch 回 204 或回應格式異常

- **WHEN** dispatch 回 204、非 200 的其他 2xx、缺少或非正整數的 `workflow_run_id`，或 `html_url` 不屬於本 Hub 的該 run
- **THEN** detector **MUST NOT** 寫終態，reservation **MUST** 維持 `pending`
- **AND** detector **MUST NOT** 重送 dispatch，且 dispatch 步驟 **MUST NOT** 因此失敗

#### Scenario: run 核對不符

- **WHEN** 該 run 的 workflow、event、branch、repository、ID 或 URL 任一項與預期不符，或查詢失敗
- **THEN** detector **MUST NOT** 寫終態，reservation **MUST** 維持 `pending`，且 **MUST NOT** 重送 dispatch
- **AND** 只有 run 查詢回 404 時，detector **MAY** 唯讀重讀，最多三次、間隔 1 秒；其他錯誤 **MUST NOT** 重試

#### Scenario: 終態寫入或讀後驗證失敗

- **WHEN** 終態 POST 失敗、回應格式異常，或讀後驗證未顯示該終態為最新一筆（含回應不完整、讀取失敗、出現更新的同 context status）
- **THEN** detector **MUST** 只記錄 warning，**MUST NOT** 重送終態或 dispatch
- **AND** reservation 狀態以完整 status 歷史人工判讀，不得推定為確認或未確認

#### Scenario: 重複 detector 輪次

- **WHEN** 同一 SHA 已有 `automation-hub/private-ci` 或 `automation-hub/private-ci-dispatch` 任何一筆 status，包含終態
- **THEN** detector **MUST** 略過該 SHA，**MUST NOT** 重新 claim、dispatch 或改寫終態

#### Scenario: 確認失敗不洩漏資訊

- **WHEN** 任何確認步驟失敗
- **THEN** log 與 summary **MUST** 只含固定原因代碼與 HTTP code，**MUST NOT** 包含 token、私有 repo 名稱、完整 SHA 或回應內文

### Requirement: Reservation 終態 MUST NOT 作為 CI 結果或授權

終態只代表「已確認派出一個可信的 Hub run」。它 **MUST NOT** 作為 CI 結果、通過證據或授權其他 run；CI 結果 **MUST** 仍只由 `automation-hub/private-ci` 提供。本機制針對意外與競態，**MUST NOT** 被解讀為對有 Hub write 權限者的安全邊界。

#### Scenario: 終態不是 CI 結果

- **WHEN** 某 SHA 只有終態 reservation，沒有 `automation-hub/private-ci`
- **THEN** 該 SHA **MUST** 視為尚無 CI 結果，不得因終態為 `success` 而放行

### Requirement: Private CI MUST 僅以 age 公鑰加密上傳完整原始日誌

Private CI **MUST** 將各 stage 在 runner temp 產生的原始 stdout/stderr 打包，並以 repo 內公鑰檔（`config/ci-log-recipients.txt`）及官方 GitHub Release 下載且通過 SHA-256 驗證的 `age`（>= v1.4.0，支援 `age1pq1...` 後量子公鑰）串流加密為單一 `.age` 密文檔後，才透過獨立 upload step 上傳為 `hub-private-log-*` artifact（`retention-days` 不超過 7）。明文原始輸出 **MUST** 在同一個 step 內清除，且 **MUST NOT** 落到任何可上傳路徑或公開輸出。

#### Scenario: 正常加密並上傳密文 artifact

- **WHEN** 收件者公鑰檔有效、已驗證的 `age`（>= v1.4.0）可用，且 CI 執行產生 stage 原始輸出
- **THEN** runner **MUST** 在清除明文前將各 stage 原始輸出串流打包並用 `age -R` 加密為單一 `.age` 檔
- **AND** 所有明文 stage 日誌 **MUST** 在同一個 step 結束前清除
- **AND** Bridge **MUST** 驗證密文檔位於受控路徑且具備 `age-encryption.org/v1` 標頭，才允許獨立 upload step 上傳 `hub-private-log-*`（`retention-days <= 7`）
- **AND** 密文 artifact 與所有公開輸出（log、annotation、summary、job output、stage evidence）**MUST NOT** 包含私有原始輸出的明文
- **AND** 持有對應私鑰的測試或本機解密流程 **MUST** 能將密文解回完整原始輸出

#### Scenario: 收件者檔缺失、格式錯誤或 age 驗證／加密失敗時 fail closed

- **WHEN** 收件者檔不存在或格式錯誤、`age` 下載或 SHA-256 驗證失敗、版本低於 v1.4.0、加密失敗，或產出檔未通過 `age` 標頭驗證
- **THEN** 系統 **MUST** fail closed，刪除任何不完整或異常輸出檔，且 **MUST NOT** 上傳加密日誌 artifact
- **AND** CI 的 PASS／FAIL／UNVERIFIED／INFRASTRUCTURE_ERROR 判定與 commit status **MUST** 維持不變
- **AND** 公開 summary **MUST** 只加註一行「加密日誌不可用」

#### Scenario: 本機解密工具將明文隔離在 repo 之外

- **WHEN** 維護者執行本機解密工具（`scripts/common/decrypt-private-log.sh <run-id>`）下載 `hub-private-log-*` 並以 `${HUB_CI_AGE_KEY:-$HOME/.config/ai-agent/hub-ci-age.key}` 解密
- **THEN** 工具 **MUST** 只將解密後的明文寫入 repo 以外的暫存目錄並印出該路徑
- **AND** 工具 **MUST NOT** 將任何明文寫入 repository 工作目錄

### Requirement: 沒有建立 job 的 bridge run MUST 僅在條件全部成立時人工復原

維護者 **MAY** 對同一 alias 與完整 PR head SHA 手動派工一次，但 **MUST** 先確認下列條件全部成立：

1. 該 SHA 沒有任何 `automation-hub/private-ci` status。
2. 最新的 `automation-hub/private-ci-dispatch` 是終態 `success`，且 `target_url` 指向的 bridge run 仍是 `queued`。
3. 該 run 建立已超過 15 分鐘，且 jobs `total_count` 為 0。

任一項不成立或無法查證，**MUST NOT** 以此情境派工。每個 SHA 依此情境 **MUST** 最多派工一次。終態 reservation 本身仍不構成授權；detector **MUST NOT** 因此自動重派或取代 reservation。

#### Scenario: 條件全部成立

- **WHEN** 完整的 status、run 與 jobs 查詢顯示三項條件全部成立
- **THEN** 維護者 **MAY** 依 README 手動派工一次

#### Scenario: 任一條件不成立或無法查證

- **WHEN** 任一條件不成立，或查詢失敗、資料不完整
- **THEN** 維護者 **MUST NOT** 以此情境派工

#### Scenario: 派工後仍沒有結果

- **WHEN** 已依此情境派工一次，該 SHA 仍沒有 `automation-hub/private-ci` status
- **THEN** 維護者 **MUST NOT** 依此情境再次派工
