# Automation-Hub

公開、唯讀的私有儲存庫 CI 協調中心。

Automation-Hub 的用途，是在六個來源儲存庫維持 Private 的前提下，改由 Public GitHub-hosted runner 執行 CI 與健康檢查。所有 private repo 存取都維持唯讀，公開輸出只保留經過清理的狀態摘要，production deployment 不在本專案範圍內。

目前支援四種執行方式：

- **手動單倉執行**：從 Actions 選擇 `repo-01`～`repo-06`。
- **PR head 驗證**：對 repo-01～repo-06 的 Ready PR head 跑同一套 CI，並把結果回寫為 PR 上的 commit status（見「PR 模式」）。
- **每 5 分鐘變更偵測**：只有偵測到 private repo 有新的 push activity 才執行對應 alias。
- **Hub 自身回歸測試**：`private-ci.yml` 或共用 adapter 程式碼在 `main` 變更時，自動跑一次六倉 regression。

契約只涵蓋「唯讀 CI 與健康證據」，另有一個具名例外，見「契約邊界與具名例外」。Hub 的綠燈是建議性證據，而且 `SKIP` 不等於已驗證，見「SKIP 不等於已驗證」。

## 契約邊界與具名例外

Automation-Hub 對外宣告的契約是「唯讀 CI 與健康證據」：只讀取 private repo、只回寫 commit status，不 push、不部署、不持有任何 canonical 內容。

契約內只有下面這個具名例外。它不是 CI，也完全不碰 private repo；放在這個公開儲存庫，是因為 GitHub-hosted runner 在 Public repo 不佔用額度：

| Workflow | 做什麼 | 觸發 |
| --- | --- | --- |
| `claude-0700-wake.yml` | 每天 07:00（Asia/Taipei）送出一個單回合、固定回應的最小 Claude 請求 | 主要：外部排程（cron-job.org）呼叫 `workflow_dispatch`；備援：`schedule`（同一台北日期已成功喚醒過就跳過） |

它使用擁有者個人的 Claude OAuth credential，只為了在固定時間產生一次有效請求；不派工、不讀檔、不寫入。GitHub `schedule` 實測落在台北 08:28–11:15，不能當 07:00 的來源，所以由外部排程為主、`schedule` 為備援；備援的冪等防呆與外部排程的設定見 `docs/external-scheduler.md`「07:00 Claude wake job」。

曾經有第二個例外 `claude-window-trigger.yml`（每天四個時段的最小請求）。它從未啟用（scheduled run 一律 dry-run，所需的 `CLAUDE_CODE_OAUTH_TOKEN` 也不存在），2026-10-23 撤銷並刪除，見 `openspec/changes/archive/2026-10-23-claude-window-trigger/`。

### 例外的風險邊界

下列四項是例外成立的前提。任何一項不再成立，必須先停用這個 workflow，再回頭修改契約：

1. **只由 `schedule` 與 `workflow_dispatch` 觸發。** 沒有 `pull_request`、`pull_request_target`、`push`、issue 或 comment 類觸發；`scripts/security/audit.py` 另外檢查所有 workflow 不得使用 `pull_request_target`（在 workflow 異動併入 `main` 時執行）。
2. **fork PR 拿不到這個 secret。** fork PR 沒有任何路徑能觸發這個 workflow，且 GitHub 不會把 repository secret 交給 fork 發起的 `pull_request` run。
3. **不 checkout private repo。** wake workflow 最多 checkout 本儲存庫自己（`persist-credentials: false`），不引用任何 private repo 相關的 secret。
4. **只有 repository owner 能觸發。** `workflow_dispatch` 需要 repo 的 write 權限，所以這一項取決於沒有其他擁有 write 權限的協作者；workflow 檔案本身沒有觸發者（`github.actor`）檢查。這一項必須在 Settings → Collaborators 確認，無法由 workflow 檔案證明。

其他限制：第三方 action 一律固定 commit SHA；單回合（`--max-turns 1`）、無 retry、無 artifact、無 cache；權限只有 `contents: read`、`id-token: write`（Claude action 做 OIDC 身分交換所需，不是 repo 寫入權限）與 `actions: read`（冪等防呆唯讀查本 workflow 的歷史 run）。

