# 第3部 データ分析基盤 / ストリーム処理

> 出典: gcp-project-all.md 第3部「ストリーム処理」D7〜D13

## このセクションのゴール

S1 と S2 を読む Apache Beam のストリーミングパイプラインを Dataflow で動かし、順不同・重複・最大10分の遅延を含む入力から、生成器の正解と完全に一致する集計を BigQuery に exactly-once で書く。フローの最新状態は Bigtable に、不正レコードは DLQ に送る。動いているジョブを、欠損も重複もなく入れ替えられる。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| D7 | パイプライン本体 | 必須 | 3h | 2(2026-12-23) | D1、D2、D3、N2、P5、P6 |
| D8 | イベント時刻の処理 | 必須 | 4h | 2(2026-12-23) | D7、生成器 |
| D9 | 重複排除 | 必須 | 2h | 2(2026-12-23) | D7 |
| D10 | 状態を持つ検出 | 必須 | 2h | 2(2026-12-23) | D7、D9 |
| D11 | 台帳との結合 | 必須 | 2.5h | 3(2027-01-06) | D4、D7 |
| D12 | 書き込み | 必須 | 2.5h | 2(2026-12-23) | D7、D17、D18、P8 |
| D13 | 無停止の入れ替え | 必須 | 2h | 3(2027-01-06) | D7〜D12 |

合計 約18h。

## 前提

- D1 のスキーマ、D2 のサブスクリプション、D3 の Kafka トピックがある。
- Dataflow のワーカー用サブネットが Shared VPC にあり、data-proc の Dataflow サービスエージェントとワーカー SA にサブネット利用権限がある(N2)。
- 生成器が、シード固定で「イベント列」と「正解の集計」を出力できる。正解の形式(ウィンドウ開始時刻、キー、値)を、このセクションの出力テーブルと同じ列で出すよう生成器側と合わせる。

## パイプラインの全体像

```
ReadS1 (PubsubIO) ──┐
                    ├─ ParseAndValidate ──(invalid)──> WriteInvalidToPubsub
ReadS2 (KafkaIO) ───┘          │
                               ▼
                       AssignEventTime (withTimestamps)
                               ▼
                       DedupByEventId (stateful)
                               ▼
                       EnrichWithLedger (D11)
             ┌─────────────────┼───────────────────┬──────────────────┐
             ▼                 ▼                   ▼                  ▼
     FlowBytesFixed10s   EcnCnpSliding1m     FlowSession        DetectMicroburst
             └─────────────────┴──────┬────────────┘                  │
                                      ▼                               ▼
                         WriteAggregatesToBigQuery           WriteBurstsToBigQuery
                         (Storage Write API, exactly-once)
                                      │
                         WriteLatestFlowStateToBigtable
```

S2 は同じパイプラインに入れるか、別ジョブにするかを D7-R2 で決める。

---

## D7 パイプライン本体

- 区分: 必須
- 想定工数: 3h
- 関門: 2(2026-12-23)
- 依存: D1、D2、D3、N2、P5、P6

### 目的

D8〜D12 の処理を載せる土台を作る。閉域(外部IPなし、専用SA、Shared VPC)で動くことを最初から満たす。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| pipelines/streaming/ | Beam のプロジェクト(Java なら Maven/Gradle、Python なら pyproject) |
| pipelines/streaming/src/.../TelemetryPipeline.(java\|py) | main。オプションの解釈と変換の組み立て |
| pipelines/streaming/src/.../options/TelemetryOptions | パイプラインオプション(入力、出力、許容遅延などを外から渡す) |
| pipelines/streaming/src/.../transforms/ | 変換ごとのクラス(下表) |
| pipelines/streaming/src/.../model/ | D1 の定義から生成した型 |
| pipelines/streaming/test/ | 単体テストと TestStream のテスト |
| pipelines/streaming/run_dataflow.sh | 起動スクリプト(E5 で Flex テンプレートに置き換える) |
| infra/data/dataflow.tf | ワーカーSA、IAM、一時バケット、ステージングバケット |

