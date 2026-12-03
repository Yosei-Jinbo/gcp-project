# 第3部 データ分析基盤 / レイクハウスとバッチ

> 出典: gcp-project-all.md 第3部「レイクハウスとバッチ」D14〜D18

## このセクションのゴール

S1 の生データを Cloud Storage 上の Iceberg テーブルに長期保管し、S5 の過去90日分を Spark のサーバーレスバッチで同じテーブルに取り込む。同じ Iceberg テーブルを Spark と BigQuery の両方向で読み書きできる。BigQuery の raw / staging / mart と Bigtable の物理設計を、想定クエリから決める。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| D14 | Iceberg テーブル | 必須 | 2h | 3(2027-01-06) | P6、N2、D17 |
| D15 | 過去分の取り込み | 必須 | 3h | 3(2027-01-06) | D14、N4、生成器(S5) |
| D16 | エンジン間の相互運用 | 必須 | 2h | 3(2027-01-06) | D14、D15 |
| D17 | BigQuery の物理設計 | 必須 | 2h | 1(raw の最小構成)/ 3(全体) | P5、P6 |
| D18 | Bigtable の設計 | 必須 | 1h | 2(2026-12-23) | P6、D12 |

合計 約10h。

## 前提

- data-lake に CMEK つきのバケットを作れる(P6)。
- Spark サーバーレスバッチが動くサブネット(Private Google Access 有効)が Shared VPC にある(N2)。
- 擬似オンプレ VM から Cloud Storage へ restricted VIP 経由で届く(N4)。関門3より前は、公開エンドポイント経由で先に動かしてよい。
- 製品名の読み替え: Google Cloud Lakehouse = BigLake、Managed Service for Apache Spark = Dataproc。Terraform と gcloud は旧名(`google_biglake_*`、`google_dataproc_*`、`gcloud dataproc batches`)が残っている。

---

## D14 Iceberg テーブル

- 区分: 必須
- 想定工数: 2h
- 関門: 3(2027-01-06)
- 依存: P6、N2、D17

### 目的

S1 の生データの長期保管先を、エンジンに依存しない Iceberg 形式で持つ。D15(Spark)、D16(相互運用)、M4(データの版)が使う。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/data/lakehouse.tf | バケット、カタログ、接続、IAM |
| pipelines/batch/sql/create_iceberg_tables.sql | テーブル定義(Spark SQL または BigQuery DDL) |
| docs/lakehouse.md | カタログの方式、テーブル一覧、パーティション、保守の方針 |

GCP 上のリソース(data-lake):

| リソース | Terraform | 用途 |
| --- | --- | --- |
| lakehouse バケット | `google_storage_bucket`(均一アクセス、CMEK、`asia-northeast1`) | Iceberg のデータとメタデータ |
| BigQuery 接続 | `google_bigquery_connection`(`cloud_resource`) | BigQuery からバケットを読む・書く ID |
| カタログ | `google_biglake_catalog` / `google_biglake_database` / `google_biglake_table`、または BigLake metastore の Iceberg REST カタログ | Iceberg のメタデータ管理 |
| データセット | `google_bigquery_dataset`(lakehouse) | BigQuery 側からの参照点 |

### 詳細要件

