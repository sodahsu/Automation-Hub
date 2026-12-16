# 設計評估：dispatch reservation 的終態與 run 綁定

本文件是評估，不是實作核准。證據取自本 repo 於 base `3b6f718` 的檔案與行號，以及唯讀參考的 Ai-agent 消費端；沒有觸發任何 workflow、dispatch，也沒有寫入任何 commit status。凡未實測者標 `NOT_RUN`，無法由程式碼或文件確定者標 `Unknown`。

## 結論先行

1. **reservation 的寫入者是 Hub 的 detector，不是 Ai-agent。** Ai-agent 只是消費端。proposal 原先把兩者混在一起，已更正。
2. **「冒領」威脅的實際範圍比 proposal 設想的小。** 同一 alias 與 SHA 只能有一個 bridge run 取得執行權，這由 bridge 自己的 `automation-hub/private-ci` claim 與 concurrency 保證，與 reservation 無關。reservation 只負責 detector 端的重複派工去重。手動 run 冒領 reservation 影響的是歸屬與稽核，不影響 CI 結果的完整性。
3. **建議方案：detector 單一 owner，用 dispatch 200 回應的 `workflow_run_id` 驗證後，把 reservation 收成終態；bridge 不改。** 終態只代表「已確認派出一個可信 run」，不代表 CI 結果。這個方案取決於 live response 是否如文件所述（`NOT_RUN`），且消費端必須先改。
4. **Ai-agent 端 proposal 的第三點已過時。** `pr-merge-ready.sh` 已在 #1541 修正：reservation 不計入 CI 結果，登記 `prHead: true` 的 repo 還必須有 `automation-hub/private-ci=success`。剩下的跟進項目是讓消費端認得「終態 reservation」，見後文。

## 一、現行流程（Fact）

| 步驟 | 位置 | 行為 |
|---|---|---|
| 外部喚醒 | `detect-private-changes.yml:5-17` | `workflow_dispatch`（cron-job.org 每 5 分鐘）與 push 到 main 的 detector 檔案變更 |
| detector 單飛 | `detect-private-changes.yml:23-25, 31` | group `private-change-detector`、`cancel-in-progress: false`、`timeout-minutes: 10` |
| 去重 | `detect-private-changes.yml:297-313` | 該 SHA 已有 `automation-hub/private-ci` 或 `automation-hub/private-ci-dispatch` 任一筆就略過，不再派工 |
| 寫 reservation | `detect-private-changes.yml:315-324` | POST `pending`，context `automation-hub/private-ci-dispatch`，description `Dispatch reserved; not a CI result`，`target_url` 為 detector 自己的 run attempt URL |
| 讀後驗證 | `detect-private-changes.yml:326-360` | 最多讀 5 次，要求兩個 context 合起來恰好只有這個 reservation ID，且回應少於 100 筆；否則不派工 |
| 派工 | `detect-private-changes.yml:362-373` | payload 只帶 `target` 與 `sha`，不帶 reservation 任何識別。回應內文被 `rm -f` 丟棄（`:367`），只檢查 HTTP 2xx |
| bridge 取得執行權 | `private-ci.yml:79-137`、`bridge-evidence.py:177-198` | `resolve` job 對 context `automation-hub/private-ci` 做 claim：該 SHA 還沒有此 context 且是 attempt 1 才能 claim；重跑只允許同一 run 的較新 attempt |
| bridge 結果回寫 | `private-ci.yml:423-` `report` job | 只有持有 claim 的 attempt 才把 `automation-hub/private-ci` 從 pending 寫成 success、failure 或 error |
| reservation 終態 | 全 repo 搜尋 | **沒有任何程式寫第二筆 `automation-hub/private-ci-dispatch`。** 只有 `detect-private-changes.yml:250, 316` 這一處寫入 |

幾個直接結論：

