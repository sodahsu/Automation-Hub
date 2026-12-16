## ADDED Requirements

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

## MODIFIED Requirements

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