- [ ] D14-R1 カタログの方式を決める。候補: (a) BigLake metastore の Iceberg REST カタログ、(b) BigLake metastore(旧 API、`google_biglake_catalog`)、(c) BigQuery が管理する Iceberg テーブル(BigQuery tables for Apache Iceberg、BigQuery が書き手)。D16 で両方向の読み書きが要るので、Spark と BigQuery の両方が書ける組み合わせを、ドキュメントで確認してから選ぶ。
- [ ] D14-R2 テーブル `lakehouse.s1_flow_records_raw` を作る。列は D1 の S1 定義と一致させ、`ingest_source`(stream / batch)、`ingest_time` を足す。
- [ ] D14-R3 パーティションを Iceberg の隠しパーティションで決める。候補: `days(event_time)`、`days(event_time), bucket(N, host_id)`。決め方: D16 のクエリが日付で絞るか、ホストで絞るか、1パーティションあたりのファイル数。
- [ ] D14-R4 テーブルプロパティを決める: `write.format.default=parquet`、`write.parquet.compression-codec=zstd`、`write.target-file-size-bytes`(例: 128MB〜512MB)、`format-version=2`(行削除が要るなら)。
- [ ] D14-R5 ストリームから Iceberg への書き込み経路を決める。案: (1) Dataflow から Beam の IcebergIO で書く、(2) BigQuery の raw から定期的に Iceberg へ INSERT する(BigQuery 管理の Iceberg テーブルの場合)、(3) Airflow の日次で Spark が raw から移す。D22 の日次 DAG と合わせて選ぶ。
- [ ] D14-R6 BigQuery 接続のサービスアカウントに、lakehouse バケットだけの `roles/storage.objectUser`(書くなら)を付ける。CMEK の鍵に `roles/cloudkms.cryptoKeyEncrypterDecrypter` を付ける。
- [ ] D14-R7 スナップショットの保持(`history.expire.max-snapshot-age-ms`、`min-snapshots-to-keep`)を決める。M4 で学習データの版として参照するので、短くしすぎない。

### 受け入れ基準

- [ ] カタログからテーブルの一覧とスキーマが取れる(REST カタログなら Spark の `SHOW TABLES`、BigQuery から `INFORMATION_SCHEMA.TABLES`)。
- [ ] Iceberg のメタデータファイル(`metadata/*.metadata.json`)がバケットにあり、CMEK で暗号化されている(`gcloud storage objects describe` の `kms_key`)。

### 証拠

- docs/evidence/D14-iceberg-table.txt: テーブル定義、パーティション仕様、スナップショット一覧

### 関連する設計判断

- docs/adr/0320-iceberg-catalog.md
- docs/adr/0321-native-vs-iceberg-tables.md(第3部の設計判断「ネイティブテーブルと Iceberg テーブルの使い分け」。08-design-decisions.md と共有)

### 注意点

- BigLake まわりは2026年4月に名称と API が整理されている。Terraform プロバイダのバージョンと、REST カタログの対応状況を着手前に確かめる。
- VPC Service Controls の強制後は、BigQuery 接続と Spark の両方が境界内から lakehouse バケットに触れることを確認する。

---

## D15 過去分の取り込み

- 区分: 必須
- 想定工数: 3h
- 関門: 3(2027-01-06)
- 依存: D14、N4、生成器(S5)

### 目的

S5 の過去90日分の Parquet を、Spark のサーバーレスバッチで Iceberg テーブルに書く。パーティション設計と小さいファイルの統合を含める。D22 の日次 DAG の1段になる。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| generator/cmd/s5-backfill/ | 過去90日分の Parquet を生成し、擬似オンプレ VM から Cloud Storage へ送る |
| pipelines/batch/spark/ingest_s5.py(または Scala) | Parquet を読み、検証し、Iceberg に書く |
| pipelines/batch/spark/compact.py | 小さいファイルの統合とスナップショットの期限切れ処理 |
| pipelines/batch/spark/requirements.txt / build.gradle | 依存(Iceberg ランタイム、GCS の FileIO) |
| infra/data/spark.tf | landing バケット、Spark 用 SA、IAM、(必要なら)永続履歴サーバー |
| dags/ からの起動は D22 で書く | |

GCP 上のリソース: landing バケット(`google_storage_bucket`、CMEK、ライフサイクルで一定日数後に削除)、Spark 用 SA(`google_service_account`)、バッチ自体は `gcloud dataproc batches submit pyspark` または Airflow の `DataprocCreateBatchOperator` で起動する(Terraform では作らない)。

### 詳細要件