変換の名前(PTransform 名)は、D13 の update で名前の対応をとるために固定する。

| PTransform 名 | 役割 | 要件 |
| --- | --- | --- |
| ReadS1 | PubsubIO で s1-dataflow-sub を読む(`withIdAttribute` は使わず D9 で自前排除) | D7 |
| ReadS2 | KafkaIO で s2-inference-traces を読む | D7 |
| ParseAndValidate | 逆シリアライズと検証。失敗は invalid タグへ | D7、D12 |
| AssignEventTime | `event_time` をタイムスタンプにする | D8 |
| DedupByEventId | 状態とタイマーで重複排除 | D9 |
| EnrichWithLedger | ジョブ、テナントを付ける | D11 |
| FlowBytesFixed10s | 10秒固定ウィンドウのフロー別転送量 | D8 |
| EcnCnpSliding1m | 1分幅・10秒滑りのECN/CNP率 | D8 |
| FlowSession | フローのセッション | D8 |
| DetectMicroburst | 状態つき DoFn のバースト検出 | D10 |
| WriteAggregatesToBigQuery | Storage Write API で集計を書く | D12 |
| WriteLatestFlowStateToBigtable | フローの最新状態 | D12 |
| WriteInvalidToPubsub | 不正レコードを s1-invalid-records へ | D12 |

### 詳細要件

- [ ] D7-R1 言語を Java か Python に決める。決め方: KafkaIO の扱い(Java ネイティブ、Python は cross-language でJava拡張サービスが要る)、状態とタイマーの API、Storage Write API の exactly-once 対応、自分が D10 の DoFn を書きやすいか。
- [ ] D7-R2 S1 と S2 を1本のジョブにするか2本に分けるかを決める。観点: 入れ替え(D13)の単位、スケールの独立性、D11 の結合を共有するか、費用(ジョブごとに最低ワーカーが要る)。
- [ ] D7-R3 ワーカーの設定を固定する。`--region=asia-northeast1`、`--subnetwork=https://www.googleapis.com/compute/v1/projects/<net-host>/regions/asia-northeast1/subnetworks/<dataflow-subnet>`、`--no_use_public_ips`(Java は `--usePublicIps=false`)、`--service_account_email=<dataflow-worker SA>`、`--enable_streaming_engine`、`--dataflow_kms_key=<P6 の鍵>`。
- [ ] D7-R4 ワーカー SA の権限を最小にする。`roles/dataflow.worker`(data-proc)、各サブスクリプションの subscriber、Kafka の client、data-lake の対象データセットだけの `roles/bigquery.dataEditor`、Bigtable インスタンスの `roles/bigtable.user`、invalid トピックの publisher、一時バケットの objectAdmin。
- [ ] D7-R5 入出力先、許容遅延、ウィンドウ幅、状態保持期間をパイプラインオプションにし、コードに直書きしない。
- [ ] D7-R6 不正レコードの判定基準を決める(デシリアライズ失敗、必須値の欠落、負のバイト数、未来すぎる `event_time` など)。生成器が注入する不正レコードの種類と1対1で対応させる。
- [ ] D7-R7 自動スケールの上限 `--max_num_workers` を小さく(例: 3)置く。最適化は X2 で行う。
- [ ] D7-R8 カスタムメトリクス(Beam Metrics)を出す: 入力件数、不正件数、重複として捨てた件数、遅延データ件数。P10 のダッシュボードで使う。

### 受け入れ基準

- [ ] `gcloud dataflow jobs describe <job>` で状態が Running、`workerRegion` が asia-northeast1。
- [ ] ワーカー VM に外部IPがない(`gcloud compute instances list --filter="name~<job>"` の EXTERNAL_IP が空)。
- [ ] ジョブの SA が専用 SA であり、サービスアカウント鍵を使っていない。
- [ ] 生成器の1分ぶんの入力で、入力件数 = 正常件数 + 不正件数 になる(Beam Metrics で確認)。

