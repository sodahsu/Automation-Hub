## 背景與邊界

參考 Hub origin/main `98d0e312fe10cc51864d80f269b195328489d2af` 與 Ai-agent origin/main `f98daeda94a7f702e0f2979f235287686875ea5d`。目前 `--portable` 亦設定 STRICT=1，但額外略過八項；strict 並非零 warning 或零 skip 的保證。此設計不宣稱 fixture 可證明個人電腦的真實同步狀態；任何全量等價定義及例外必須在實作前決定，不能靠重命名或調低 coverage 判準取得綠燈。

## 工具與環境盤點

| 項目 | 現況與 Hub 需求 |
| --- | --- |
| ShellCheck | preflight 缺少時會跳過，且現為 optional；Hub 全量須預先確認可執行，並辨識實際結果，缺少不得 PASS。 |
| OpenSpec | `npm ci` 安裝 repo 釘選 `@fission-ai/openspec` 1.7.0，優先 `node_modules/.bin`；strict 會檢查版本並驗證 changes/specs。 |
| jq | 部分 shell／同步檢查可能需要；runner 有無與版本未知，須探測並核對實際呼叫路徑，不能假定已安裝。 |
| Python | preflight 的 python-bin 預設要求可執行的 Python >= 3.11；Hub 部分其他 adapter 的 >= 3.10 不足以證明此要求。 |
| Node / npm | Hub 對 repo-04 setup-node 22；npm ci 使用 lockfile。確認 lockfile 與測試在 Node 22 可用，固定可重現版本。 |
| Semgrep | strict 呼叫 repo 規則與 baseline；現有 wrapper 缺工具回傳 77 會降為 warning，即使 strict 可能 exit 0。需安裝、驗證並實跑（腳本提示 1.187.0），缺失不得 full PASS。 |
| uv、pytest、numpy、Pillow、opencc | strict 的 dada-note 以 `uv run --no-project` 執行；缺 uv 為 required failure，需可重現依賴與供應鏈設定。 |
| Git、Bash、PowerShell | Git/Bash 必要；archive fallback 建立 synthetic git baseline，不等同真實歷史或分支。Claude picker Artifact 涉及 PowerShell runtime；Linux 可用性和 fixture 待驗證，不能默認已覆蓋。 |

不得把 runner 預裝視為證據。版本、依賴來源、網路與安裝失敗應 fail closed；安裝固定版本及依賴鎖定方案待配對 PR 驗證。

## strict／portable 與環境判定

以下為設計目標；(i) 實跑、(ii) 隔離 fixture 實跑、(iii) 不適用且非 PASS。未完成適用性與等價證明前，full 必須維持 unverified。

| 項目 | portable 現況 | Hub strict 判定 |
| --- | --- | --- |
| 一般 repo 靜態檢查、測試、OpenSpec | 執行 | (i) 目標 exact SHA 的 checkout 實跑；缺工具或 required failure 不得 PASS。 |
| Semgrep security scan | skip | (i) 裝工具與 repo 規則後實跑，不能接受缺工具的 77 warning。 |
| dada-note unit tests | skip | (i) 安裝 uv 和依賴後實跑。 |
| Claude picker Artifact compatibility | skip | (ii) 隔離 PowerShell／artifact fixture，證明 Linux 可執行且涵蓋預期契約；不可行則 (iii)，不算 PASS。 |
| Sync health：`~/.claude` symlink、rules、hooks、settings、記憶與多 profile | skip | (ii) 臨時 HOME 與多 profile fixture，檢驗同步邏輯；真實使用者主機狀態屬 (iii)，不可由 fixture 冒充 PASS。 |
| Obsidian vault 與記憶投影 drift | Sync health 一併 skip | (ii) 最小非機密 vault fixture 驗證檢查邏輯；真實 vault 現況為 (iii)，不算 PASS，且不得抓取私密內容到公開輸出。 |
| Codex home／多帳號同步狀態 | Sync health 一併 skip | (ii) 隔離 CODEX_HOME 與 profiles fixture；真實帳號現況為 (iii)，不算 PASS。 |
| codex-run Orca CODEX_HOME drift | skip | (ii) 實跑隔離測試與模擬 account homes；不聲稱真實 Orca 設定已驗證。 |
| Cross-repo file parity | skip | (i) 有經授權且 SHA 可追溯的 sibling 時實跑；否則缺少的 sibling 比對為 (iii)，不把現有 Ai-agent-only 退化結果算全量 PASS。 |
| Lab style-library sync | skip | (i) 有經授權且 SHA 可追溯的 Lab checkout 時實跑；缺失為 (iii)，不可把現有 clean skip 當 PASS。 |
| Skill sync state | skip | (ii) 以隔離 HOME 建置受控安裝 fixture 再實跑；真實 `~/.claude/skills` 為 (iii)。 |
| Base branch direct-commit guard | 執行 | (ii) 以獨立 git fixture 實跑 guard 測試；archive synthetic baseline 不能證明真實目標歷史或 branch，須另驗 exact SHA 與必要 git refs。 |

