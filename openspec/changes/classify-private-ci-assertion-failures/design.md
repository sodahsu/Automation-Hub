# 設計

## Context

proposal.md 說明問題；`private-change-detection` delta 規定結果與輸出契約。`run-ci.sh` 已將每個 target stdout/stderr 捕捉到 `${RUNNER_TEMP}` 的暫存 log，失敗時只輸出 Hub 產生的 stage／exit 診斷；`bridge-evidence.py` 會驗證並重寫 stage evidence v1，artifact 僅含 alias、stage 名稱、列舉狀態及既有經淨化的 preflight 欄位。repo-04 preflight 已有相同的暫存解析與白名單發布模式。

## Goals / Non-Goals

**Goals:**

- 沿用 runner-temp 暫存、Hub parser 驗證、固定欄位映射及既有 cleanup；不將 target 原始 stdout/stderr 傳給 GitHub command files。
- 將 assertion 證據及白名單原因集中在 `bridge-evidence.py`，讓 `run-ci.sh` 和 summary 使用相同的驗證結果。
- 維持 stage evidence v1； assertion 原因只進 sanitized job summary，不進 artifact、輸出檔或 commit status 描述。

**Non-Goals:**

- 不推定未採用證據契約的任何檢查結果，也不把一般 exit code 1–123 當作 assertion。
- 不改 private repository、workflow 權限、secrets、check 指令或 Hub 的現有 stage 集合。
- 不將原始輸出、子檢查名稱、資料列、計數或自由文字加入公開診斷。

## Decisions

1. **使用 Hub 定義的單行失敗證據。** Target 只在檢查已完成且 assertion 不成立時輸出 `HUB_CI_ASSERTION_V1:<CODE>`。Hub 只接受一行完整相符的紀錄、stage/code 白名單組合及 1–123 退出碼；只接受 `ASSERTION_FAILED` 通用代碼、`CANDIDATE_REVIEW_BY_EXPIRED`（`candidate-contract` 專屬）與 `METADATA_NORMALIZATION_FAILED`（`metadata-normalizer` 專屬）。exit 124／125、exit >=126、signal、timeout、錯誤格式、重複紀錄及沒有紀錄都不升格。相較直接分類 1–125，此法不會把 `npm ci` 網路問題或工具啟動錯誤誤報為 assertion；代價是目標 repo 未實作紀錄前仍會顯示 UNVERIFIED。
2. **所有公開原因都由 Hub 靜態映射。** `bridge-evidence.py` 驗證 tuple 後映射成固定繁中短句；例如 `candidate-contract` 的過期 reviewBy 代碼對應「候選目錄含已過期的 reviewBy 欄位」。不接受參數、額外欄位、動態文字或來自原始輸出的原因。unknown code 不分類。
3. **把暫存診斷與 stage evidence 分開。** 驗證後，Hub 以既有 runner-temp `ci-diagnostic.json` 記錄固定分類、stage、exit code、代碼；run-ci 的 stage row 只有 `FAIL`，因此 evidence v1 維持既有欄位。Bridge 再獨立驗證診斷與 stage row 一致、run outcome 為 FAILED 且無 Hub setup failure，才分類；摘要顯示 stage 加一行白名單原因。目標原始 log 仍在原步驟清除，diagnostic 依既有 cleanup 清除。
4. **Hub failure 優先且未知結果 fail closed。** 有 Hub setup／發布失敗時不得因 assertion marker 升格。若有任何 UNVERIFIED、diagnostic 缺失／損壞、stage 不一致或無效 evidence，維持既有 INFRASTRUCTURE_ERROR／UNVERIFIED 行為。保留 repo-04 preflight 的既有驗證路徑。

## Risks / Trade-offs

- [目標尚未輸出契約行時，已知 assertion 仍是 UNVERIFIED] → 只改 Hub 的本 change 不得假造證據；在回報列出 repo-05 與 repo-06 的配合事項。
- [目標錯誤地對環境失敗輸出 assertion code，會形成保守的 false failure] → 每個 code 對應固定語義、stage 專屬白名單及負向測試；協作 repo 的維護者必須只在 assertion 確定失敗後輸出。這不會建立 PASS 或隱藏 Hub failure。
- [原始輸出意外進入公開欄位] → 不插值原始行；注入 sentinel 測試 stdout、summary、artifact、annotation 及 workflow 輸出，並確認 stage evidence v1 沒有新欄位。

## Migration Plan

部署 Hub parser 後，尚未配合的 target 會維持既有 UNVERIFIED 行為。目標 repo 後續各自加入固定契約行並以自己的測試驗證；Hub 摘要會在解析證據有效且沒有 Hub failure 時顯示分類。若需回滾，移除 Hub assertion parser／判定及對應規格 delta，原始未驗證路徑仍有效，無須重寫或刪除歷史 artifacts。
