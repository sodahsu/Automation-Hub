# Enforce 六倉線上驗收紀錄（2026-12-01）

## 公開執行與範圍

六份去識別 JSON 收納於本目錄，來源為公開 Hub workflow run [#46575187910](https://github.com/sodahsu/Automation-Hub/actions/runs/46575187910) 的 artifacts；六個 artifact ID 依序為 repo-01 `15451763705`、repo-02 `15451397777`、repo-03 `15451664277`、repo-04 `15451417802`、repo-05 `15451808581`、repo-06 `15451919193`。該六倉 regression 在 #47 合併前執行，驗證 enforce 分支上的必要 stage；本紀錄另以合併後 run [#46662309200](https://github.com/sodahsu/Automation-Hub/actions/runs/46662309200) 和公開 Hub SHA `542b9f7ddb747c61a6be7d20b9600ae70410d1e2` 的證據做逐 alias 比較。比較資料是 `bridge-stage-comparison.json`，每個 alias 的 stage 名稱與 status 均一致、差異為空，必要 stage 合計 23/23 PASS。

## 逐 alias 比對

| Alias | 必要 stage | 必要 PASS | stage 名稱/status 比較 |
| --- | ---: | ---: | --- |
| repo-01 | 1 | 1/1 | 一致 |
| repo-02 | 1 | 1/1 | 一致 |
| repo-03 | 4 | 4/4 | 一致 |
| repo-04 | 2 | 2/2 | 一致 |
| repo-05 | 5 | 5/5 | 一致 |
| repo-06 | 10 | 10/10 | 一致 |
| **合計** | **23** | **23/23** | **六個 alias 均無差異** |

repo-06 的非必要 stage 維持 `stale-fact-audit=ADVISORY`、`claim-harvest=SKIP`、`source-backlog=SKIP`；這些狀態不算作必要檢查通過。六份收納 JSON 與公開 regression artifact 逐位元相同。這些結果支持 tasks.md 6.5：enforce 後六倉 regression 的必要 stage 全 PASS，對照 #47 regression 和 #48 合併後 run 的 stage 名稱/status 未見非預期改變。

## 尚未完成的線上驗收

合併後 detector 已成功，但沒有證據證明新版 detector 能成功派送新 PR、同 SHA 回寫狀態、取消時保留 pending，或對重複 dispatch 去重。因此 tasks.md 6.1、6.2、6.3 與 7.2 維持未完成，change 保持 active。此紀錄不把審查核准視為合併授權，也不構成歸檔核准。
