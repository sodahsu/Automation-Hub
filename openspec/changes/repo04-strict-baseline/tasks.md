## 1. 決策與準備

- [ ] 確認真實主機狀態、fixture、sibling 與 full 等價邊界；無法證明者保持 partial。
- [ ] 盤點 Linux 工具版本及安裝方式、依賴鎖定、網路需求與權限；確認 exact SHA 與 git refs。

## 2. Ai-agent 配對 PR（另一個 repo）

- [ ] 實作可隔離 fixture 與逐項機器可驗證狀態，缺工具／未執行不能冒充 PASS；保留本機 strict 契約。
- [ ] 證明 checkout SHA、coverage 與必要 stages 的契約；切換時更新 `architecture/workflows.json`，必要時調整 evidence reader、schema 和測試；優先使用既有 `architecture/repos.json` 的 `ciEntrypoint`。
- [ ] 測試缺 Semgrep、ShellCheck、OpenSpec、uv，N/A、跳過、錯誤 SHA、過期／缺失／錯 attempt artifact 均不產生 full green。

## 3. Automation-Hub 實作與 shadow

- [ ] 增加依賴準備、隔離 fixture 與 strict shadow，保留 portable gate，同 SHA 執行並記錄各狀態。
- [ ] 更新 bridge allowlist、`REQUIRED` 與測試，依相容窗口切換至 `ci-entrypoint`；不能依 aggregate exit 0 認定所有項目通過。
- [ ] 對 public logs、annotations、summary、artifact 與失敗路徑注入假機密做洩漏與清理測試。
- [ ] 至少觀察一輪，記錄 Linux 耗時、runner、費用、兩路差異、全量等價與切換證據。

## 4. 驗收與回滾

- [ ] 驗證缺工具、required 失敗、N/A、missing stage、錯 SHA、失敗上傳、fixture 不成立皆不得產生 full PASS 或 baseline green。
- [ ] 驗證雙倉部署中間狀態與回滾 portable／partial 均 fail closed；記錄操作順序及證據。