### 証拠

- docs/evidence/D7-dataflow-job.txt: describe の出力と起動オプション
- docs/evidence/D7-job-graph.png: ジョブグラフ(X1、X2 で比較に使う最初の版)

### 関連する設計判断

- docs/adr/0310-beam-language-and-job-split.md

### 注意点

- 外部IPなしのワーカーは、Google API に Private Google Access か PSC で届く必要がある。サブネットの Private Google Access を N2 で有効にしておく。
- Kafka に届くには、ワーカーのサブネットから Kafka クラスタのサブネットへのファイアウォール許可(N9)が要る。

---

## D8 イベント時刻の処理

- 区分: 必須
- 想定工数: 4h
- 関門: 2(2026-12-23)
- 依存: D7、生成器

### 目的

順不同・遅延のある S1 を、イベント時刻で正しく集計する。遅れて届いたレコードが集計を訂正するようにし、最終結果を生成器の正解と完全に一致させる。合格条件「集計の正しさ」の中心。

### 作成するもの

| パス | 内容 |
| --- | --- |
| pipelines/streaming/src/.../transforms/FlowBytesFixed10s | 10秒固定ウィンドウ |
| pipelines/streaming/src/.../transforms/EcnCnpSliding1m | 1分幅・10秒滑り |
| pipelines/streaming/src/.../transforms/FlowSession | セッションウィンドウ |
| pipelines/streaming/test/.../EventTimeTest | TestStream による遅延・訂正のテスト |
| docs/windowing.md | ウィンドウ、トリガー、蓄積モードの一覧と出力の読み方 |

### 詳細要件

ウィンドウの設定値を次の表で固定する。値を変えるときは表と ADR を同時に直す。

| 変換 | キー | ウィンドウ | トリガー | 許容遅延 | 蓄積モード | 出力 |
| --- | --- | --- | --- | --- | --- | --- |
| FlowBytesFixed10s | 5タプル | `FixedWindows(10s)` | `AfterWatermark` + early `AfterProcessingTime(5s)` + late `AfterPane.elementCountAtLeast(1)` | 10分 | ACCUMULATING | フロー別の bytes 合計 |
| EcnCnpSliding1m | 5タプル(またはホスト) | `SlidingWindows(60s, every 10s)` | 同上(early は 10s) | 10分 | ACCUMULATING | ECN マーク率 = Σecn_marked / Σpackets(定義は用語集 D29 と一致させる)、CNP 率 |
| FlowSession | 5タプル | `Sessions(gap)` | `AfterWatermark` + late `elementCountAtLeast(1)` | 10分 | ACCUMULATING | 開始、終了、合計 bytes |

- [ ] D8-R1 `AssignEventTime` で `event_time` を要素のタイムスタンプにする。PubsubIO は `withTimestampAttribute` を使うか、本文から取り出して `WithTimestamps` で付けるかを決める。後者は `getAllowedTimestampSkew` の扱いに注意する。
- [ ] D8-R2 許容遅延は10分(生成器の遅延の上限と一致)。それを超えたレコードは捨てずに「遅延超過」としてカウントし、件数を Metrics と DLQ(または別テーブル)に残す。生成器の正解も同じ規則で作られていることを確認する。
- [ ] D8-R3 蓄積モードを決める。ACCUMULATING なら各ペインが「その時点の合計」を出し、下流は最新ペインで上書きする。DISCARDING なら下流で足し合わせる。BigQuery への書き方(D12)と合わせて決め、ADR に書く。
- [ ] D8-R4 出力に `window_start`、`window_end`、`pane_index`、`pane_timing`(EARLY/ON_TIME/LATE)、`is_final` 相当の列を付け、下流が最新の値を選べるようにする。
- [ ] D8-R5 セッションのギャップを決める。決め方: 生成器のフローの送信間隔の分布から、同一フロー内の最大の無通信時間より長く、別フローとつながらない長さ。
- [ ] D8-R6 スライディングウィンドウの出力量(1要素が6ウィンドウに入る)を見積もり、BigQuery の書き込み量と費用を確かめる。
- [ ] D8-R7 TestStream で次の4ケースを単体テストにする: (1) 順序どおり、(2) ウォーターマーク前の順不同、(3) ウォーターマーク後・許容遅延内の遅延(LATE ペインで訂正される)、(4) 許容遅延超過(捨てられ、カウントされる)。
- [ ] D8-R8 生成器の正解との突き合わせクエリを作る。BigQuery 側でキーとウィンドウごとに最新ペイン(`pane_index` 最大)を選び、正解テーブル(生成器の出力を `bq load` したもの)と FULL OUTER JOIN して差分0件を確認する。

