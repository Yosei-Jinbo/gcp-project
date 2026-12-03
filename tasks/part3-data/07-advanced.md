# 第3部 データ分析基盤 / 発展

> 出典: gcp-project-all.md 第3部「発展」D32、D33、D34

## このセクションのゴール

必須要件が関門3(2027-01-06)までに動いたうえで、余力があれば取り組む。継続的クエリでマイクロバーストの検出を Pub/Sub に書き戻し、BigQuery から Gemini を呼んで異常区間を要約し、大阪の副系へ切り替える手順を1回通す。いずれも任意で、合格条件には含まれない。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| D32 | 継続的クエリ | 発展 | 3h | なし(関門3以降) | D6、D10、D20 |
| D33 | 生成AIの関数 | 発展 | 2h | なし | D25 |
| D34 | リージョン切替 | 発展 | 6h | なし | D7、D14、D17、N3 |

工数は第3部の65hの外に置く。取り組むかどうかは、関門3の時点で必須要件と費用の残りを見て決める。

## 前提

- 必須要件 D1〜D31 が動いている。
- 費用の上限(00-common/04-cost-management.md)に余裕がある。D32 は予約、D34 は大阪側の重複リソースで費用が増える。

---

## D32 継続的クエリ

- 区分: 発展
- 想定工数: 3h
- 関門: なし
- 依存: D6、D10、D20

### 目的

BigQuery の継続的クエリで、直行経路の raw テーブル(D6)からマイクロバーストを検出し、結果を Pub/Sub に書き戻す。Dataflow(D10)と同じ検出を SQL で実現したときの違いを、設計判断「Dataflow、BigQuery サブスクリプション、継続的クエリの使い分け」の材料にする。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/data/continuous_query.tf | 予約、割り当て、出力先トピック、実行用サービスアカウント |
| sql/continuous/microburst_to_pubsub.sql | 継続的クエリ本体 |
| docs/data/continuous-query.md | 予約の大きさ、費用、D10 との比較 |

GCP 上のリソース:

- `google_bigquery_reservation`(Enterprise エディション以上、自動スケールの上限を小さく)
- `google_bigquery_reservation_assignment`(`job_type = "CONTINUOUS"`)
- `google_pubsub_topic`(`microburst-detected`、CMEK)
- 実行用サービスアカウントに、トピックへの `roles/pubsub.publisher`、raw の読み取り

### 詳細要件

- [ ] D32-R1 予約を作業する時間だけ作る。作業の最後に割り当てと予約を破棄する手順を docs/runbook.md に書く。
- [ ] D32-R2 クエリは `EXPORT DATA OPTIONS (format = 'CLOUD_PUBSUB', uri = 'https://pubsub.googleapis.com/projects/.../topics/microburst-detected') AS SELECT ...` の形にする。継続的クエリで使える SQL の制約(集計、ウィンドウ関数、結合の制限)を調べ、マイクロバーストの検出を、行ごとの条件(キュー長と ECN マーク数の閾値)で書けるかを判断する。区間の開始と終了を出すような状態を持つ検出は書けない場合があるので、書ける範囲で近似し、D10 との差を記録する。
- [ ] D32-R3 `bq query --continuous=true` で起動し、実行用サービスアカウントを指定する。
- [ ] D32-R4 書き戻したメッセージを購読して BigQuery に保存し、D10 の検出結果と注入区間の3者で突き合わせる。

### 受け入れ基準

- [ ] 生成器でバーストを注入すると、数秒〜数十秒で `microburst-detected` にメッセージが届く。
- [ ] 注入区間、D10、D32 の一致表がある。
- [ ] 作業後に予約と割り当てが0件である(`bq ls --reservation` 相当の確認)。

### 証拠

- docs/evidence/D32-pubsub-messages.txt、D32-compare.txt、D32-reservation-deleted.txt

### 注意点

- 継続的クエリは予約(スロット)が必須で、時間課金になる。課題書の費用の表に従い、自動スケールの上限を小さくして短時間で終える。

---

## D33 生成AIの関数

- 区分: 発展
- 想定工数: 2h
- 関門: なし
- 依存: D25

### 目的

BigQuery から Gemini を呼ぶ関数で、D25 が検知した異常区間ごとに、運用者向けの要約文を生成する。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/data/remote_model.tf | BigQuery の接続(`google_bigquery_connection`、`cloud_resource`)と、接続のサービスアカウントへの `roles/aiplatform.user` |
| dataform/definitions/ml/anomaly_summaries.sqlx | 要約の生成 |
| docs/data/genai-summary.md | プロンプト、出力例、費用、限界 |