- bridge 完全不讀 reservation（`bridge-evidence.py:8` 的 `CONTEXT` 只有 `automation-hub/private-ci`）。reservation 與 run 之間目前沒有任何程式層綁定，只有人讀得懂的 `target_url`。
- reservation 與 bridge claim 是兩個不同 context，所以 bridge 寫 `success` 不會讓 reservation 離開 `pending`。這就是「永遠 pending」的成因，不是漏寫，是設計上沒有人負責。
- GitHub 對每個 context 取最新一筆。因此對同一 context 追加一筆終態就能取代 pending，不需要刪除（status 無法刪除）。

### 消費端（Ai-agent，唯讀）

- `scripts/orca/pr-merge-ready.sh:129-132`：只有 context、state、description 三者全符（`pending` 加上精確 description）才略過；`has_ci_result` 不會被 reservation 設為 1。
- `scripts/orca/pr-merge-ready.sh:58-63, 134-139, 169-171`（#1541）：`hub_required_ctx` 有登記時，必須存在 `automation-hub/private-ci` 且為 `success`。`architecture/workflows.json` 對 repo-01 至 repo-05 登記 `prHead: true`，repo-06（ObsidianBook）為 `false`。
- `scripts/orca/delivery-advisory.sh:93-95`：另有一份相同的 `reserved()` 判斷，條件同樣含 `state == 'pending'`。
- `Ai-agent` 的 `ops.md` 記載 `gh pr checks --watch` 會因此永遠等待，所以另有 `pr-wait-gated.sh`。

**含意：** 若直接把 reservation 寫成 `success`，上述兩處判斷都不再略過它，`success` 會被當成 CI 結果。對 `prHead: true` 的 repo 還有 Hub 狀態把關；對 repo-06 與未登記 repo，若沒有其他 CI 結果，可能因此誤判 READY。**消費端必須先改，Hub 才能寫終態。**

## 二、跨 workflow 序列化分析

| workflow | concurrency | 位置 | 對本問題的行為 |
|---|---|---|---|
| detector | group 固定、不取消 | `detect-private-changes.yml:23-25` | 同時只有一個 detector 在跑，後來的 detector 排隊 |
| bridge（workflow 層） | PR 模式為 `private-ci-pr-{target}-{sha}`；無 `sha` 時為 `private-ci-run-{run_id}` | `private-ci.yml:33-35` | 同 alias 同 SHA 序列化；default 模式每個 run 一個獨立 group，不序列化 |
| bridge（`ci` job 層） | `private-ci-{target}[-{sha}]` | `private-ci.yml:154-156` | 同 alias 的 default 模式 CI 序列化；PR 模式同 SHA 序列化 |
| 其他（security-audit、validate-openspec） | 各自的 group，`cancel-in-progress: true` | `security-audit.yml:18-20`、`validate-openspec.yml:26-28` | 與 reservation 無關 |
| claude-0700-wake | 不取消 | `claude-0700-wake.yml:17-19` | 與 reservation 無關 |

逐項行為：