- [ ] D15-R1 生成器で、日付ごとに小さいファイルが多数できる形(例: 1日あたり数百ファイル)の Parquet を作る。小さいファイルの統合を確かめるため、わざと細かくする。
- [ ] D15-R2 擬似オンプレ VM から landing バケットへ送る。外部IPなし、restricted VIP 経由、VM の SA は landing バケットへの書き込みだけ。
- [ ] D15-R3 バッチの実行設定を決める。`--region=asia-northeast1`、`--subnet=<Shared VPC の Spark 用サブネット>`、`--service-account=<Spark 用 SA>`、`--kms-key`、`--version`(ランタイムの版)、`--properties`(`spark.sql.catalog.lakehouse=org.apache.iceberg.spark.SparkCatalog`、カタログ型と URI、`spark.sql.extensions=org.apache.iceberg.spark.extensions.IcebergSparkSessionExtensions`、executor 数の上限)。
- [ ] D15-R4 書き込みを冪等にする。同じ日を2回取り込んでも重複しないよう、日付パーティション単位の `INSERT OVERWRITE`(動的上書き)か、`MERGE INTO ... ON event_id` を使う。どちらにしたかと理由を docs/lakehouse.md に書く。
- [ ] D15-R5 検証を入れる。スキーマ不一致、`event_time` が範囲外、必須値の欠落を数え、別テーブル(`lakehouse.s5_rejected`)に書く。件数をバッチの出力に残し、D22 の品質判定で使う。
- [ ] D15-R6 書き込み時に `sortWithinPartitions` または Iceberg の `write.distribution-mode=hash` / `sort-order` を設定し、パーティション内のファイル数を抑える。
- [ ] D15-R7 統合処理(`CALL lakehouse.system.rewrite_data_files(...)`、`target-file-size-bytes`)と、スナップショット期限切れ(`expire_snapshots`)、孤立ファイル削除(`remove_orphan_files`)を別バッチにする。実行前後のファイル数と平均サイズを比べる。
- [ ] D15-R8 90日分を一度に流すか、日付ごとに分けるかを決める。費用(サーバーレスの DCU 時間)と失敗時のやり直し単位で判断する。

### 受け入れ基準

- [ ] 生成器が出した90日分の件数と、Iceberg テーブルの `event_time` の範囲・件数が一致する(rejected を除く)。
- [ ] 同じ日を2回取り込んでも件数が変わらない。
- [ ] 統合の前後で、対象パーティションのファイル数が減り、平均ファイルサイズが目標に近づく(`SELECT COUNT(*), AVG(file_size_in_bytes) FROM lakehouse.s1_flow_records_raw.files`)。
- [ ] バッチの実行中、ワーカーに外部IPがない。

### 証拠

- docs/evidence/D15-backfill-counts.md: 件数の一致、2回取り込みの結果
- docs/evidence/D15-compaction.md: 統合前後のファイル数と平均サイズ

### 関連する設計判断

- docs/adr/0322-iceberg-partition-and-compaction.md

### 注意点

- サーバーレスバッチは、サブネットの Private Google Access が無効だと起動に失敗する。ファイアウォールでサブネット内の通信(Spark ドライバと executor)を許可する(N9)。
- Iceberg のランタイムの版と Spark ランタイムの版の組み合わせを、Dataproc のランタイム版のリリースノートで確かめる。

---

## D16 エンジン間の相互運用

- 区分: 必須
- 想定工数: 2h
- 関門: 3(2027-01-06)
- 依存: D14、D15

### 目的

Spark が書いた Iceberg テーブルを BigQuery で読み、BigQuery が書いたテーブルを Spark で読む。両方向を通す(合格条件「エンジン間の相互運用」)。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| pipelines/batch/interop/spark_to_bq.md | Spark → BigQuery の手順とクエリ |
| pipelines/batch/interop/bq_to_spark.md | BigQuery → Spark の手順とクエリ |
| pipelines/batch/interop/bq_write.sql | BigQuery から Iceberg へ書く DDL / DML |
| pipelines/batch/spark/read_bq_written.py | BigQuery が書いたテーブルを Spark で読むバッチ |

### 詳細要件