### 受け入れ基準

- [ ] TestStream の4ケースがすべて通る(`mvn test` / `pytest`)。
- [ ] 重複率、順序入れ替え、最大10分の遅延を注入したシード固定の入力(例: 30分ぶん)を流し、ウォーターマークが入力の終わり+10分を超えたあとに、突き合わせクエリの差分が0件である。
- [ ] 同じシードで2回流して、最終結果が同一である。

突き合わせクエリの例:

```sql
WITH latest AS (
  SELECT * EXCEPT(rn) FROM (
    SELECT *, ROW_NUMBER() OVER (PARTITION BY flow_key, window_start ORDER BY pane_index DESC) AS rn
    FROM staging.flow_bytes_10s WHERE run_id = @run_id)
  WHERE rn = 1)
SELECT COUNT(*) AS diff
FROM latest l FULL OUTER JOIN truth.flow_bytes_10s t
  ON l.flow_key = t.flow_key AND l.window_start = t.window_start
WHERE t.run_id = @run_id AND (l.flow_key IS NULL OR t.flow_key IS NULL OR l.bytes != t.bytes);
```

### 証拠

- docs/evidence/D8-teststream.txt: テストの実行結果
- docs/evidence/D8-truth-match.md: 注入した条件(シード、重複率、遅延分布)、突き合わせクエリ、差分0件の結果

### 関連する設計判断

- docs/adr/0311-windowing-trigger-accumulation.md

### 注意点

- 率(ECN マーク率など)は、ウィンドウ内の比の平均ではなく、分子と分母の合計の比で出す。正解の定義と一致しないと差分が消えない。
- 浮動小数の比較は丸め桁を決める。正解側と同じ桁で丸める。
- Streaming Engine では、ウォーターマークは Pub/Sub のバックログの最古時刻から推定される。生成器が過去時刻で送ると、ウォーターマークの進み方が想定と違うことがある。

---

## D9 重複排除

- 区分: 必須
- 想定工数: 2h
- 関門: 2(2026-12-23)
- 依存: D7

### 目的

生成器が注入する重複と、Pub/Sub の at-least-once による重複を、イベントIDで取り除く。組み込みの `Deduplicate` 変換を使わず、状態とタイマーで自分で書いて仕組みを理解する。

### 作成するもの

| パス | 内容 |
| --- | --- |
| pipelines/streaming/src/.../transforms/DedupByEventId | キーを event_id にした状態つき DoFn |
| pipelines/streaming/test/.../DedupTest | 重複と遅延重複のテスト |

### 詳細要件

- [ ] D9-R1 要素を `KV<event_id, record>` にし、`DoFn` に `ValueState<Boolean> seen` と `Timer expiry`(イベント時刻のタイマー)を持たせる。
- [ ] D9-R2 初回は `seen=true` にして出力し、タイマーを `element_timestamp + 保持期間` に設定する。2回目以降は捨て、捨てた件数を Metrics に出す。
- [ ] D9-R3 保持期間を決める。決め方: 重複が届きうる最大の時間差 = 許容遅延10分 + 生成器が注入する重複の最大間隔 + Pub/Sub の再配信の余裕。例: 15分。根拠を ADR に書く。
- [ ] D9-R4 タイマーはイベント時刻(`TimeDomain.EVENT_TIME`)で設定する。処理時刻にした場合との違い(ウォーターマークが止まったときに状態が消えるか)を ADR に書く。
- [ ] D9-R5 タイマー発火で状態を `clear()` する。状態が無限に増えないことを、ジョブの状態サイズの推移で確かめる。
- [ ] D9-R6 イベントIDの空間がキーとして十分分散することを確かめる(偏りは X1 で扱う)。

