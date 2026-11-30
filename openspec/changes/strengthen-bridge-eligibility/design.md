# Design

## 現況（事實）

| 位置 | 行為 |
| --- | --- |
| `run-ci.sh` `count_verifying_rows` / `write_summary` | 扣除 `setup_stages` 後，至少一個 `PASS*` 才不是 `UNVERIFIED`。只要「任一」檢查 stage 通過即算有效。 |
| `run-ci.sh` 一般 npm adapter | 有 `check:ci` 就只跑它；否則依序跑存在的 `lint`／`typecheck`／`test`／`build`，不存在者記 `SKIP`。 |
| `run-ci.sh` repo-03／04／05／06 | 各有專屬 adapter；stage 序列固定，任一必要 stage 失敗即中止。repo-03 另檢查 `check:ci` 是否存在。 |
| `bridge-evidence.py` `publish` | `verified = 非 SETUP、非 stale-fact-audit 的 PASS 至少一個`；`required` 只硬編 repo-03（package-json、package-lock、install、check:ci）與 repo-04（install、portable-ci-entrypoint）。 |

缺口：repo-01、repo-02 的一般 adapter 與 repo-05、repo-06 在 bridge 層沒有必要集合；一般 adapter 只要有任一 script PASS 就會 `PASSED`。

## 決策：必要集合放在哪裡

採「`bridge-evidence.py` 為單一強制點」。理由：它已是 status 結果的最終裁決者（`publish` 決定 `ci_outcome`，report job 據此寫 status），且資料來源是已驗證白名單的 evidence。`run-ci.sh` 不複製集合，避免兩份清單漂移；`run-ci.sh` 的 exit code 與 `UNVERIFIED` 判定維持現狀。

必要集合資料結構為 `REQUIRED: alias -> stage 名稱集合`（單一集合，不設 any-of 群組；D2 已刪除 `lint`+`typecheck`+`test` 替代組合）。常數 `ENFORCED` 在 enforce 期涵蓋全部 alias；warning 期曾只對 repo-03、repo-04 強制。必要清單不在 `run-ci.sh` 重複（D4）。

## 草案：每個 alias 的必要 stage 集合

Alias 與目標倉的對照屬非公開資訊，只在 runtime 提供。下表以 adapter 類型描述，並以本機 `architecture/repos.json` 與本機 package.json 交叉核對（核對結果不寫入公開規格）。

| Alias | adapter | 必要 stage（皆須 `PASS`） | 不計入必要 |
| --- | --- | --- | --- |
| repo-01 | 一般 npm | `check:ci` | `build`、setup stages |
| repo-02 | 一般 npm | 同 repo-01 | 同上 |
| repo-03 | 專屬 npm | `package-json`、`package-lock`、`install`、`check:ci`（沿用現有硬編） | — |
| repo-04 | 一般 npm + 專屬入口 | `install`、`portable-ci-entrypoint`（沿用現有硬編） | `local-git-baseline`、`package-manager` |
| repo-05 | Python 契約套件 | `unit-tests`、`candidate-contract`、`architecture-json`、`architecture-doc`、`openspec-strict` | — |
| repo-06 | Vault health | `skill-sync`、`health-unit-tests`、`metadata-normalizer`、`vault-health`、`followup-radar`、`hub-drift`、`index-drift`、`relation-health`、`memory-health`、`source-link-format` | `python-deps`（setup）、`stale-fact-audit`（advisory）、`claim-harvest`／`source-backlog`（schedule-only 的 `SKIP`） |

說明：

- repo-01／02 的 `build` 不列為必要：目標倉的 `check:ci` 已涵蓋，且本機盤點中並非每個 npm 倉都宣告 `build`。
- 本機盤點（`package.json` scripts，僅限 `check:ci`／`lint`／`typecheck`／`test`／`build`）顯示 repo-01／02 的候選目標倉都宣告了 `check:ci`。但 alias 對照不在本機，確切是哪兩個倉屬 Unknown，須由使用者在 runtime 確認（見決策點 D1）。
- 決策 D2（2026-11-29）：刪除「`lint`+`typecheck`+`test` 三者皆過」替代組合。沒有 `check:ci` 的目標倉在 enforce 期會是 `UNVERIFIED`，須先補 `check:ci`。
- 決策 D3：`build` 不列為必要。決策 D4：必要清單只集中在 `bridge-evidence.py`。決策 D5：先 warning 期、再 enforce 期。D1 已於 2026-11-30 runtime 確認，repo-01／02 皆宣告 `check:ci`。

