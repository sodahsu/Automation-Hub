## ADDED Requirements

### Requirement: Hub workflow 歷史讀取 MUST 有界重試暫時性錯誤

Detector **MUST** 僅對 Hub 自身 `private-ci.yml` workflow runs 清單 GET 與各 run 的 jobs GET，在 HTTP 5xx 或無回應的傳輸錯誤時最多嘗試三次，間隔依序為 2 與 5 秒；4xx **MUST NOT** 重試。其他讀取不受此規則影響，reservation 相關讀取 **MUST NOT** 因 API 失敗重試，所有 POST、PUT、PATCH **MUST NOT** 自動重試。

#### Scenario: 暫時性錯誤後恢復

- **WHEN** 上述任一歷史 GET 前兩次回應 502，第三次回應 200
- **THEN** detector **MUST** 使用成功回應繼續既有流程

#### Scenario: 歷史讀取未恢復

- **WHEN** 歷史 GET 的重試耗盡，或回應 4xx
- **THEN** detector **MUST** 記錄最後 HTTP code 與嘗試次數並以失敗結束
- **AND** 該輪 **MUST NOT** 派工