### 受け入れ基準

- [ ] 単体テスト: 同じ event_id を3回(うち1回は8分遅れ)入れて、出力が1件である。保持期間より後に届いた同じ event_id は「遅延超過」として扱われる(D8-R2 と同じ規則)。
- [ ] 重複率を例えば 5% にした入力で、Dataflow 経路の `COUNT(DISTINCT event_id) = COUNT(*)` が成り立ち、件数が正解の一意件数と一致する。
- [ ] 捨てた重複件数の Metrics が、生成器が注入した重複数とおおむね一致する(Pub/Sub の再配信ぶんだけ多い)。

### 証拠

- docs/evidence/D9-dedup.md: 注入した重複数、Metrics、BigQuery の件数

### 関連する設計判断

- docs/adr/0312-dedup-state-retention.md

### 注意点

- `withIdAttribute` を使えば Pub/Sub 側の重複排除もできるが、生成器が注入する「本文が同じ別メッセージ」は消えない。役割の違いを ADR に書く。

---

## D10 状態を持つ検出

- 区分: 必須
- 想定工数: 2h
- 関門: 2(2026-12-23)
- 依存: D7、D9

### 目的

キュー長と ECN マーク数から、マイクロバースト区間を状態つき DoFn で検出する。生成器が注入した区間と一致させる(合格条件「検出の一致」)。第6部モデル A の正解ラベルにもなる。

### 作成するもの

| パス | 内容 |
| --- | --- |
| pipelines/streaming/src/.../transforms/DetectMicroburst | 状態つき DoFn |
| pipelines/streaming/test/.../MicroburstTest | 区間の開始、継続、終了、遅延のテスト |
| docs/microburst-definition.md | 検出規則(閾値、最小継続時間、終了条件)。生成器と共有する |

### 詳細要件

- [ ] D10-R1 検出規則を文書で定義する。例: キー=ホスト(またはスイッチポート)、`queue_depth >= Q` かつ `ecn_marked >= E` の観測が `T_min` 以上続いたら開始、`T_end` の間条件を満たさなければ終了。閾値は生成器の注入設定と一致させる。
- [ ] D10-R2 状態を設計する。`ValueState<BurstState>`(開始時刻、最後に条件を満たした時刻、ピークのキュー長、観測数)、`BagState` または `OrderedListState` で順不同の要素をバッファする、`Timer`(終了判定用のイベント時刻タイマー)。
- [ ] D10-R3 順不同への対処を決める。案1: `OrderedListState` に入れ、ウォーターマークに追いついたところまで時刻順に処理する。案2: 一定時間バッファしてソートする。遅延10分の入力で検出結果が変わらない方を選ぶ。
- [ ] D10-R4 出力は区間1件につき1行(`host_id`、`burst_start`、`burst_end`、`peak_queue_depth`、`samples`)。D12 で BigQuery の `staging.microbursts` に書く。
- [ ] D10-R5 状態の後始末: 区間終了でクリアし、キーが来なくなっても状態が残らないようガベージ用のタイマーを置く。

### 受け入れ基準

- [ ] 単体テスト: 区間の開始・終了、短すぎる山(`T_min` 未満)を検出しない、順不同で届いても同じ区間になる。
- [ ] 生成器が注入した区間(正解)と `staging.microbursts` を突き合わせ、区間の数と開始・終了時刻が一致する(許容誤差を観測間隔以内と定義する)。

### 証拠

- docs/evidence/D10-microburst-match.md: 正解区間と検出区間の一覧と差分

### 関連する設計判断

- docs/adr/0313-microburst-detection-state.md