殘留風險：個人 OAuth credential 存放在公開儲存庫的 Secret。能改動並執行 workflow 的人都讀得到它，最大影響是該個人帳號的額度被他人消耗，因此第 4 項是整個例外最關鍵的前提。外部排程用的專用 dispatch token（Actions：Read and write）存在 cron-job.org，外洩時同樣能 dispatch 本 workflow 而消耗額度，風險等級與 detector 的專用 token 相同。

## 架構

~~~text
手動 workflow_dispatch
或 external change detector（每 5 分鐘；2026-10-23 live 驗收確認完整掃描間隔約 5 分鐘）
            |
            v
repo-01 .. repo-06          僅公開 alias
            |
            v
PRIVATE_REPOS_JSON           GitHub Secret
            |
            v
private repository           僅在 runtime 解析
            |
            |  PRIVATE_REPOS_READ_TOKEN
            v
暫存 workspace/
            |
            +--> install
            +--> lint      （若存在）
            +--> typecheck （若存在）
            +--> test      （若存在）
            +--> build     （若存在）
            |
            v
只公開 PASS / FAIL / SKIP 摘要

PR 模式（dispatch 帶 sha，repo-01..06）：

resolve ──> ci ──> report
（驗證輸入， （READ_TOKEN， （STATUS_TOKEN）
 STATUS_TOKEN 跑 private    寫 success /
 寫 pending） 程式碼）      failure / error
~~~

## 必要的 GitHub Actions Secrets

請手動到 **Settings → Secrets and variables → Actions** 建立。

### `PRIVATE_REPOS_READ_TOKEN`

使用 fine-grained GitHub personal access token，且只授權指定的 private repositories。

目前需要的 repository permissions：

- Contents：Read-only
- Metadata：Read
- Pull requests：Read-only（detector 列出 open PR）
- Commit statuses：Read-only（detector 判斷 head 是否已驗證）

不要授予 private repo write 權限。

### `PRIVATE_REPOS_STATUS_TOKEN`

PR 模式回寫 commit status 專用的第二支 fine-grained personal access token，是 Automation-Hub 唯一的 private repo 寫入 credential。

- Repository access：repo-01～repo-05；要啟用 repo-06 PR 模式，維護者需將 repo-06 加入此清單
- Commit statuses：Read and write
- Metadata：Read

repo-06 只需 Commit statuses: write。未加入 repo-06 時，PR 模式寫入 pending status 會被拒絕，workflow fail closed，不會執行 CI 或回報成功。不授予 Contents、Pull requests 或其他 write 權限，因此無法改 code、branch 或 PR。這支 token 只出現在 `resolve` 與 `report` 兩個 job，執行 private 程式碼的 `ci` job 拿不到它。

### `PRIVATE_REPOS_JSON`

用 JSON object 保存 public alias 與 private repository 的 runtime 對照。

概念格式：

~~~json
{
  "repo-01": "<owner/private-repository>",
  "repo-02": "<owner/private-repository>",
  "repo-03": "<owner/private-repository>",
  "repo-04": "<owner/private-repository>",
  "repo-05": "<owner/private-repository>",
  "repo-06": "<owner/private-repository>"
}
~~~

真實 mapping 不得 commit 到 Public repo。

## 手動執行 CI

1. 開啟 **Actions**。
2. 選擇 **Private CI Bridge (read-only)**。
3. 點 **Run workflow**。
4. 選擇 `repo-01`～`repo-06`。
5. 執行。

手動模式只執行所選的一個 alias。

不帶 `sha` 時，bridge 檢查 private target 的 default branch，避免把 private branch/ref 名稱暴露為 Public workflow input。

## PR 模式（驗證 PR head）

private repo 自己的 Actions 停擺時（例如帳號付款問題），PR 仍可取得合併前的 CI 證據。

