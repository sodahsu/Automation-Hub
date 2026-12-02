# Colab 政策核對與帳戶端 runbook（2026-12-02）

本紀錄是 #37 的官方政策證據與人工驗收步驟。官方頁面於 2026-12-02 擷取；政策不代表任何特定帳戶的訂閱、CU 餘額或可用資源。沒有登入 Google 帳戶、沒有執行帳戶操作、沒有付款，也沒有使用私人資料。

## 官方政策核對

| 核對項目 | 結論 | 分類與依據 |
|---|---|---|
| 互動式執行政策 | Colab 優先提供給正在 notebook 中主動編寫程式的使用者；運算資源不保證且會動態調整。因此本 PoC 定位為人工開啟、人工啟動的互動式實驗，不能承諾穩定 runner 或 24/7 接單。 | **FACT**：FAQ “Seems too good to be true?”、Resource Limits。使用者帳戶是否符合條件仍 **UNKNOWN**。 |
| 背景執行 | Colab Pro+ 使用者可在關閉瀏覽器分頁後繼續執行；Pro+ 有足夠 CU 時支援最多 24 小時連續程式執行。此為方案功能，不代表排程、喚醒、服務可用性或 24/7 保證。其他方案是否具同等背景執行能力：**UNKNOWN**（FAQ 只明確描述 Pro+）。 | **FACT**：Colab FAQ、Making the Most of your Colab Subscription。帳戶方案與權益 **UNKNOWN**。 |
| 閒置與最長 session | Colab 會在閒置時逾時，但閒置分鐘數未公開，且會隨服務狀況變化。免費層 notebook 最長 12 小時（依可用性與使用模式）；一般 paid / Pay As You Go 最長也可能為 12 小時；Pro+ 足額時最多 24 小時連續執行。runtime 可提早終止。 | **FACT**：FAQ “How long can notebooks run?” / “What are the usage limits?”；精確閒置門檻、帳戶實際 session 長度 **UNKNOWN**。 |
| GPU／TPU 可得性 | accelerator 型號與可用性會變動；免費層 GPU 存取受限，付費也仍 subject to availability。選到 GPU runtime 不等於 GPU 實際被程式使用。若 GPU 不可選或無法確認可用，依本任務授權記 `SKIP` 並以 CPU 為準；不加購、不反覆重試。 | **FACT**：FAQ “What types of GPU/TPUs are available?”、“I saw a message saying my GPU is not being utilized?”。此帳戶當下可選 accelerator **UNKNOWN**。 |
| CU 數量與重置／入帳 | 官方 FAQ 說 Google AI 計畫含月度 CU 配額；Google One 計畫 CU 依該計畫權益開始日每月入帳。Colab 原生 Pro/Pro+ 與 Google AI 計畫可同時存在，CU 加總，但兩種配額可能有不同入帳日期。Google AI 方案頁列出的權益依地區及方案而異。 | **FACT**：FAQ “Colab and Google AI plans”；Google AI plans。帳戶訂閱、目前 CU 餘額、下一次入帳日、單次實際 CU 消耗及餘額是否結轉／到期 **UNKNOWN**，需使用者本人查看 Colab Settings > Subscription / Colab paid products。 |
| 禁止用途 | 所有 managed runtime 禁止：非互動運算相關檔案託管／媒體服務／其他 web service、torrent/P2P、遠端 proxy、挖礦、DoS、密碼破解、多帳號規避限制、deepfake、以容器化規避反濫用政策。免費且 CU 餘額不為正時，另禁止 SSH/遠端桌面等遠端控制、主要繞過 notebook UI 的 web UI、棋類訓練、分散式運算 worker；可能無預警終止。條款另禁止分享帳戶、未授權存取及轉售／出租 Colab 存取權。 | **FACT**：Colab FAQ “Which activities are restricted in Colab?”；Colab Additional Terms of Service “Using Colab”。 |

## 官方來源

以下官方頁面均於 2026-12-02 擷取：