- **同 SHA 重跑（兩個 run 同時）：** 兩個 run 都進同一 workflow group，第二個排隊。第一個完成後第二個進 `resolve`，`status_gate` 在 `claim` 階段看到已有 `automation-hub/private-ci` 且 URL 不同，回傳 false，輸出 `SKIP`，不執行目標（`private-ci.yml:112-116`、`bridge-evidence.py:186-198`）。Fact（程式碼推論）；實際行為 `NOT_RUN`。
- **同 SHA 三個以上 run：** GitHub 文件載明同一 concurrency group 最多一個 running 與一個 pending，更早的 pending 會被取消，即使 `cancel-in-progress: false`。被取消的可能正是 detector 派出的那一個。此時 reservation 對應的 run 沒有任何效果，但 SHA 已被另一個 run 涵蓋。這是 reservation 永遠不可能 1:1 對應 run 的根本原因。`NOT_RUN`：需實機確認被取代的 run 的 conclusion 與出現時機。
- **取消：** 取消在 `resolve` 之前不留痕跡；取消在 claim 之後，`report` 的 `if: always()`（`private-ci.yml:426`）是否仍執行，`Unknown`（`NOT_RUN`）。依現行 spec，report 無法回寫時 pending 必須保留且不得視為通過（`private-change-detection/spec.md:152`）。
- **延遲：** bridge 排隊時間沒有上限。detector 的讀後驗證只等 reservation 可見（最多約 4 秒），不等 bridge 啟動。detector 每 5 分鐘一輪，若 bridge 排隊超過一輪，下一輪 detector 因 reservation 存在而略過（`:310-313`），不會重複派工。這正是 reservation 的設計目的。
- **手動 run：** `workflow_dispatch` 需要 Hub 的 write 權限，README 第 37 行明載這取決於 Hub 沒有其他有 write 權限的協作者，workflow 檔案本身沒有 `github.actor` 檢查。手動 run 帶同樣的 `target`、`sha` 即與 detector 派出的 run 同組競爭，結果同上：只有一個取得 bridge claim。
- **API 無 compare-and-swap：** commit status 只能追加。detector 與 bridge 寫的是不同 context，所以不會互相覆寫；同一 context 的多個 writer 才有「舊 attempt 覆寫新結果」風險。這是本設計限制 reservation 單一 writer 的原因。

**序列化結論：**

- 執行權的序列化由 bridge claim 加 concurrency 保證。離線測試（`scripts/common/test-bridge-evidence.sh:80-102`）以鎖模擬 workflow 序列化，驗證兩個 contender 只有一個取得 claim、取消後 pending 保留；它證明 claim 判斷邏輯，不證明 GitHub 真實的 concurrency 行為（後者 `NOT_RUN`）。
- reservation 與 bridge claim 之間沒有原子性，也不需要：兩者目的不同，且失敗方向都是 fail closed。proposal 把「跨 workflow 原子性」列為阻擋性問題，本評估的判斷是**不阻擋**，條件是 reservation 終態不被任何消費者當成授權或 CI 證據。
- 同一個 status context 若有兩個 writer 才需要序列化證明。把 reservation 限定給 detector 一個 writer，且 detector 本身單飛（`:23-25`），這個證明就成立。

## 三、候選方案比較

| 方案 | 排除手動 run／冒領 | 單一 owner 與終態 | 主要失敗模式 | 成本 |
|---|---|---|---|---|
| A0：維持現狀，只靠消費端略過 | 不處理；bridge claim 仍保證單一執行 | 無終態 | 原生 combined status 維持 pending；是否阻擋原生合併取決於 branch protection，`Unknown` | 0 |
| A1：reservation ID 當 workflow input | **不能。** input 可重播，且公開 Hub 的 run 頁面可能顯示 input（`Unknown`，`NOT_RUN`） | 無 | 手動 run 帶同一 ID 即冒領 | 低但無效 |
| A2：detector 用 200 回應的 `workflow_run_id` 驗證後寫終態（建議） | 能辨識「派出的 run 是哪一個」；不阻止手動 run，也不需要阻止 | detector 單一 writer，單飛；終態在派工當下寫，不等 CI | 200 未回傳或格式異常、讀後驗證失敗：保持 pending，不重送 | 中：detector 一處；消費端兩處 |
| A3：A2 加 bridge 唯讀核對自身 run ID | 能拒絕與綁定不符的 bridge run | 同 A2；bridge 只讀 | bridge 先於綁定啟動：需有界等待並 fail closed；與 README 的人工復原互斥，需另加「孤兒」判定 | 高：動到 bridge 核心 claim |
| A4：bridge 的 `report` 順手關掉 reservation | 無綁定 | 兩個 writer；違反單一 owner | 取消或 report 重跑時終態寫不到、無法補寫 | 中 |
| A5：合併成單一 `automation-hub/private-ci` context，由 bridge 接手 detector 的 pending | 取決於如何驗證 detector 的 pending | 單一 context，無孤兒 context | 動到 `status_gate` 的 claim 規則與其全部測試；dispatch 失敗留下的 pending 無 run 可重跑 | 高 |
| A6：Actions API 查詢進行中 run 取代 reservation | 無法取得 `sha` input（run API 不回傳 input）；把 `sha` 放進 run-name 會在公開 Hub 洩漏私有 SHA | 無 | 違反「不得公開私有 SHA」 | 不可行 |