- [ ] D16-R1 Spark → BigQuery: D15 が書いた `s1_flow_records_raw` を、BigQuery から(BigLake テーブルまたはカタログ連携で)クエリする。集計結果を Spark 側の集計と比べる。
- [ ] D16-R2 BigQuery → Spark: BigQuery から Iceberg テーブル(例: `lakehouse.daily_flow_summary`)を作成・書き込みし、Spark からカタログ経由で読む。BigQuery 管理の Iceberg テーブルを外部エンジンが読む方式(メタデータのエクスポート、REST カタログ経由)を D14-R1 の選択に合わせて決める。
- [ ] D16-R3 両方向で同じ行数・同じ集計値になることを確かめる。
- [ ] D16-R4 スナップショットの可視性を確かめる。Spark が新しいスナップショットを commit したあと、BigQuery 側でいつ見えるか(メタデータのキャッシュ、自動更新の設定)を記録する。
- [ ] D16-R5 書き込みの競合を確かめる。同じテーブルに2エンジンが同時に書いた場合の挙動(楽観的並行制御、片方が失敗する)を1回試し、運用ルール(書き手を1つに決める)を docs/lakehouse.md に書く。
- [ ] D16-R6 BigQuery 側の権限: 利用者が読むときは接続の SA で Cloud Storage を読む(アクセス委任)。利用者に直接バケット権限を与えない。

### 受け入れ基準

- [ ] Spark が書いた日の件数と合計 bytes が、BigQuery のクエリ結果と一致する。
- [ ] BigQuery が書いたテーブルを Spark で読み、件数と集計値が一致する。
- [ ] 利用者の ID にバケットの権限がないまま、BigQuery から Iceberg テーブルを読める。

### 証拠

- docs/evidence/D16-interop-spark-to-bq.md
- docs/evidence/D16-interop-bq-to-spark.md

### 関連する設計判断

- docs/adr/0320-iceberg-catalog.md(D14 と共有。両方向が成り立つ構成であることを追記する)

### 注意点

- 方式によっては「BigQuery が書いたテーブルを Spark が読む」側が読み取り専用になる、またはメタデータの公開に一手間かかる。D14 のカタログ選択の段階でこの方向を必ず確かめる。

---

## D17 BigQuery の物理設計

- 区分: 必須
- 想定工数: 2h
- 関門: 1(raw の最小構成)/ 3(全体)
- 依存: P5、P6

### 目的

raw、staging、mart の3データセットを作り、各テーブルのパーティション列とクラスタ列を想定クエリから決める。有効期限、タイムトラベル、ストレージの課金モデルも決める。X3(物理設計の比較)と X5(課金モデル)の出発点になる。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/data/bigquery_datasets.tf | `google_bigquery_dataset`(raw、raw_logs、staging、mart、lakehouse、truth) |
| infra/data/bigquery_raw.tf / bigquery_staging.tf | `google_bigquery_table`(Dataflow と BigQuery サブスクリプションの書き込み先) |
| docs/bigquery-physical-design.md | 下表の確定版と、想定クエリの SQL |

mart のテーブルは Dataform(D19)が作るので、Terraform ではデータセットだけ作る。テーブルのパーティションとクラスタは Dataform の `config` に書く。

### 詳細要件

- [ ] D17-R1 データセットを作る。全データセットに `location = "asia-northeast1"`、`default_encryption_configuration`(CMEK)、ラベル(`env`、`layer`、`owner`)を付ける。
- [ ] D17-R2 データセット単位の値を次の表で決める。

| データセット | 既定のテーブル有効期限 | タイムトラベル(`max_time_travel_hours`) | ストレージ課金(`storage_billing_model`) | 決め方 |
| --- | --- | --- | --- | --- |
| raw | パーティション有効期限 例: 30日(Iceberg に長期保管があるため) | 48h(下限)〜168h | PHYSICAL を検討 | 生データは圧縮が効く。論理と物理の差を X5 で確認 |
| raw_logs | パーティション有効期限 例: 30〜90日 | 48h | PHYSICAL を検討 | 量が多い。X7、X9 に要る期間 |
| staging | 例: 30日 | 48h〜168h | LOGICAL | 再計算できる |
| mart | 期限なし | 168h | LOGICAL | 利用者が使う。誤更新からの復旧に時間が要る |
| truth | 期限なし(実行ごとに `run_id`) | 48h | LOGICAL | 正解データ |

- [ ] D17-R3 テーブルごとのパーティション列とクラスタ列を、想定クエリとセットで決める。最初の案は次のとおり。X3 で3案を比べて見直す。