### 詳細要件

- [ ] D33-R1 リモートモデルを `CREATE OR REPLACE MODEL ml.gemini REMOTE WITH CONNECTION ... OPTIONS (endpoint = '<モデル名>')` で作る(もしくは `AI.GENERATE` 系の関数を直接使う)。使うモデル名は、着手時点で東京リージョンから使えるものを確かめて決める。
- [ ] D33-R2 入力は異常区間1件につき1行にし、ジョブ、テナント、区間、ECN マーク率と CNP 率とキュー長の推移、同時刻の TTFT p90 を文字列にまとめてプロンプトに入れる。
- [ ] D33-R3 出力の形式(3文以内、原因の候補、確認すべき指標)を指示し、`temperature` を低くする。`max_output_tokens` で長さと費用を抑える。
- [ ] D33-R4 1回の実行で呼ぶ件数の上限(例: 50件)を `LIMIT` で設け、費用を記録する。
- [ ] D33-R5 VPC Service Controls の境界に Gemini Enterprise Agent Platform(`aiplatform.googleapis.com`)が含まれるか、境界のルールが要るかを確かめる。

### 受け入れ基準

- [ ] 異常区間ごとの要約文がテーブルに入り、注入区間の内容(どのジョブで、いつ、何が上がったか)と矛盾しない。
- [ ] 呼び出しの件数と費用が記録されている。

### 証拠

- docs/evidence/D33-summaries.txt、D33-cost.txt

### 注意点

- 要約文は検証できない主張を含みうる。数値は SQL で計算した値だけをプロンプトに入れ、生成文の数値を正としない。

---

## D34 リージョン切替

- 区分: 発展
- 想定工数: 6h
- 関門: なし
- 依存: D7、D14、D17、N3

### 目的

大阪(asia-northeast2)に副系を用意し、東京からの切替手順を1回通す。どのデータがどれだけ失われ、どれだけの時間で戻るか(RPO と RTO)を実測する。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/data/dr_osaka.tf | 大阪側のリソース(`var.enable_dr` で切り替え) |
| docs/runbook.md の「リージョン切替」節 | 切替と切り戻しの手順 |
| docs/data/dr-drill.md | 訓練の記録(時刻、RPO、RTO、手作業の箇所) |

### 詳細要件

- [ ] D34-R1 Cloud Storage(Iceberg の保管先、S5 の着地)をデュアルリージョン(`ASIA1` は東京と大阪の事前定義デュアルリージョン)にする。ターボレプリケーションを使うかを費用と RPO から決める。課題のロケーション制限(P4)と矛盾しないことを確かめる。
- [ ] D34-R2 BigQuery のデータセット複製(クロスリージョンのレプリカ)を、mart と staging に設定する。レプリカの昇格(プライマリの切替)手順を確かめる。CMEK を使っている場合、大阪側にも鍵が要ることを P6 と合わせて設計する。
- [ ] D34-R3 Dataflow は大阪のリージョンで同じ Flex テンプレートを起動する。Pub/Sub はグローバルなので、購読をそのまま読める。大阪のワーカー用サブネット(N1 の計画)と NAT、ファイアウォールが要る。
- [ ] D34-R4 Bigtable は大阪のクラスタを足したレプリケーションにするか、生成器で入れ直すかを決める。
- [ ] D34-R5 切替の訓練を1回通し、次を記録する。開始時刻、各手順の所要時間、切替後の最初のデータが mart に現れた時刻、失われた(または重複した)データの範囲、手作業になった手順。
- [ ] D34-R6 切り戻し(大阪から東京)も行い、全リソースを元の構成に戻してから大阪側を破棄する。

### 受け入れ基準

- [ ] 切替後、大阪の Dataflow が S1 を処理し、レプリカを昇格した mart に新しい行が入る。
- [ ] 切替前後で、正解との差分が説明できる範囲(切替の間に処理されなかった区間)に収まる。
- [ ] 訓練の記録に RPO と RTO の実測値がある。

### 証拠

- docs/evidence/D34-failover-timeline.md、D34-truth-diff.txt

### 注意点

- 大阪側に同じ構成を持つと費用が倍近くになる。訓練の日だけ作り、終わったら破棄する。
- VPC Service Controls の境界はリージョンに依らないが、大阪のサブネットとサービスを境界のプロジェクトに作ることを確かめる。