- 手動：在 **Run workflow** 選 `repo-01`～`repo-06`，並在 `sha` 填 PR head 的 40 碼 commit SHA。`sha` 只接受 `^[0-9a-f]{40}$`；格式錯誤會在任何網路請求前失敗。不接受分支名稱。repo-06 會沿用 default 模式的 sparse 清單，並確認 checkout HEAD 與輸入 SHA 完全一致。
- 自動：detector 每輪列出 repo-01～06 的 open、非 Draft PR，逐 alias 合併重複的 head SHA；已有 `automation-hub/private-ci` status 的不再 dispatch。若 GitHub 尚未顯示 pending，偵測器可能重送請求，但 bridge 將同 alias／SHA 的整個 workflow 序列化，只有取得 pending claim 的 attempt 能執行檢查並回寫。同一 SHA 要重跑，請對原始 run 選 **Re-run all jobs**，不要建立新 dispatch 或只重跑失敗 job。
- Reservation 終態：detector 派工後，只在確認 dispatch 回 200 與有效 `workflow_run_id`、且唯讀核對該 run 屬本 Hub 的 `private-ci.yml`、`workflow_dispatch`、`main` 後，才在同一 context `automation-hub/private-ci-dispatch` 追加 `success`（description `Dispatch confirmed; not a CI result`），`target_url` 指向該 bridge run；寫入後並讀回驗證。終態只代表「已確認派出一個可信 run」，**不是 CI 結果**，CI 結果只看 `automation-hub/private-ci`。任何一步失敗（204、回應異常、run 核對不符、終態寫入或讀回失敗）都維持 `pending`，只在 detector log 留下固定原因的 warning，不重送 dispatch。Hub 目前的 dispatch 回應形狀尚未實機驗證，所以退回 `pending` 是預期的安全行為，不是故障。
- Pending 查閱與人工復原：`automation-hub/private-ci-dispatch` 最新一筆若已是終態，其 `target_url` 就是綁定的 bridge run：直接看該 run，不要以時間相近推定歸屬；若最新一筆仍是 `pending`，`target_url` 連到 detector run，`automation-hub/private-ci` pending 連到 bridge attempt，且下列流程只適用於 `pending`。遇到 pending 時，先在維護者自己的環境唯讀查詢該完整 SHA 的狀態歷史與年齡；以下只輸出 context、建立時間、分鐘數及 run URL，供私有環境查閱，不要貼到公開 log、PR 或 issue：

  ```sh
  gh api -X GET "repos/$REPO/commits/$SHA/statuses" --paginate --jq '.[] | [.context, .created_at, ((now - (.created_at | fromdateiso8601) | floor / 60 | floor)), .target_url] | @tsv'
  ```

  分頁必須完整；以每筆 status 的 `created_at` 到現在的秒數除以 60 並向下取整，作為該筆狀態年齡（分鐘）。只剩仍為 `pending` 的 reservation 時，只有在確認原 detector run 已終止、該 SHA 狀態歷史完整、沒有競爭 claim，且查無該 SHA queued／running／completed 的 bridge run 後，才可依規格人工派工：`gh workflow run private-ci.yml -R sodahsu/Automation-Hub --ref main -f target="$ALIAS" -f sha="$SHA"`。指令只在維護者自己的環境執行，`$SHA` 必須是完整 SHA；reservation 本身不授權派工，也不會被自動搶占。若已有原 bridge run，檢查該 run 結果，需要時在原 run 選 **Re-run all jobs**；若原 run 已 PASS，立即停止且不得再派工。若分頁／狀態歷史不完整、原 run 無法確認，或查詢證據不足，停在查原 run，不進入手動派工。
- 沒有建立 job 的 bridge run 人工復原：GitHub 偶爾建立了 run 卻沒有建立 job，run 一直停在 `queued`，無法 **Re-run all jobs**。下列條件**全部**成立時，維護者可對同一 SHA 手動派工一次（上述「不要建立新 dispatch」的例外）：(1) 該 SHA 沒有 `automation-hub/private-ci` status；(2) 最新的 `automation-hub/private-ci-dispatch` 是終態 `success`，其 `target_url` 指向的 bridge run 仍是 `queued`；(3) 該 run 建立超過 15 分鐘，且 jobs `total_count` 為 0。任一項不成立或無法查證就不派工；detector 不會自動重派或取代 reservation。以下只在維護者自己的環境執行，`<run-id>` 取自上述 `target_url`：

  ```sh
  # 1. 條件 1、2：確認沒有 private-ci，並取得最新的 dispatch 終態與 run URL
  gh api -X GET "repos/$REPO/commits/$SHA/statuses" --paginate --jq '.[] | select(.context | startswith("automation-hub/private-ci")) | [.context, .state, .created_at, .target_url] | @tsv'
  # 2. 條件 2、3：run 狀態與建立後分鐘數
  gh api "repos/sodahsu/Automation-Hub/actions/runs/<run-id>" --jq '[.status, ((now - (.created_at | fromdateiso8601)) / 60 | floor)] | @tsv'
  # 3. 條件 3：job 數必須為 0
  gh api "repos/sodahsu/Automation-Hub/actions/runs/<run-id>/jobs?filter=all" --jq '.total_count'
  # 4. 三項全部成立才派工，只派一次
  gh workflow run private-ci.yml -R sodahsu/Automation-Hub --ref main -f target="$ALIAS" -f sha="$SHA"
  ```

  派工後重跑第 1 個指令：應出現指向新 run 的 `automation-hub/private-ci`，`pending` 不算通過，等終態結果。若仍沒有出現，不要再次派工，改查新 run。