| テーブル | 想定クエリ | パーティション | クラスタ |
| --- | --- | --- | --- |
| raw.s1_flow_records_direct | 期間指定の件数・重複確認(D6、X11) | `DATE(event_time)` 日単位 | `host_id`, `event_id` |
| raw.s3_*(Datastream) | 最新の台帳を引く | なし(小さい)または Datastream 既定 | 主キー |
| raw_logs.vpc_flows | 期間とサブネットで転送量を集計(X7) | 日単位(シンク既定) | 必要なら Dataform で再整理 |
| staging.flow_bytes_10s | 期間・フロー別の転送量 | `DATE(window_start)` | `flow_key`, `pane_index` |
| staging.ecn_cnp_1m | 期間・ホスト別の ECN 率 | `DATE(window_start)` | `host_id` |
| staging.microbursts | 期間・ホスト別のバースト | `DATE(burst_start)` | `host_id` |
| staging.inference_traces | テナント・モデル別の TTFT | `DATE(event_time)` | `tenant_id`, `model_id` |
| mart.inference_quality(a) | テナント別・モデル別の TTFT 分位点(日・時間) | `DATE(hour)` | `tenant_id`, `model_id` |
| mart.job_congestion(b) | ジョブ別の輻輳指標とバースト回数 | `DATE(window_start)` | `job_id`, `tenant_id` |
| mart.latency_vs_congestion(c) | 推論遅延と輻輳の突き合わせ | `DATE(hour)` | `tenant_id`, `job_id` |

- [ ] D17-R4 パーティションの必須フィルタ(`require_partition_filter = true`)を、大きいテーブル(raw、raw_logs、staging の明細)に付ける。
- [ ] D17-R5 クラスタ列の順序を、絞り込みの頻度と基数の高さで決める。行レベルのアクセスポリシー(D27)で `tenant_id` を絞るテーブルは、`tenant_id` を先頭に置く案を検討する。
- [ ] D17-R6 ストレージの課金モデルを決めるため、`INFORMATION_SCHEMA.TABLE_STORAGE` で論理バイトと物理バイト(タイムトラベルとフェイルセーフを含む)を比べるクエリを用意する。物理課金では、タイムトラベル分も課金されることを考慮する。
- [ ] D17-R7 データセットの IAM をデータセット単位で付ける(P5)。data-proc の Dataflow SA は raw と staging の dataEditor、Dataform の SA は staging と mart の dataEditor と raw の dataViewer。

### 受け入れ基準

- [ ] `bq show --format=prettyjson <dataset>` で、CMEK、タイムトラベル、課金モデル、ラベルが設計どおり。
- [ ] 想定クエリを実行し、ジョブ情報(`INFORMATION_SCHEMA.JOBS` の `total_bytes_processed`)で、パーティションの刈り込みが効いている(期間を絞ると走査量が減る)ことを確かめる。
- [ ] `require_partition_filter` のテーブルで、パーティション条件なしのクエリが拒否される。

### 証拠

- docs/evidence/D17-datasets.txt
- docs/evidence/D17-pruning.md: 想定クエリごとの走査バイト数

### 関連する設計判断

- docs/adr/0323-bigquery-physical-design.md
- docs/adr/0324-bigquery-storage-billing.md

### 注意点

- `storage_billing_model` の変更は、変更後14日間は戻せない。X5 で数字を見てから切り替える選択もある。
- 関門1では raw と D6 のテーブルだけ先に作る。全体は関門3までに確定する。

---

## D18 Bigtable の設計

- 区分: 必須
- 想定工数: 1h
- 関門: 2(2026-12-23)
- 依存: P6、D12

### 目的

「あるテナントの直近N分のフロー」を範囲読み取りで返せる行キーを設計する。書き込みが1か所に集中しないようにし、古いセルを消すポリシーを付ける。D23(配信API)と M3(オンライン特徴量)が使う。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/data/bigtable.tf | インスタンス、クラスタ、テーブル、列ファミリ、GC ポリシー、IAM |
| docs/bigtable-schema.md | 行キー、列ファミリ、列、読み取りパターンの説明 |

