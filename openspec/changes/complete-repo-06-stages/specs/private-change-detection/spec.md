## MODIFIED Requirements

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