- 結果：`automation-hub/private-ci` commit status 依序為 `pending` → `success`／`failure`／`error`，`target_url` 指向 Public run，description 只含清理過的 PASS／FAIL／SKIP 計數。
- job 名稱為 `CI — <alias> · PR`，不會被 detector 當成 default branch 的結果；concurrency group 帶入 sha，不會卡住 main 的健康檢查。
- Detector 的 step summary 只寫每個 alias 的 `PR RUN n / PR SKIP m / UNCONFIRMED k` 計數（k 為派工後未能寫成終態、維持 pending 的次數），不寫 PR 編號、標題、分支或作者。

PR 模式假設 PR 程式碼與 default branch 同樣可信（同一 owner 與其 AI 代理）；若日後接受外部貢獻者的 PR，必須重新評估，因為 PR 程式碼會在持有 read token 的 job 中執行。

## Private repo 變更偵測（5 分鐘；live 驗收完成）

Detector workflow：`.github/workflows/detect-private-changes.yml`

喚醒來源：外部 scheduler（cron-job.org）呼叫 detector 的 `workflow_dispatch`。PR #26（2026-10-23，merge commit `9edcad7`）將完整掃描節流改為每 5 分鐘；合併後 04:35–05:45Z live 驗收確認至少 6 個連續完整掃描，完整證據見 `openspec/changes/archive/2026-10-23-detector-cadence-5m/evidence/live-cadence-2026-10-23.md`。歷史證據：2026-10-04 live Actions evidence 顯示 04:15:09Z 至 06:00:23Z 連續 8 個 `workflow_dispatch` runs 皆成功，且相鄰間隔約 15 分鐘，當時 runtime 行為符合 15 分鐘 cadence。由於本執行環境未直接登入 cron-job.org 讀取設定頁，這些證據只確認 live 行為，不把 scheduler UI 的 minutes 欄位冒充為已直接驗證；設定與專用 token 規範見 `docs/external-scheduler.md`。GitHub 原生 `schedule` 在本儲存庫實測幾乎不觸發，已移除。

Detector 不會固定重跑六倉，而是：

1. 以 alias 讀取六個 private repo 的 repository metadata。
2. 取得 private repo 的 `pushed_at`。
3. 查詢該 alias 最近一次 Public CI job 的 `started_at`。
4. 若最近 CI 已在最新 push 之後開始，標記為 `SKIP`。
5. 若有更新的 push，才透過 Public Automation-Hub 自己的 `workflow_dispatch` 執行該 alias。
6. 若該 alias 已有 CI 執行中，標記為 `WAIT`，下一輪再判斷，避免重複排隊。

這個 detector 不保存 private commit SHA，也不持有 private repo write 權限（write 只在 PR 模式的 `resolve`／`report` job）。只有 Public Automation-Hub 的 detector job 具有 `actions: write`，用途僅限觸發既有 Public CI workflow。

因為採用 repository-level `pushed_at`，其他 branch 的 push 可能造成一次額外 default-branch CI；這是刻意採用的保守策略。

**Hub CI 綠燈的意思是「該 repo 的 default branch 健康」，不代表剛 push 的 feature branch 通過。** feature branch 由各 private repo 自己的 CI 負責；PR head 另可透過 PR 模式取得驗證（不強制為合併條件）。

