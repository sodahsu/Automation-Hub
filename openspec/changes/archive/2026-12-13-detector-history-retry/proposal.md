# Proposal

## Why

Hub workflow 歷史的暫時性 502 會中斷 detector，讓 PR 等待下一輪掃描；最近 100 次中有 14 次失敗，診斷指出皆為 502。

## What Changes

僅對 Hub private CI 的 workflow runs 清單和逐個 run 的 jobs 兩處 GET 增加有界重試；其他讀取、reservation 與所有寫入不變。重試失敗仍停止該輪，避免在歷史不完整時派工。

## Impact

不變更權限、去重、ownership、輸出隔離或 artifact schema；以離線故障注入驗證。