### 為何建議 A2，不選 A3

- **A3 要防的威脅不存在於完整性層。** 手動 run 即使取得執行權，也走同一套 bridge claim 與 report，寫入同樣由 `PRIVATE_REPOS_STATUS_TOKEN` 簽出的 `automation-hub/private-ci` 結果。它擁有執行權時，結果是真實的 CI 結果。拒絕它沒有安全收益，只增加失敗面。
- **A3 與現行人工復原衝突。** README 第 149 行的復原流程是「孤兒 reservation 且查無 bridge run 時，人工 dispatch 同 SHA」。A3 的 bridge 會因 run ID 不符拒絕這種 run，需要再加「detector run 已結束且無綁定即視為孤兒」的判定，等於在 bridge 重新實作一套復原狀態機。
- **A3 觸及 `resolve` 的 claim 路徑，這是目前最嚴謹的一段**（有離線並發、取消、重跑測試）。為了解決「歸屬稽核」而動它，風險與收益不相稱。
- 威脅模型：README 第 37 行表明誰能手動 dispatch 取決於 Hub write 權限。有 write 權限者本來就能改 workflow 或 secrets 的使用方式，任何 reservation 綁定都擋不住惡意的 write 持有者。本設計對象是意外與競態，不是惡意協作者。這一點需在 spec 中明文，避免日後被誤讀為安全邊界。

### 為何不由 bridge 的 report 終結（A4）

detector 單飛且 `timeout-minutes: 10`（`:23-31`），bridge 的 `ci` job 最長 60 分鐘（`private-ci.yml:158`），detector 不可能等到 CI 結束。所以「detector 擁有終態」只能指「確認派工」這個時點，這剛好也是 proposal 已定義的語意（終態只代表 dispatch 完成）。要讓 reservation 追蹤 CI 完成，必須引入第二個 writer，同時失去 CAS 保證，這個代價沒有收益：CI 結果本來就由 `automation-hub/private-ci` 負責。

## 四、建議方案 A2 的細節

寫入序列（皆為 detector，皆為 `automation-hub/private-ci-dispatch`）：

1. 既有：reservation `pending`，description 為 `Dispatch reserved; not a CI result`，讀後驗證（`:315-360`）不變。
2. 既有：派工，改為保留回應內文。HTTP 必須是 200，且 `workflow_run_id` 為正整數，`html_url` 屬本 repo 的 run URL；否則停在 pending，不重送。
3. 新增：以 Hub token 唯讀 `GET /repos/{hub}/actions/runs/{workflow_run_id}`，核對 `path` 為 `.github/workflows/private-ci.yml`、`event` 為 `workflow_dispatch`、`head_branch` 為 `main`、`repository` 為本 repo。不符或查不到：停在 pending。
4. 新增：POST 終態到同一 context，`state: success`，description 為 `Dispatch confirmed; not a CI result`，`target_url` 為 `html_url`。
5. 新增：寫後以完整 statuses 讀回（沿用 `length < 100` 的完整性規則），確認該 context 最新一筆 ID 就是剛寫入的那一筆。失敗只記錄，不重送。

失敗模式與處置：