表列 (iii) 不得加進 PASS 計數；如果任何項目屬全量契約不可缺少的真實主機驗證，Hub 無法達成等價時須維持 partial/unverified，提出明確決策，不能自行放寬。現有 preflight 的 optional warning、內部 skip 及 exit 0 並不足以識別所有狀態；需要配對 PR 提供機器可驗證結果，或先證明每項結果可完整擷取，避免 aggregate stage 把 SKIP 包成 PASS。

## Hub 與 Ai-agent 契約

Hub `scripts/common/run-ci.sh` repo-04 目前從 registry 讀 `portableCiEntrypoint`，缺失不回退；建議切換後讀既有 `ciEntrypoint`（目前為 `bash scripts/preflight.sh --strict`），不新增 `hubCiEntrypoint` 避免第二個語義不明的入口。若 Linux 需要不同語義，先決定等價與 schema，再評估獨立欄位，不可自行改寫入口。

Hub `scripts/common/bridge-evidence.py` 的 `REQUIRED` 是 bridge 必要 stage 單一來源：repo-04 現為 `install` 和 `portable-ci-entrypoint`，且已在 `ENFORCED`。切換時原子地更新 `REQUIRED`、允許的 `STAGES`、實際 stage 與相關測試；Ai-agent 另有消費端 registry，兩者不是同一份設定。建議名稱 `ci-entrypoint`，並確認現有 artifact schema 相容。

Ai-agent `architecture/workflows.json` 的 repo-04 現為 `coverage: partial`、`requiredStages: [portable-ci-entrypoint]`；僅在等價證據與部署順序成立後由配對 PR 更新為 `ciEntrypoint` 與匹配的 strict stage。`hub_baseline_evidence.py` 使用設定的 coverage，並不自行比對命令；它要求 activity after SHA 等於本機 `origin/<integration>`、job 在 activity 後且最新已完成 success，並從同 run／attempt 取得唯一未過期 artifact；schema 僅 `schemaVersion: 1`、`target`、`stages`，每 stage 僅 `name`／`status`，所有消費端 requiredStages 必須 PASS，coverage 為 `ciEntrypoint` 才判 `hub-green`／`baseline-green`。artifact 無 SHA 欄位，現行以 activity 時間與 job 關聯推定；須配對驗證 checkout 的 exact SHA 綁定，避免在 activity 與取得 checkout 間發生競態。上傳失敗雖不改 job conclusion，仍無法證明 baseline green。不得只改 coverage 設定。

## 公開輸出與安全

Hub 是 public：沿用 `private-ci.yml` 隔離 GITHUB command files、遮罩 slug、private command stdout/stderr 暫存並清除；僅允許既有白名單 stage 名稱、狀態及安全摘要與單一 sanitized artifact。fixture、實際路徑、repo 私有內容、log、測試 failure 與 secrets 不得出現在 public logs、annotations、summary 或 artifact；安裝與 shadow 路徑同樣適用。以注入敏感字串的負向測試檢查所有輸出與清理。

## 遷移、成本與回滾

先保留 portable 為必要 gate，同一次 exact SHA 加 strict shadow，不讓 shadow 成功改變 baseline；shadow 失敗要可見且不可偽裝為 strict PASS，且不使現有 gate 假綠。至少觀察一輪同 SHA 的兩路結果、全量項目狀態、耗時與安全輸出；若 fixture／缺項尚無等價決議則繼續 shadow。切換前協調 Hub stage allowlist／REQUIRED、Ai-agent requiredStages 與 coverage 的相容窗口，任何中間缺證據均 unverified，不得先標 green。切換後嚴格以 strict 成功及完整證據作 gate。

Mac 約 3 分鐘為使用者提供的參考，Linux 執行時間、資源與費用均 unknown；記錄 setup、各 stage、總耗時、runner 規格與帳務分鐘，經實測決定 timeout 與成本。回滾 Hub 到 portable 必要 stage，並同步恢復 Ai-agent 的 partial 與 portable requiredStages；回滾期間缺證據一律 unverified，不能沿用 strict green。

## 待決事項

1. 真實主機／vault 與 sibling 缺席時，哪些驗證可由 fixture 證明同等 CI 契約？如不能，Hub 是否持續 partial，或另提供可信環境？不得降低 baseline。
2. 是否授權取得 sibling 的固定 SHA，以及 PowerShell、Semgrep、uv 的安裝與版本政策？
3. shadow 觀察一輪的接受標準、Linux timeout／成本上限與雙倉上線順序。
4. 如何以可驗證證據綁定 checkout exact SHA、明確呈現每項 SKIP／N/A 並維持既有公開 artifact 契約？