### 注意点

- Python SDK は `OrderedListState` がない(または限定的)。D7-R1 の言語選択に影響する。
- D25(BigQuery ML の異常検知)も同じ区間を拾う必要があるので、検出規則の文書を D25 から参照する。

---

## D11 台帳との結合

- 区分: 必須
- 想定工数: 2.5h
- 関門: 3(2027-01-06)
- 依存: D4、D7

### 目的

S1 と S2 に、S3 のジョブ台帳から「どのジョブ、どのテナントの通信か」を付ける。台帳は CDC で更新されるので、更新が結合結果に反映されるようにする(合格条件「CDC」の後半)。

### 作成するもの

| パス | 内容 |
| --- | --- |
| pipelines/streaming/src/.../transforms/EnrichWithLedger | 結合の実装 |
| pipelines/streaming/test/.../EnrichTest | 台帳更新前後の結合テスト |

### 詳細要件

- [ ] D11-R1 方式を2案で比較し、1つを選ぶ。

| 観点 | 定期更新のサイド入力 | 外部ストア参照 |
| --- | --- | --- |
| 実装 | `GenerateSequence`/`PeriodicImpulse` で N 分ごとに BigQuery(D4 の複製先)を読み、`View.asMap` | DoFn の `@Setup` でクライアントを作り、要素ごとに参照(キャッシュつき) |
| 参照先 | BigQuery の台帳テーブル | Bigtable / Cloud SQL / BigQuery |
| 鮮度 | 更新周期 + Datastream の鮮度 | キャッシュ TTL + Datastream の鮮度 |
| 台帳の大きさ | ワーカーのメモリに乗る大きさまで | 大きくてもよい |
| 費用 | 周期ごとの BigQuery 読み取り | 参照ごとの呼び出し |
| 再現性 | 周期の境目で結果が揺れる | TTL の境目で揺れる |

- [ ] D11-R2 結合キーを決める。S1 は5タプルとホストから job_id を引く(台帳に「ジョブが使うホスト・期間」を持たせる)、S2 は `tenant_id`/`job_id`。台帳のスキーマ(generator/sql/s3_schema.sql)をこの結合に合わせて設計する。
- [ ] D11-R3 台帳に見つからない要素の扱いを決める(`job_id = NULL` で通す、別出力にする)。捨てない。
- [ ] D11-R4 更新周期(またはキャッシュ TTL)を決める。決め方: マート (c) で「台帳更新から何分で反映されればよいか」と費用。
- [ ] D11-R5 削除された台帳行の扱いを決める(D4 の書き込みモードと合わせる)。

### 受け入れ基準

- [ ] 単体テスト: 台帳を差し替えると、それ以降の要素に新しい値が付く。
- [ ] Cloud SQL でジョブのテナントを変更すると、Datastream の鮮度 + 更新周期のあとに、BigQuery の集計に付くテナントが変わる。時刻つきで記録する。

### 証拠

- docs/evidence/D11-ledger-update-effect.md: 更新前後のクエリ結果と反映時間

### 関連する設計判断

- docs/adr/0314-ledger-enrichment-method.md

### 注意点

- 定期更新のサイド入力はグローバルウィンドウで作り、メインのウィンドウと対応させる書き方に注意する(Beam の "slowly updating side input" パターン)。
- 正解との一致(D8)を検証するときは、台帳を固定した状態で行う。台帳が動くと正解がぶれる。

---

## D12 書き込み

- 区分: 必須
- 想定工数: 2.5h
- 関門: 2(2026-12-23)
- 依存: D7、D17、D18、P8

### 目的

集計を BigQuery に exactly-once で書き、フローの最新状態を Bigtable に書き、不正レコードを DLQ に送って P8 の再処理ワーカーに渡す。

### 作成するもの

