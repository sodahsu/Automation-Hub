## ADDED Requirements

### Requirement: 每個 alias MUST 有必要 stage 集合，缺少時 MUST fail-closed

Bridge **MUST** 為 `repo-01`～`repo-06` 各自維護只含 public-safe stage 名稱的必要 stage 集合。整輪要成為 `PASSED`，集合內每個 stage **MUST** 為 `PASS`；缺少、`SKIP`、`ADVISORY` 或 `UNVERIFIED` 時結果 **MUST** 為 `UNVERIFIED`，PR status **MUST** 為 `error`。

#### Scenario: 各 alias 的必要集合

- **WHEN** 判定任一 alias 的結果
- **THEN** 必要集合 **MUST** 為下表（一般 npm adapter 滿足任一群組即可）
- **AND** 集合 **MUST NOT** 含 private repository 名稱，且名稱 **MUST** 全部屬於 stage evidence 白名單

| Alias | 必要 stage |
| --- | --- |
| repo-01、repo-02 | `check:ci`，或 `lint`、`typecheck`、`test` 三者 |
| repo-03 | `package-json`、`package-lock`、`install`、`check:ci` |
| repo-04 | `install`、`portable-ci-entrypoint` |
| repo-05 | `unit-tests`、`candidate-contract`、`architecture-json`、`architecture-doc`、`openspec-strict` |
| repo-06 | `skill-sync`、`health-unit-tests`、`metadata-normalizer`、`vault-health`、`followup-radar`、`hub-drift`、`index-drift`、`relation-health`、`memory-health`、`source-link-format` |

#### Scenario: 只有 lint 通過

- **WHEN** 一般 npm adapter 的 evidence 只有 `lint` 為 `PASS`，其餘為 `SKIP`
- **THEN** 結果 **MUST** 為 `UNVERIFIED`
- **AND** **MUST NOT** 為 `PASSED`
- **AND** PR 模式的 status **MUST** 為 `error`

#### Scenario: 一般 adapter 三項齊備

- **WHEN** 一般 npm adapter 沒有 `check:ci`，但 `lint`、`typecheck`、`test` 皆為 `PASS`，且沒有 `FAIL`
- **THEN** 結果 **MUST** 為 `PASSED`

#### Scenario: 缺少 typecheck

- **WHEN** 一般 npm adapter 沒有 `check:ci`，且 `lint`、`test` 為 `PASS`、`typecheck` 為 `SKIP`
- **THEN** 結果 **MUST** 為 `UNVERIFIED`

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

在 enforce 啟用前，bridge **MUST** 先以 warning 期運行：只在 job summary 標示必要 stage 缺口（stage 名稱與計數），且 **MUST NOT** 改變 `ci_outcome` 或 commit status。進入 enforce 期 **MUST** 以獨立變更進行，並以變更前基準 evidence 證明沒有非預期的結果改變。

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
