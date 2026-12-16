# 設計

## Context

proposal.md 說明問題；`private-change-detection` delta 規定結果與輸出契約。`run-ci.sh` 已將每個 target stdout/stderr 捕捉到 `${RUNNER_TEMP}` 的暫存 log，失敗時只輸出 Hub 產生的 stage／exit 診斷；`bridge-evidence.py` 會驗證並重寫 stage evidence v1，artifact 僅含 alias、stage 名稱、列舉狀態及既有經淨化的 preflight 欄位。repo-04 preflight 已有相同的暫存解析與白名單發布模式。

為讓維護者在嚴格維持公開零明文的前提下查看完整錯誤輸出，本設計在既有的白名單摘要之外新增第二層：於同一 step 內將所有 stage 原始 stdout/stderr 以維護者的後量子 `age` 公鑰（`age1pq1...`）串流打包加密，僅允許密文透過獨立 artifact upload step 離開 runner。

## Goals / Non-Goals

**Goals:**

- 沿用 runner-temp 暫存、Hub parser 驗證、固定欄位映射及既有 cleanup；不將 target 原始 stdout/stderr 傳給 GitHub command files。
- 將 assertion 證據及白名單原因集中在 `bridge-evidence.py`，讓 `run-ci.sh` 和 summary 使用相同的驗證結果。
- 維持 stage evidence v1；assertion 原因只進 sanitized job summary，不進 artifact、輸出檔或 commit status 描述。
- 僅以 SHA-256 驗證過的官方 `age` v1.4.0+ 與 repo 內公鑰檔（`config/ci-log-recipients.txt`）串流加密原始 stage 輸出為單一 `.age` 檔；所有明文在同一個 step 內清除。
- 任何收件者、下載、驗證或加密失敗均 fail closed：不上傳任何密文檔、不影響 CI PASS/FAIL 判定，僅在 summary 附加一行「加密日誌不可用」。
- 提供本機解密腳本 `scripts/common/decrypt-private-log.sh <run-id>`，確保解密明文只寫入 repo 以外的暫存目錄。

**Non-Goals:**

- 不推定未採用證據契約的任何檢查結果，也不把一般 exit code 1–123 當作 assertion。
- 不改 private repository、workflow 權限、secrets、check 指令或 Hub 的現有 stage 集合。
- 不將原始輸出明文、子檢查名稱、資料列、計數或自由文字加入公開診斷或公開 artifact。
- 不將私鑰存放在 repo 或 GitHub Actions secrets。

## Decisions

