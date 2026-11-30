## Why

GitHub Actions 帳務停用期間，repo-04 的 Hub portable 成功只屬 partial，無法證明 Ai-agent 全量 baseline。2026-11-29 使用者選擇在 Hub 執行現有 `ciEntrypoint` 的 strict 全量，不降低 baseline 判準。

## What Changes

- 規劃 Linux strict 工具、隔離環境與可驗證的檢查結果，保留 public log 邊界。
- 先以 shadow 與 portable 同次觀察，再依證據切換必要 stage；不可用或不適用不計 PASS。
- 協調 Ai-agent 配對 PR 調整執行與 evidence registry；本 change 不包含實作。

## Capabilities

### New Capabilities

無。

### Modified Capabilities

- `private-change-detection`：定義 repo-04 strict 全量證據、遷移與失敗邊界。

## Impact

影響 Hub private CI、bridge evidence 與 Ai-agent preflight／遠端證據設定；需要兩倉分開交付與順序協調。Linux 時間與成本待實測。
