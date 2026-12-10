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

#### Scenario: CI 通過

- **WHEN** PR 模式的 CI job 成功
- **THEN** head SHA 的 `automation-hub/private-ci` status **MUST** 為 `success`

#### Scenario: CI 失敗或未完成

- **WHEN** 必要檢查回報失敗
- **THEN** status **MUST** 為 `failure`
- **WHEN** 缺少有效檢查／必要入口，或發生基礎設施錯誤
- **THEN** report 能執行且仍持有 claim 時 **MUST** 寫入 `error`，並以 `UNVERIFIED` 或 `INFRASTRUCTURE_ERROR` 區分
- **AND** report 遭取消或無法回寫時，未完成的 `pending` 不得視為通過

#### Scenario: repo-06 PR head 使用 sparse exact-SHA checkout

- **WHEN** `target` 為 `repo-06` 且帶有格式正確的 `sha`
- **THEN** workflow **MUST** 以與 default 模式相同的 sparse path 清單 checkout 該完整 SHA
- **AND** workflow **MUST** 在執行 adapter 前確認 checkout 的 HEAD 與輸入 SHA 完全相同
- **AND** 公開摘要與 artifact **MUST NOT** 包含該 SHA 或 private repository 資料

### Requirement: Detector reservation MUST 在派工前完成驗證

PR detector **MUST** 在派發 bridge CI 前，驗證 POST 回傳的確切 pending reservation。只有完整 status 回應尚未包含競爭 claim 或實際 CI 結果時，才 **MAY** 對同一 reservation ID 做有界的寫後重讀；若出現競爭 status、回應不完整、API 失敗或重試耗盡，**MUST** 停止派工。Reservation 不代表 CI 證據，且 **MUST NOT** 授權其他 run。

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

- **WHEN** 維護者確認 detector run 已終止，且該完整 SHA 只有 `automation-hub/private-ci-dispatch` detector reservation
- **AND** 找不到該 SHA 已啟動或已完成的 bridge run，且沒有 `automation-hub/private-ci` status
- **THEN** 維護者 **MAY** 依 README 說明，使用相同 alias 與完整 PR head SHA 執行手動 bridge 復原
- **AND** 若找到原始 bridge run，維護者 **MUST** 依既有規則對該 run 選 **Re-run all jobs**
- **AND** 若原始 bridge run 結果已是 `PASS`，維護者 **MUST** 停止且 **MUST NOT** 再派工
- **AND** 自動化 **MUST NOT** 搶回、取代該 reservation，或將其視為授權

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
- **AND** the security audit **MUST** allow this sole sanitized artifact only in `private-ci.yml` and reject other workflows, additional artifact steps, or path changes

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

Private CI 的公開 run 摘要 MAY 顯示固定失敗分類、白名單 stage 名稱與 0 至 255 的整數 exit code；診斷 MUST NOT 改變 CI 或 commit status 判定。

#### Scenario: 診斷安全發布

- **WHEN** CI 結論為 INFRASTRUCTURE_ERROR 且診斷證據有效
- **THEN** 摘要 MUST 只顯示固定分類與驗證過的欄位
- **AND** 不得輸出原始 stdout、stderr 或子檢查名稱
- **AND** artifact MUST 維持既有 v1 結構，不包含診斷資訊

#### Scenario: 診斷無效

- **WHEN** 暫存診斷缺失、損壞或欄位不符合白名單
- **THEN** 摘要 MUST NOT 顯示該診斷資料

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