1. **使用 Hub 定義的單行失敗證據。** Target 只在檢查已完成且 assertion 不成立時輸出 `HUB_CI_ASSERTION_V1:<CODE>`。Hub 只接受一行完整相符的紀錄、stage/code 白名單組合及 1–123 退出碼；只接受 `ASSERTION_FAILED` 通用代碼、`CANDIDATE_REVIEW_BY_EXPIRED`（`candidate-contract` 專屬）與 `METADATA_NORMALIZATION_FAILED`（`metadata-normalizer` 專屬）。exit 124／125、exit >=126、signal、timeout、錯誤格式、重複紀錄及沒有紀錄都不升格。相較直接分類 1–125，此法不會把 `npm ci` 網路問題或工具啟動錯誤誤報為 assertion；代價是目標 repo 未實作紀錄前仍會顯示 UNVERIFIED。
2. **所有公開原因都由 Hub 靜態映射。** `bridge-evidence.py` 驗證 tuple 後映射成固定繁中短句；不接受參數、額外欄位、動態文字或來自原始輸出的原因。unknown code 不分類。
3. **把暫存診斷與 stage evidence 分開。** 驗證後，Hub 以既有 runner-temp `ci-diagnostic.json` 記錄固定分類、stage、exit code、代碼；run-ci 的 stage row 只有 `FAIL`，因此 evidence v1 維持既有欄位。Bridge 再獨立驗證診斷與 stage row 一致、run outcome 為 FAILED 且無 Hub setup failure，才分類；摘要顯示 stage 加一行白名單原因。
4. **Hub failure 優先且未知結果 fail closed。** 有 Hub setup／發布失敗時不得因 assertion marker 升格。若有任何 UNVERIFIED、diagnostic 缺失／損壞、stage 不一致或無效 evidence，維持既有 INFRASTRUCTURE_ERROR／UNVERIFIED 行為。保留 repo-04 preflight 的既有驗證路徑。
5. **固定版本與 SHA-256 的 `age` 安裝不影響 CI 判定。** `private-ci.yml` 以獨立 step（`continue-on-error: true`，且不納入 `HUB_SETUP_FAILED`）執行 `scripts/common/install-age.sh` 從 `FiloSottile/age` GitHub Release 下載 `v1.4.0` 壓縮檔，先比對內建 SHA-256 才解壓單一 `age` 執行檔並確認版本；不使用 `apt` 舊版。下載或雜湊驗證失敗時不產出執行檔，CI 繼續正常執行。
6. **同 step 串流加密與即刻清明文。** `run-ci.sh` 在啟用加密輸出時，於 `${RUNNER_TEMP}` 建立 `0700` 隔離目錄收集每個 stage（含 PASS、FAIL、UNVERIFIED、ADVISORY 與 `relation-health`）的原始 stdout/stderr，並先清除給子程序的加密環境變數；於 `EXIT` trap 內呼叫 `scripts/common/encrypt-private-log.sh`，先嚴格驗證收件者檔（僅允許合法 `age1...`／`age1pq1...` 公鑰）與 `age` 版本（>= v1.4.0），再以 `tar -czf - | age -R` 串流加密（不落地未加密 `.tar.gz`）至 `${RUNNER_TEMP}/encrypted-private-log/private-log.tar.gz.age`，檢查 `age-encryption.org/v1` 標頭後立即於同一個 trap 刪除所有明文暫存檔與目錄。
7. **雙重 fail-closed 閘門與 artifact 白名單擴充。** `bridge-evidence.py publish` 獨立驗證 `encrypted-log-status.txt` 為 `AVAILABLE`、目標 `.age` 檔位於受控路徑且以 `age-encryption.org/v1\n` 開頭；任一不符即刪除該檔、輸出 `encrypted_log_ready=false` 並在 summary 附加「加密日誌不可用」，但不影響 `ci_outcome` 或 `stage-evidence.json`。`Upload encrypted private log` step 僅在 `steps.publish.outputs.encrypted_log_ready == 'true'` 時執行，artifact 名稱以 `hub-private-log-` 開頭、`retention-days: 7`。`scripts/security/audit.py` 同步更新為雙白名單（stage evidence + age 密文），強制檢查路徑、retention 上限、fail-closed 條件、收件者公鑰格式與禁止私鑰前綴。
8. **本機解密工具隔離 repo 工作區。** `scripts/common/decrypt-private-log.sh <run-id>` 驗證 `run-id` 與 `age >= v1.4.0`，強制將輸出目錄建立於 repo 與 git root 之外的 `0700` 暫存目錄，用 `gh run download --pattern "hub-private-log-*"` 下載、以 `${HUB_CI_AGE_KEY:-$HOME/.config/ai-agent/hub-ci-age.key}` 解密、檢查 tar 路徑無目錄穿越後解壓，最後印出暫存目錄路徑並清除下載暫存檔。

## Risks / Trade-offs

- [目標尚未輸出契約行時，已知 assertion 仍是 UNVERIFIED] → 只改 Hub 的本 change 不得假造證據；在回報列出 repo-05 與 repo-06 的配合事項，同時維護者已可透過第二層加密日誌查看完整輸出。
- [目標錯誤地對環境失敗輸出 assertion code，會形成保守的 false failure] → 每個 code 對應固定語義、stage 專屬白名單及負向測試；協作 repo 的維護者必須只在 assertion 確定失敗後輸出。這不會建立 PASS 或隱藏 Hub failure。
- [原始輸出意外進入公開欄位或明文誤上傳為 artifact] → 公開摘要不插值原始行；串流加密不落地明文壓縮檔；`run-ci.sh` 與 `private_ci` step 皆設 EXIT trap 清除明文；`bridge-evidence.py` 上傳前重驗 `age-encryption.org/v1` 標頭並刪除異常檔；`audit.py` 鎖定精確 `.age` 路徑與 fail-closed `if` 閘門；離線測試以 sentinel 驗證密文與所有公開輸出均無明文。
- [GitHub Release 下載暫時失敗或公鑰設定錯誤] → `install_age` 不影響 `HUB_SETUP_FAILED`，所有錯誤 fail closed 不上傳並於 summary 顯示「加密日誌不可用」，不阻塞 CI 判定。
- [後量子金鑰需要新版 age] → runner 固定下載並 SHA-256 驗證 `v1.4.0`，本機解密腳本亦明確檢查 `age >= v1.4.0`。

## Migration Plan

部署本變更後：
- 第一層：尚未配合輸出契約行的 target 維持既有 UNVERIFIED 行為，待目標 repo 後續加入固定契約行。
- 第二層：只要 `config/ci-log-recipients.txt` 存在且 runner 成功下載驗證 `age` v1.4.0，所有透過 `private-ci.yml` 執行的 target 即自動上傳 7 天保留的 `hub-private-log-*` 密文 artifact；維護者本機備妥私鑰（預設 `~/.config/ai-agent/hub-ci-age.key`）與 `age >= v1.4.0` 即可用 `scripts/common/decrypt-private-log.sh <run-id>` 解密檢視。
- 回滾：移除第二層 workflow step、`config/ci-log-recipients.txt`、加解密腳本並還原 `audit.py` 與 `SECURITY.md`，不影響既有 stage evidence v1 或歷史 artifact。