| 情況 | 結果 | 復原 |
|---|---|---|
| 200 回應遺失、HTTP timeout、204 | 維持 pending | 沿用 README 人工復原：先查有無原 bridge run |
| 回應格式異常、run 核對不符 | 維持 pending | 同上 |
| detector 在步驟 2 與 4 之間崩潰 | 維持 pending，但 run 已存在 | 人工以 run 清單核對；不得因時間相近推定歸屬 |
| 終態寫入成功但讀回失敗 | 終態可能已存在；不重送 | 人工讀完整歷史 |
| 同一 SHA 的 pending 與終態同秒寫入 | 消費端以 `createdAt` 取最新，同秒時順序 `Unknown` | detector 在步驟 4 前需保證時間戳晚於 reservation，或消費端改用 ID 排序；見下 |

所需前置與連動：

- **消費端先行（Ai-agent，跨 repo）：** `pr-merge-ready.sh:129` 與 `delivery-advisory.sh:93-95` 需改為：context 為 `automation-hub/private-ci-dispatch` 且 description 精確等於上述兩個固定字串之一時，不論 state 為 `pending` 或 `success` 都略過；`failure` 或 `error` 不略過。必須先合併消費端，再合併 Hub，否則 repo-06 與未登記 repo 可能把終態誤當成 CI 結果。
- **同秒排序：** `pr-merge-ready.sh` 以 `createdAt` 排序取每個 context 的最後一筆，`delivery-advisory.sh` 以 `updated_at` 或 `created_at` 比較字串。秒級時間相同時誰為最新是 `Unknown`。若消費端略過兩種 state，則同秒的任一順序都落在略過集合內，不影響判定，但這個前提必須進測試。
- **README 人工復原：** 終態保存了綁定的 run URL，復原改為先看該 URL，不必以時間推測；`pending` 的復原規則不變。
- **spec delta：** 需修改 `private-change-detection` 的「Detector reservation MUST 在派工前完成驗證」，加入終態與 `workflow_run_id` 驗證的要求。本 change 目前 `skip_specs: true`，進入實作前須移除並補 delta。

### 明確不做

- 不由 bridge 寫或改 reservation。
- 不自動重送任何 POST（沿用 spec 第 390 行）。
- 不在公開 artifact 或 log 保存私有 SHA、repo 名稱或對照表；`workflow_run_id` 與 run URL 屬公開 Hub 資料。
- 不新增 PAT scope。終態使用既有 `PRIVATE_REPOS_STATUS_TOKEN`（Commit statuses: write），run 核對使用 Hub 自己的 `github.token`。

## 五、live response 驗證：`NOT_RUN：需實機 dispatch 驗證`

已知（文件）：

- 官方 REST 文件列出 200 回應含 `workflow_run_id`、`run_url`、`html_url`，輸入上限 25 個屬性。
- GitHub changelog 2026-02-19 指出舊 API 版本需帶 `return_run_details` 才回 200，否則 204。第三方資料說 `2026-03-10` 版預設回 200，但對旗標是否移除說法互相矛盾。detector 已送 `X-GitHub-Api-Version: 2026-03-10`（`:222, 365`）。**實際 runtime 回 200 或 204 是 `Unknown`。**
- 現行 detector 只檢查 `^2[0-9][0-9]$`（`:369`），無法分辨 200 與 204，所以現有 log 無法回答這個問題。

驗證步驟（需使用者批准；只用一個拋棄式的私有 scratch repo、scratch token 與只印出 `echo` 的 no-op workflow，不得使用 Hub、private 目標 repo 或正式 PAT）：