## 影響清單：導入時哪些 alias 會由 PASSED 變 UNVERIFIED

2026-11-30 warning 期六倉 regression 第二次 attempt 的 sanitized evidence：

| Alias | Stage 與狀態 |
| --- | --- |
| repo-01 | `package-json` PASS、`package-manager` PASS、`install` PASS、`check:ci` PASS |
| repo-02 | `package-json` PASS、`package-manager` PASS、`install` PASS、`check:ci` PASS |
| repo-03 | `package-json` PASS、`package-lock` PASS、`install` PASS、`check:ci` PASS |
| repo-04 | `package-json` PASS、`package-manager` PASS、`install` PASS、`local-git-baseline` PASS、`portable-ci-entrypoint` PASS |
| repo-05 | `unit-tests` PASS、`candidate-contract` PASS、`architecture-json` PASS、`architecture-doc` PASS、`openspec-strict` PASS |
| repo-06 | `python-deps` PASS、`skill-sync` PASS、`health-unit-tests` PASS、`metadata-normalizer` PASS、`vault-health` PASS、`followup-radar` PASS、`stale-fact-audit` ADVISORY、`hub-drift` PASS、`index-drift` PASS、`relation-health` PASS、`memory-health` PASS、`source-link-format` PASS、`claim-harvest` SKIP、`source-backlog` SKIP |

六個 alias 的必要 stage 均為 `PASS`，基準缺口皆為 0，因此此輪預期無 `PASSED` 變為 `UNVERIFIED`。後續若必要 stage 缺失、`SKIP` 或 `ADVISORY`，原本通過的結果將降為 `UNVERIFIED`。Detector 週期成功並派送 repo-04，其後 evidence 的必要 stage 亦全為 `PASS`。

## 遷移方式

兩階段，各階段獨立 PR：

1. **Warning 期（已實作）**：`bridge-evidence.py` 計算必要集合缺口，只在 job summary 加一行 `Warning: required stages missing: <count> (<names>)`，並輸出 `required_missing_count`（只含計數與 stage 名稱）。僅在結果為 `PASSED` 或 `UNVERIFIED` 時顯示；`ci_outcome`、commit status、exit code 不變，evidence schema 不變。觀察至少一輪六倉 regression 與一個 detector 週期。
2. **Enforce 期**：缺口使 `ci_outcome` 為 `UNVERIFIED`（PR status `error`）。以常數 `ENFORCED` 切換，不新增 workflow input。D1 確認並完成基準盤點後實施。

若基準 evidence 顯示導入會使任一 alias 改變結果，該 alias 先修目標倉 scripts 或調整該 alias 的必要集合（需使用者批准），再進 enforce 期。

## 與既有行為的關係

- `outcome == FAILED`（有 `FAIL` stage）維持 `FAILED`，不降為 `UNVERIFIED`。
- `INFRASTRUCTURE_ERROR`、證據缺失或不一致維持原判定。
- 必要集合檢查只能把 `PASSED` 降為 `UNVERIFIED`，不會把任何結果升為 `PASSED`。
- evidence 的 `stage name` 白名單（`STAGES`）不變；必要集合內的名稱必須都在白名單內，測試要驗證。

## 取捨

- 每個必要集合都是 Hub 維護的第二份「目標倉應該跑什麼」的清單，與 repo-04 既有設計（入口由目標倉自己的 registry 宣告，Hub 不維護第二份）有張力。本變更接受這個成本，因為 Hub 無法信任目標倉自己宣告的內容（目標程式不當作可信證據，見 `SECURITY.md`）。repo-04 的入口仍由目標倉宣告，Hub 只要求 `portable-ci-entrypoint` 這個 stage 存在且 PASS。
- 不採「從目標倉讀必要清單」：那會讓被驗證的對象決定驗證標準。