## SKIP 不等於已驗證

`SKIP` 只代表未執行，不代表通過。下列情況整輪沒有有效檢查，job 以非零結果結束：

- target 沒有 `package.json`（`SKIP (no supported project adapter)`）。
- 有 `package.json`，但沒有受支援的 lockfile（`SKIP (no supported lockfile)`）。
- 使用尚未 review 的 Bun adapter（`SKIP (Bun adapter requires separate review)`）。
- 有 `package.json` 與 lockfile，但 `check:ci` 與 `lint`／`typecheck`／`test`／`build` 全都不存在，只完成 install。

PR 模式針對 dispatch 指定的完整 SHA 取得程式碼，repo-06 使用 sparse Git checkout，其餘 alias 使用 archive；所有 alias 只向同一 SHA 寫入 commit status，不以當下分支 head 取代。預設分支模式不算 PR 證據。公開摘要標明 alias、模式、Hub run ID 和 attempt，不輸出私有 SHA；commit status 的連結指向對應 attempt。Artifact 依 workflow run 歸檔，名稱包含 attempt，避免重新執行時混用或覆蓋舊證據。

| 整輪結果 | 意義 | PR commit status |
| --- | --- | --- |
| `PASSED` | adapter 完成且有非備料、非 advisory 的檢查通過 | `success` |
| `FAILED` | 已執行的必要檢查回報失敗 | `failure` |
| `UNVERIFIED` | 無有效檢查或缺少已知 adapter 必要入口 | `error` |
| `INFRASTRUCTURE_ERROR` | checkout、備料、工具無法執行、取消或證據缺失／不一致 | `error` |
| `SKIP` | 重複請求未取得 claim，或單一 stage 未執行 | 重複請求不改寫狀態 |

一般 adapter 只驗證實際存在的 scripts；不能以單一 stage PASS 代替目標未宣告的必要檢查。`bridge-evidence.py` 的 `REQUIRED` 是每個 alias 必要 stage 的單一來源（repo-01、02 為 `check:ci`）。warning 期曾僅在 summary 提示缺口；enforce 期要求各 alias 的必要 stage 全部為 `PASS`，缺少、`SKIP` 或 `ADVISORY` 時將原本的 `PASSED` 降為 `UNVERIFIED`，PR status 為 `error`。`FAILED` 與 `INFRASTRUCTURE_ERROR` 維持原判定。若取消或 API 異常使 report 無法完成，pending 不是通過；請重新執行原始 run 的全部 jobs。

### 回滾

若出現不正確的 status、重複檢查或摘要外洩，停止觸發受影響 workflow，依 `SECURITY.md` 處理外洩。若要切回 warning 期，由維護者在獨立 PR revert 本次 enforce PR；若須回滾更早的橋接變更，再依需要 revert #35、#43、#44，先重跑離線測試及安全稽核再合併；不需修改 alias、憑證或權限。回滾不會刪除既有 status；舊 attempt 的 pending 不得當作通過。

## Hub 自身的六倉 regression

當下列檔案在 `main` 變更時，會自動跑六倉 regression：

- `.github/workflows/private-ci.yml`
- `scripts/common/**`

用途是驗證 orchestration code 自己沒有把六倉 CI 跑壞。

Regression matrix：

- `fail-fast: false`
- `max-parallel: 2`
- 六個 alias 各自獨立執行

## 支援的 CI adapter

### 一般 Node 專案

有 `package.json` 的 Node-family repositories 會依 lockfile 判斷 package manager：

- `pnpm-lock.yaml` → pnpm
- `package-lock.json` → npm
- `yarn.lock` → yarn
- `bun.lock` / `bun.lockb` → 可辨識，但目前不執行，直到 Bun adapter 完成 review

執行原則：

1. 安裝 dependency。
2. 若 target 已有 `check:ci`，優先執行。
3. 否則依序執行既有的 `lint` / `typecheck` / `test` / `build`。
4. 不存在的 optional script 標記為 `SKIP`。
5. 不自行發明 target repo 原本沒有的 CI command。

### `repo-04` portable CI entrypoint