1. **V1 回應形狀。** 對 scratch workflow 以 `X-GitHub-Api-Version: 2026-03-10` 送 `POST .../dispatches`（`curl -i`），記錄 HTTP code 與完整 body；再以 `2022-11-28` 帶與不帶 `return_run_details: true` 各一次。目的：確認 200 與 204 的實際條件。
2. **V2 可見性延遲。** 取得 `workflow_run_id` 後立即 `GET .../actions/runs/{id}`，每 0.5 秒重試至 30 秒，記錄第一次 200 的延遲與是否出現 404。目的：決定步驟 3 是否需要有界重試。
3. **V3 concurrency 取代。** 設相同的 group 與 `cancel-in-progress: false`，第一個 run 睡 120 秒，連續派三個 run；記錄第二、三個的 `status`、`conclusion`，以及被取代者的出現時機。目的：確認文件所載的 pending 取代行為。
4. **V4 重跑。** 對同一 run 做 Re-run all jobs，確認 `run_id` 不變、`run_attempt` 加一，URL 的 attempt 段位。
5. **V5 取消。** 在有 `if: always()` 的 job 之前取消 run，記錄該 job 是否仍執行。目的：回答前述取消行為的 `Unknown`。
6. **V6 status 排序。** 對 scratch commit 先寫 `pending`，再於同秒與次秒寫 `success`（同 context、同 description），讀 `commits/{sha}/statuses`、`status`、GraphQL `statusCheckRollup`，並跑 `gh pr checks`。記錄最新者判定與 combined state。
7. **V7 原生合併。** 在 scratch repo 開 PR，分別在 branch protection 有、無該 context 為 required 的情況下，觀察 pending 是否阻擋合併。目的：回答 A0 是否真的有成本。
8. **V8 公開面。** 在 scratch repo 設為公開時，確認 run 頁面是否顯示 `workflow_dispatch` inputs。目的：確認 A1 的 input 是否公開，並檢視現行 `sha` input 是否本來就公開（若是，這是獨立的既有議題，不在本 change）。

驗收證據需附 HTTP 狀態碼、時間戳與 run URL，且不得含任何私有名稱或 SHA。

## 六、仍為 Unknown 的項目

1. `2026-03-10` 版 dispatch 實際回 200 或 204；`return_run_details` 是否仍被接受。（V1）
2. `workflow_run_id` 對應的 run 在回應後多久可被 GET。（V2）
3. concurrency pending 取代時，被取代 run 的 conclusion 與可見性。（V3）
4. 取消時 `report` 的 `always()` 是否執行。（V5）
5. 同秒兩筆 status 的最新判定，以及 REST 與 GraphQL 是否一致。（V6）
6. 目標 repo 是否把 `automation-hub/private-ci-dispatch` 設為 required；未驗證前不能說 pending 一定阻擋原生合併。（V7，目標為私有 repo，本次無權也不應讀取）
7. repo-06 在 Ai-agent 登記為 `prHead: false`，但 Hub detector 仍會對它寫 reservation（`README.md:104`）；該 repo 是否另有其他 CI 結果，決定消費端漏改時的誤判風險。本次沒有讀取其設定。
8. 公開 Hub 的 run 頁面是否顯示 dispatch inputs。（V8）

**2026-12-16 觀察結果：** Ai-agent PR #1554（head `70a664cece3b`）上，reservation 於 15:02:39Z 寫 pending，15:02:41Z 寫終態 success「Dispatch confirmed; not a CI result」，15:05:58Z `automation-hub/private-ci` success；消費端 `pr-merge-gated.sh` 略過終態並判 READY。這證實第 1 項中「帶 `return_run_details` 回 200 並含可用 run id」的部分，並間接顯示 run 在回應後可於實作的有界重試內被 GET（確切延遲仍未量測）。其餘項目（204 對照、V2 延遲、V3、V5、V6、V7、V8）仍為 Unknown；實作 fail-closed，不阻擋歸檔，延後觀察。

## 七、驗收計畫（實作前置）

1. 消費端（Ai-agent）先以合成 fixture 覆蓋：pending 加精確 description、success 加精確 description、success 但 description 不符、failure、無 reservation、同秒兩筆、分頁。
2. Hub 以離線 fixture 覆蓋：200 且核對通過、204、格式異常、run 核對不符、讀後驗證失敗、重複 detector 輪次、已有終態不重寫。沿用 `test-bridge-evidence.sh` 的 fixture 風格。
3. 通過 V1 至 V8 的批准後 live 驗證，再核准實作。
4. 合併後觀察：新的 PR head 在 reservation 之後出現終態，且 `automation-hub/private-ci` 仍是唯一 CI 結果。
