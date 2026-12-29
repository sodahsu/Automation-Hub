## Why

GitHub 偶爾建立了 bridge run 卻一直不建立 job，run 停在 `queued` 且不會自行恢復。此時 reservation 已是終態，detector 不會重派，PR 一直等不到 `automation-hub/private-ci`；現行人工復原只涵蓋 `pending` reservation，queued run 也無法重跑。

## What Changes

- 增加一種人工復原情境：條件全部成立時，維護者可對該 SHA 手動派工一次。
- README 補上查證、派工與確認步驟。
- 不改程式或 workflow；detector 仍不自動重派、不取代 reservation。

## Capabilities

### New Capabilities

無。

### Modified Capabilities

- `private-change-detection`：新增 bridge run 沒有建立 job 時的人工復原規則。

## Impact

只影響 `README.md` 與本 change 的規格。舊 run 之後若開始執行，依讀碼預期會因已有其他 run 的 status 而無法 claim；此行為未經實測。