GCP 上のリソース: `google_bigtable_instance`(1ノード、`asia-northeast1-a`、`kms_key_name`、`deletion_protection` は破棄を考えて false)、`google_bigtable_table`(`flow_state`)、`google_bigtable_gc_policy`、`google_bigtable_table_iam_member`。

### 詳細要件

- [ ] D18-R1 行キーの候補を比べ、1つを選ぶ。

| 案 | 行キー | 長所 | 短所 |
| --- | --- | --- | --- |
| A | `tenant_id#reverse_ts#flow_hash` | テナントの直近N分が先頭からの範囲読み取りで取れる | 大口テナントの書き込みが1つの範囲に集中しうる |
| B | `salt(0..k)#tenant_id#reverse_ts#flow_hash` | 書き込みが分散する | 読み取りが k 本の並列スキャンになる |
| C | `tenant_id#flow_hash#reverse_ts` | フローごとの履歴が取りやすい | 「テナントの直近N分」はテナント全体のスキャンになる |
| D | `tenant_id#bucket(ts, 1min)#flow_hash`(セル時刻で版を持つ) | 時間範囲が粗く絞れる | 分の境界をまたぐ読み取りが要る |

比較観点: 読み取りパターン(D23 の API が返す形)、書き込みの集中(大口テナント、時刻が単調増加するキー)、行の大きさ、M3 のオンライン特徴量の取り出し方。`reverse_ts = Long.MAX_VALUE - window_end_millis` のような逆順の時刻にすると新しい順に読める。

- [ ] D18-R2 列ファミリを決める。例: `m`(指標: bytes、ecn_rate、cnp_rate、queue_depth)、`meta`(job_id、tenant 情報)。列ファミリは少なく保つ。
- [ ] D18-R3 GC ポリシーを決める。例: `m` は `max_age = 1h` かつ `max_version = 1`(union)。決め方: D23 が返す「直近N分」の最大値と、M3 の特徴量の窓の長さ。
- [ ] D18-R4 アプリプロファイルを分ける(Dataflow の書き込み用、配信APIの読み取り用)。単一クラスタのルーティング。
- [ ] D18-R5 Key Visualizer で書き込みの分布を確かめる手順を書く。X1 で大口テナントを作ったときに再確認する。

### 受け入れ基準

- [ ] `cbt -project <data-lake> -instance <inst> read flow_state prefix=<tenant>#` で、指定テナントの直近のフローが新しい順に返る。
- [ ] `cbt ls flow_state` 相当で GC ポリシーが設定されている。GC の時間を過ぎたセルが読み取りに出てこない(GC は非同期なので、読み取り側のフィルタも併用する)。
- [ ] Key Visualizer で、書き込みが特定の行範囲に集中していない(または集中しうることを ADR に書いて受け入れている)。

### 証拠

- docs/evidence/D18-bigtable-read.txt
- docs/evidence/D18-key-visualizer.png

### 関連する設計判断

- docs/adr/0325-bigtable-row-key.md
- docs/adr/0326-serving-store-choice.md(第3部の設計判断「配信用ストアに Bigtable を選ぶ理由」。08-design-decisions.md と共有)

### 注意点

- Bigtable は1ノードでも時間課金が大きい。作業日だけ作り、データは生成器で入れ直す(00-common/04-cost-management.md)。
- Key Visualizer はデータ量が少ないと表示されないことがある。その場合は書き込み件数の分布を Dataflow 側の Metrics で示す。

---

## セクション完了の定義

- [ ] S1 の生データが Iceberg テーブルに入り、S5 の90日分も同じテーブルに入っている。
- [ ] 小さいファイルの統合の前後を比べた記録がある。
- [ ] Spark → BigQuery、BigQuery → Spark の両方向で、件数と集計値が一致する。
- [ ] raw / staging / mart の物理設計表が確定し、刈り込みが効くことを確かめた。
- [ ] Bigtable の行キーで、テナントの直近N分が範囲読み取りで返る。
- [ ] ADR 0320〜0326 の下書きがある。
