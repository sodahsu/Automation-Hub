# 補齊 repo-06 少跑的兩項檢查

## Why

repo-06 的 PR 檢查同時在私有 workflow 與 Hub 執行，重複耗用私有 Actions 分鐘。要改成只靠 Hub，Hub 必須先涵蓋原本會擋合併的每一項；目前少了入口檔同步與圖譜連結漂移兩項。使用者 2026-12-26 核准這項減量。

## What Changes

- repo-06 新增 `entry-sync` 與 `graph-link-drift` 兩個 stage，並列為必要。
- 不改其他 alias、權限、觸發方式與 log 處理。

## Impact

- `scripts/common/run-ci.sh`、`scripts/common/bridge-evidence.py`、`scripts/common/test-stage-evidence.sh`
- 還原：revert 本 PR。