| パス | 内容 |
| --- | --- |
| pipelines/streaming/src/.../transforms/WriteAggregatesToBigQuery | BigQueryIO(Storage Write API) |
| pipelines/streaming/src/.../transforms/WriteLatestFlowStateToBigtable | BigtableIO |
| pipelines/streaming/src/.../transforms/WriteInvalidToPubsub | PubsubIO で s1-invalid-records へ |
| infra/data/bigquery_staging.tf | 出力先テーブル(D17 の設計に従う) |
| k8s/workers/reprocessor/ | P8 の再処理ワーカー(読む側。仕様は part1 の P8/P9) |

出力先テーブル:

| テーブル | 書く変換 | 備考 |
| --- | --- | --- |
| staging.flow_bytes_10s | FlowBytesFixed10s | ペインごとに1行 |
| staging.ecn_cnp_1m | EcnCnpSliding1m | 同上 |
| staging.flow_sessions | FlowSession | 同上 |
| staging.microbursts | DetectMicroburst | 区間ごとに1行 |
| staging.inference_traces | S2 の正規化済みレコード | テナント付き |
| staging.late_records | 許容遅延超過 | 件数の検証用 |

### 詳細要件

- [ ] D12-R1 BigQueryIO を `Method.STORAGE_WRITE_API` にし、exactly-once にする。Java は `withMethod(STORAGE_WRITE_API)` と `withTriggeringFrequency`(例: 5〜10秒)、`withNumStorageWriteApiStreams`(または自動シャーディング)を設定する。X2 で at-least-once(`STORAGE_API_AT_LEAST_ONCE`)と比べる。
- [ ] D12-R2 書き込み失敗の行(スキーマ不一致など)を `getFailedStorageApiInserts()` で受け、DLQ テーブルか invalid トピックに送る。捨てない。
- [ ] D12-R3 出力テーブルは追記にし、最新ペインの選択は下流(Dataform の staging→mart、または突き合わせクエリ)で行う。CDC 書き込み(`UPSERT`)を使う案と比較して ADR に書く。
- [ ] D12-R4 Bigtable の書き込みは D18 の行キー設計に従う。`Mutation` は SetCell(セル時刻 = ウィンドウ終了時刻)にし、同じセルへの再書き込みが冪等になるようにする。
- [ ] D12-R5 不正レコードは、元のバイト列、エラー種別、受信時刻を属性につけて s1-invalid-records に publish する。再処理ワーカーが修正可能なもの(例: 単位の誤り)を直して s1-flow-records に戻し、直せないものを保管する(仕様は P8)。
- [ ] D12-R6 再処理で戻ったレコードが二重計上されないこと(event_id が同じなので D9 で排除される、あるいは初回は invalid で集計に入っていない)を説明できるようにする。

### 受け入れ基準

- [ ] D8 の突き合わせが、ワーカーを途中で1台削除(または `gcloud dataflow jobs update-options` で台数変更)しても差分0件のまま。
- [ ] 不正レコードを100件注入すると、s1-invalid-records に100件届き、再処理ワーカーが処理する。P9 の HPA が未配信数に応じて Pod を増やす。
- [ ] Bigtable で `cbt read <table> prefix=<tenant>#` を実行すると、直近のフロー状態が返る。

### 証拠

- docs/evidence/D12-exactly-once.md: 台数変更をはさんだ突き合わせの結果
- docs/evidence/D12-invalid-reprocess.txt: 注入数、DLQ 件数、再処理件数、HPA のレプリカ数の推移

### 関連する設計判断

- docs/adr/0315-delivery-semantics.md(第3部の設計判断「exactly-once と at-least-once + 下流重複排除」。08-design-decisions.md と共有)

### 注意点

- exactly-once の Storage Write API は、ストリーム数と commit 間隔で費用と鮮度が変わる。X2、X8 で数値を取る。
- Bigtable は1ノードで時間課金。作業日だけ作る。

---

## D13 無停止の入れ替え

- 区分: 必須
- 想定工数: 2h
- 関門: 3(2027-01-06)
- 依存: D7〜D12

### 目的