Hub 依 `architecture/repos.json` 中目標 repository 條目的 `portableCiEntrypoint` 執行單一 `portable-ci-entrypoint` stage。找不到目標條目或欄位缺席／無效時會明確 FAIL，不會改跑其他入口。執行前仍建立沒有 remote、沒有 credential 的本機暫時 Git baseline；cleanup 時整個 workspace 都會移除。

### `repo-05` contract adapter

`repo-05` 不是一般 package-manager CI target。

Hub 會鏡像其 contract-oriented CI：

- Python unit tests
- candidate contract validation
- architecture contract validation
- strict OpenSpec validation

此 alias 使用 Node `22.23.5`，以現行 `private-ci.yml` 的 runtime pin 為準。

原本獨立的 scheduled upstream-watch 不納入一般 CI，因為它屬於 monitoring/reporting，而不是 source validation gate。

### `repo-06` Vault Health adapter

`repo-06` 是大型內容型儲存庫，因此不下載完整 archive，而使用與原 Vault Health workflow 對齊的 sparse read-only Git checkout。

Checkout 完成後：

- 保留本機 Git metadata，供唯讀 health inventory 使用。
- 移除所有 remote。
- CI 階段不再持有 private repo credential。

Adapter 只執行結構性、唯讀的 Vault Health gate，並壓制 private report body，不讓內容進入 Public log。

## Public log 政策

Private repository CI 的 stdout/stderr 會先寫入 runner 的暫存檔，不會預設直接印到 Public log。

Public summary 只包含：

- target alias
- adapter / package manager
- stage name
- PASS / FAIL / SKIP
- 失敗 stage 的 exit code

`INFRASTRUCTURE_ERROR` 的診斷可顯示 `CLIENT_PREFLIGHT_NONZERO`（portable 入口回傳非零）、`RUNNER_FAILURE`（已確認 Hub 備料或 checkout 失敗）或 `UNDETERMINED`（無法確認成因）。exit code 不能辨識是哪個子檢查失敗；診斷不改變 CI 結論。

要在本機重現單一 PR commit，可在已授權存取的私有環境執行以下合成範例，將變數換成自己的資料。這會建立沒有遠端及 base 歷史的本機基準；依目標鎖檔備料後，執行 registry 所指定的 portable 入口，完整輸出只留在本機。

```bash
source_repo=/path/to/local/checkout
head_commit=<完整的目標 commit>
workdir="$(mktemp -d)"
git -C "$source_repo" archive "$head_commit" | tar -x -C "$workdir"
git -C "$workdir" init -q
git -C "$workdir" -c user.name=local -c user.email=local@example.invalid add -A
git -C "$workdir" -c user.name=local -c user.email=local@example.invalid commit -qm baseline
cd "$workdir" && npm ci && bash -c '<registry 的 portableCiEntrypoint>'
```

`private-ci.yml` 另會上傳 `hub-stage-evidence-<alias>-attempt-<run_attempt>` artifact，內容只有 `stage-evidence.json`：schema version、public-safe alias、stage 名稱與 `PASS`／`FAIL`／`ADVISORY`／`SKIP` 狀態。失敗原因、private source、命令輸出、環境資料與 repository mapping 都不會寫入此檔；artifact 保留 30 天。禁止上傳 private source artifact；這是唯一允許的去敏 stage evidence artifact。

## GitHub Actions command-file 隔離

執行 private repository CI 時，會把下列 GitHub command files 改成 runner 暫存位置：

- `GITHUB_STEP_SUMMARY`
- `GITHUB_OUTPUT`
- `GITHUB_ENV`
- `GITHUB_PATH`

目的在避免 target tooling 直接把 private summary、output、environment mutation 或 PATH mutation 注入 Public orchestration job。

Cleanup 階段會刪除所有暫存 command files，最後只發布 Hub 自己產生的 sanitized summary。

## OpenSpec

目前主要變更：

- `openspec/changes/public-ci-automation-hub/` — Phase 1 唯讀 CI 復原與六倉 rollout。
- `openspec/changes/run-private-pr-heads/` — PR head 驗證與 commit status 回寫。
- `openspec/specs/private-change-detection/`（change 已歸檔於 `openspec/changes/archive/2026-09-25-automatic-private-ci-sweep/`）— 每 5 分鐘 private change detector 與 Hub-code regression trigger。

實作需同時遵守兩個 change 中的安全、遷移與驗證規則。