- [Colab FAQ（限制活動、資源限制、session、GPU/TPU、Google AI 計畫與 CU）](https://research.google.com/colaboratory/faq.html)
- [Making the Most of your Colab Subscription（Pro+ 背景執行、Pay As You Go）](https://colab.research.google.com/notebooks/pro.ipynb)
- [Google Colab Additional Terms of Service（帳戶使用與禁止轉售／分享）](https://research.google.com/colaboratory/tos_v6.html)
- [Google AI plans（依地區顯示方案與 Colab 權益）](https://one.google.com/about/google-ai-plans/)

### 明確標為 UNKNOWN 的帳戶或服務資料

- 使用者帳戶目前有效的 Google AI / Colab 訂閱種類與到期狀態。
- 使用者當前 CU 餘額、下一次配額入帳日期、未用 CU 是否結轉／到期。
- 使用者當下可選 GPU/TPU 型號與分配成功率。
- 每種 runtime 實際 CU 速率、一次實驗的扣點量、精確閒置逾時與本次 session 實際可持續時間。
- 除官方明確標示 Pro+ 外，其他方案背景執行的確切權益。

不對以上項目推測；runbook 只收集使用者在自己帳戶介面看到的最小化結果，不上傳帳戶截圖、識別資料或 notebook 私人內容。

## 使用者自行執行的 runbook

目標 notebook 是 #42 的合成資料 PoC：[`synthetic_markdown_index.ipynb`](https://github.com/sodahsu/Automation-Hub/blob/3b9fbe44bf86e130da35b0936dcd8412e71ce43e/experiments/colab/synthetic_markdown_index.ipynb)。它以記憶體內 120 篇合成 Markdown 為輸入，CPU 為預設、GPU 為選配；不讀取 Drive、本機檔案、私人 repo、憑證或私人知識庫。請只在你自己的 Colab 帳戶執行：

1. 開啟上述 notebook，先在 Colab 選單中確認 Runtime type 為 CPU / Hardware accelerator = None。不要登入或授權 Drive，不要改用私人輸入。
2. 在 Colab 帳戶介面（Colab paid products / Settings > Subscription）自行查看方案類別與開始／續期資訊、CU 餘額；只在本機記錄，不貼帳號、email、付款資訊或截圖到 repo、issue、PR、notebook output 或 log。若介面無 CU 欄位，寫 `UNKNOWN / not displayed`。
3. 執行 notebook 的所有 cells 一次。記錄開始與結束時間；如遇到模型載入、資源或依賴錯誤，只記錯誤類別，不複製環境路徑、完整 traceback 或任何憑證。
4. 如果 CPU 成功且 notebook 產生允許清單內的 synthetic-only report，記錄結果即可。不要開啟可選的 `SAVE_PUBLIC_REPORT` 匯出，除非你要保存該 synthetic-only 報告；不要把帳戶 UI 資料寫進報告。
5. CU 不足、GPU 不可選、runtime 中斷或錯誤時，停止該次驗收。GPU 是選配；若未立即可用，記 `SKIP`，不重試、不切換到付費、不加購 Pay As You Go。
6. 不需特意等待閒置逾時或測試長時間背景執行；只記錄執行期間是否被中斷。背景執行政策已由官方文件核對，是否具有該帳戶權益由使用者自行確認。

### 最小化記錄表

| 欄位 | 記錄值 |
|---|---|
| 測試日期（含時區） |  |
| Notebook revision | `3b9fbe44bf86e130da35b0936dcd8412e71ce43e` |
| 帳戶方案類別（只填 Free / Pro / Pro+ / Pay As You Go / Google AI plan / UNKNOWN；不記帳號） |  |
| Runtime 類型 | CPU / GPU / TPU / UNKNOWN |
| Session 長度（開始至完成／中斷；分鐘） |  |
| 是否被中斷 | No / Yes（只記可見的通用原因或 UNKNOWN） |
| CU 餘額測試前／後與變化 | 數值由使用者私下查看；不需要回傳餘額。如不願記數字，可只記 `decreased / unchanged / unavailable` |
| GPU 是否可得（僅當 UI 顯示） | Available / unavailable / SKIP / not checked |
| Notebook 結果 | PASS / FAIL / INTERRUPTED；僅記合成範例結果 |
| 公開可分享摘要（不含帳戶數值） |  |

**判讀：** CPU 合成 PoC 執行成功，只能證明該帳戶在該次 session 可手動使用 CPU Colab。GPU 不可得記 `SKIP`；一次實測不能推論穩定供應、持續性、下一次額度或排程能力。未有使用者端實測前，帳戶權益與 live 執行結論維持 **UNKNOWN**；Colab 不作穩定 GitHub Actions Runner 或 24/7 worker 的承諾。