動いているジョブのコードを、欠損も重複もなく入れ替える。互換性のある更新(update)と、ドレインしてからの再起動を、それぞれ1回ずつ通す。手順は E5 で自動化する。

### 作成するもの

| パス | 内容 |
| --- | --- |
| docs/runbook.md の「Dataflow の入れ替え」節 | 2通りの手順 |
| pipelines/streaming/update.sh | update の起動(`--update`、`--transformNameMapping`) |
| pipelines/streaming/drain_and_restart.sh | ドレイン、完了待ち、新ジョブ起動 |
| pipelines/streaming/transform_name_mapping.json | 名前を変えた変換の対応表 |

### 詳細要件

- [ ] D13-R1 互換性のある更新: 例として、D7-R8 のメトリクス追加や DoFn 内部の修正を行い、同じジョブ名で `--update` を付けて起動する。変換名を変えた場合は `--transformNameMapping='{"OldName":"NewName"}'` を渡す。
- [ ] D13-R2 update の前に互換性チェックを通す。Dataflow は起動時に互換性を検査し、不一致なら更新を拒否する。拒否された場合のログの読み方を runbook に書く。状態のコーダーを変える変更(例: D9 の状態の型を変える)は update できないことを確かめる。
- [ ] D13-R3 ドレイン→再起動: `gcloud dataflow jobs drain <job>` で開いているウィンドウを閉じて出力させ、状態が Drained になってから、新しいジョブを起動する。新ジョブは同じサブスクリプションから読み始めるので、ドレイン中に ack されなかったメッセージから再開される。
- [ ] D13-R4 ドレインで生じる「未完了のウィンドウが早めに閉じられる」影響を確かめる。ドレイン時点で開いていたウィンドウは部分的な結果で出力され、新ジョブが残りを別ペインで出す。下流で最新ペインを選ぶ方式(D12-R3)で、最終結果が正解と一致するかを確かめる。一致しない場合の対処(ドレイン前に生成器の送信時刻を区切る、新ジョブで重複排除の状態が空になることへの対策)を書く。
- [ ] D13-R5 新ジョブの D9 状態は空から始まる。ドレイン直前に届いたメッセージの重複が、新ジョブ側で排除できない窓があるかを分析し、対策(Pub/Sub のスナップショットとシーク、下流の重複排除)を決める。
- [ ] D13-R6 入れ替え中も生成器は送り続ける。

### 受け入れ基準

- [ ] update: 生成器を流したまま update を実行し、旧ジョブが Updated、新ジョブが Running になる。その時間帯を含む入力で D8 の突き合わせが差分0件。
- [ ] drain→再起動: 生成器を流したまま実行し、その時間帯を含む入力で D8 の突き合わせが差分0件。`COUNT(DISTINCT event_id) = COUNT(*)`(最新ペイン選択後の明細系テーブル)。
- [ ] 互換性のない変更で update が拒否されることを1回確認する。

### 証拠

- docs/evidence/D13-update.md: 実行コマンド、ジョブID の遷移、突き合わせ結果
- docs/evidence/D13-drain-restart.md: 同上
- docs/evidence/D13-update-rejected.txt: 拒否のログ

### 関連する設計判断

- docs/adr/0316-pipeline-replacement-strategy.md

### 注意点

- update は同じリージョン、同じジョブ名が条件。Flex テンプレートでも `--update` を使える(E5)。
- 合格条件「無停止の入れ替え」は前半の15項目に入る。関門3の前に2回とも証拠を取る。

---

## セクション完了の定義

- [ ] Dataflow のストリーミングジョブが、外部IPなし・専用SA・Streaming Engine・CMEK で動く。
- [ ] 重複、順序入れ替え、遅延を注入した S1 と S2 の集計が、生成器の正解と差分0件で一致する(関門2)。
- [ ] マイクロバースト検出が注入区間と一致する。
- [ ] 台帳の更新が結合結果に反映される。
- [ ] update と drain→再起動を1回ずつ通し、どちらも差分0件。
- [ ] ADR 0310〜0316 の下書きがある。
