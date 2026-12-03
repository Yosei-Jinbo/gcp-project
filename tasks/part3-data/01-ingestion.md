# 第3部 データ分析基盤 / 取り込み

> 出典: gcp-project-all.md 第3部「取り込み」D1〜D6

## このセクションのゴール

S1〜S4 の4種類のデータが、それぞれ決めた方式(Pub/Sub、Kafka、Datastream、ログシンク)で data-lake の raw データセットまで届く状態にする。S1 は Dataflow を通さない直行経路(BigQuery サブスクリプション)も持つ。スキーマに合わないメッセージは publish の時点で拒否される。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| D1 | スキーマ | 必須 | 2h | 1(2026-12-09) | G1〜(生成器)、P1、P5 |
| D2 | Pub/Sub | 必須 | 2h | 1(2026-12-09) | D1、P6 |
| D3 | Kafka | 必須 | 3h | 2(2026-12-23) | P7、P8、N2 |
| D4 | CDC | 必須 | 3h | 2(2026-12-23) | N8、P6、D17 |
| D5 | ログ | 必須 | 1h | 2(2026-12-23) | P1、N12、D17 |
| D6 | 直行経路 | 必須 | 1h | 1(2026-12-09) | D1、D2、D17 |

合計 約12h。

## 前提

- 7プロジェクトと data-proc / data-lake の専用サービスアカウントができている(P1、P5)。
- 生成器が S1 と S2 のイベント列を、シード固定で出力できる(00-common/02-generator.md)。
- 関門1の時点では閉域(VPN、VPC Service Controls)は不要。「まず動かす」段階として、GKE か VM から公開エンドポイント経由で publish してよい。関門2までに N3〜N5 の閉域経路へ切り替える。
- raw データセット(D17)が先に作られている。D17 の詳細が決まる前は、最小構成の raw データセットだけ先に作ってよい。

---

## D1 スキーマ

- 区分: 必須
- 想定工数: 2h
- 関門: 1(2026-12-09)
- 依存: 生成器、P1、P5

### 目的

S1 と S2 の形を1か所で定義し、Pub/Sub、Beam、BigQuery、Dataform が同じ定義を参照するようにする。合わないメッセージを publish の時点で止め、下流の不正レコードを減らす。第4部の X6(スキーマ進化)と第5部の E8(スキーマ起点の生成)の起点になる。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| schemas/s1/flow_record_v1.proto(または .avsc) | S1 フロー計測レコードの定義 |
| schemas/s2/inference_trace_v1.proto(または .avsc) | S2 推論トレースの定義 |
| schemas/README.md | 形式の選択理由、フィールドの意味、版の付け方、互換性ルール |
| infra/data/pubsub_schemas.tf | Pub/Sub スキーマの登録 |
| generator/ の出力部 | 定義から生成したコードでシリアライズする |

GCP 上のリソース: `google_pubsub_schema`(s1-flow-record、s2-inference-trace)。S2 は Kafka を通るので Pub/Sub スキーマは参考登録とし、Kafka 側はスキーマレジストリ(Managed Service for Apache Kafka の Schema Registry)を使うかを D3 で決める。

### 詳細要件

- [ ] D1-R1 形式を Protocol Buffers か Avro のどちらかに決める。決め方: BigQuery サブスクリプション(D6)と Beam の両方で扱いやすいか、スキーマ改訂(revision)の互換性ルールが運用しやすいか、Go の生成器から書きやすいか。理由を schemas/README.md に書く。
- [ ] D1-R2 S1 のフィールドを定義する。最低限: `event_id`(一意、重複排除キー)、`event_time`(イベント時刻、マイクロ秒精度のタイムスタンプ)、`src_ip`、`dst_ip`、`src_port`、`dst_port`、`protocol`(5タプル)、`bytes`、`ecn_marked`(ECN マーク数)、`cnp_count`(CNP数)、`queue_depth`(キュー長)、`host_id`、`schema_version`。
- [ ] D1-R3 S2 のフィールドを定義する。最低限: `event_id`、`event_time`、`tenant_id`、`model_id`、`prompt_tokens`、`completion_tokens`、`ttft_ms`(初回トークンまでの時間)、`job_id`(S3 結合用、任意)、`schema_version`。
- [ ] D1-R4 フィールド番号(Proto)または既定値(Avro)のルールを決め、後方互換の追加だけを許すことを README に書く。X6 で S1 に1列足すとき、このルールに従えば publish が止まらないこと。
- [ ] D1-R5 `google_pubsub_schema` で両スキーマを登録する。トピックの `schema_settings` で `encoding` を `BINARY` か `JSON` に決める(帯域とデバッグのしやすさで判断)。
- [ ] D1-R6 トピックへのスキーマ設定は、改訂の受け入れ範囲(`first_revision_id` / `last_revision_id`)を明示する。X6 で範囲を広げる手順を README に書く。
- [ ] D1-R7 生成器の出力を、この定義から生成したコードでシリアライズする。手書きの構造体を二重に持たない。

### 受け入れ基準

- [ ] `gcloud pubsub schemas validate-message --schema-name=s1-flow-record --message-encoding=BINARY --message=...` が正しいメッセージで成功する。
- [ ] 必須フィールドを欠いたメッセージ、型が違うメッセージを `gcloud pubsub topics publish` で送ると、`INVALID_ARGUMENT` で拒否される。
- [ ] 生成器が出す1000件のメッセージがすべて publish に成功する。

### 証拠

- docs/evidence/D1-schema-validate.txt: 正常メッセージの検証成功と、不正メッセージの publish 拒否の出力
- docs/evidence/D1-schemas-list.txt: `gcloud pubsub schemas list` と `describe` の出力

### 関連する設計判断

- docs/adr/0300-message-schema-format.md(Proto と Avro の選択)

### 注意点

- Pub/Sub スキーマは改訂を作れるが、トピックが受け付ける改訂の範囲を広げ忘れると、新しい生成器の publish が拒否される。X6 で詰まりやすい。
- BigQuery サブスクリプションの `use_topic_schema` を使う場合、Proto の型と BigQuery の型の対応(timestamp の扱い、uint64 の扱い)を先に確認する。

---

## D2 Pub/Sub

- 区分: 必須
- 想定工数: 2h
- 関門: 1(2026-12-09)
- 依存: D1、P6

### 目的

S1 の入口を、再送と不正メッセージの退避を備えた形で作る。D7(Dataflow)、D6(直行経路)、P9(再処理ワーカー)が同じトピックを使う。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/data/pubsub.tf | トピック、サブスクリプション、DLQ、IAM |
| infra/data/variables.tf | 保持期間、再試行、最大配信回数などの値 |

GCP 上のリソース(data-proc プロジェクト):

| リソース | Terraform | 用途 |
| --- | --- | --- |
| s1-flow-records | `google_pubsub_topic` | S1 の入口。スキーマ設定と CMEK つき |
| s1-flow-records-dlq | `google_pubsub_topic` | 配信に失敗したメッセージの退避先 |
| s1-dataflow-sub | `google_pubsub_subscription` | D7 の Dataflow が読む |
| s1-bq-direct-sub | `google_pubsub_subscription`(bigquery_config) | D6 の直行経路 |
| s1-invalid-records | `google_pubsub_topic` | D12 で Dataflow が不正レコードを送る先 |
| s1-invalid-records-sub | `google_pubsub_subscription` | P8/P9 の再処理ワーカーが読む |
| s1-flow-records-dlq-sub | `google_pubsub_subscription` | DLQ の中身を確かめるため |

### 詳細要件

- [ ] D2-R1 トピックの `message_retention_duration` を決める。決め方: D13 のドレイン後の再起動や障害時に、サブスクリプションをシークして再処理できる長さ(最低でも許容遅延10分より十分長く、例: 1日)。費用と合わせて決める。
- [ ] D2-R2 サブスクリプションの `message_retention_duration`、`retain_acked_messages` を決める。D13 のシーク(スナップショットまたは時刻指定)で使うので、`retain_acked_messages = true` を検討する。
- [ ] D2-R3 `dead_letter_policy` を設定し、`max_delivery_attempts`(5〜100 の範囲)を決める。Pub/Sub サービスエージェントに DLQ トピックへの publisher と、元サブスクリプションの subscriber を付ける。
- [ ] D2-R4 `retry_policy` の `minimum_backoff` と `maximum_backoff` を決める。
- [ ] D2-R5 `ack_deadline_seconds` を決める。Dataflow が読むサブスクリプションは Dataflow 側が延長するので既定でよいか確認する。
- [ ] D2-R6 順序指定キー(`enable_message_ordering`)は、フロー内の順序が必要な経路にだけ使う。Dataflow 経路はイベント時刻で処理するので順序不要、という前提で使うかを判断する。使う場合はキーを5タプルのハッシュにし、ホットキーにならないか確かめる。
- [ ] D2-R7 トピックを CMEK(P6 の鍵)で暗号化する(`kms_key_name`)。
- [ ] D2-R8 IAM: 生成器の SA に publisher、Dataflow のワーカー SA に `s1-dataflow-sub` の subscriber、再処理ワーカーの SA に `s1-invalid-records-sub` の subscriber をリソース単位で付ける。プロジェクト単位の付与はしない。
- [ ] D2-R9 P9 の HPA が使う未配信メッセージ数(`subscription/num_undelivered_messages`)の対象を `s1-invalid-records-sub` に決める。

### 受け入れ基準

- [ ] `gcloud pubsub topics describe s1-flow-records` で、スキーマ、保持期間、`kmsKeyName` が設定されている。
- [ ] ack しない購読者でメッセージを受け続けると、`max_delivery_attempts` 回のあと DLQ トピックに移る。`gcloud pubsub subscriptions pull s1-flow-records-dlq-sub` で取り出せる。
- [ ] 生成器 SA で別のトピックに publish しようとすると権限エラーになる。

### 証拠

- docs/evidence/D2-topic-describe.txt
- docs/evidence/D2-dlq-delivery.txt: DLQ に移ったメッセージと配信回数の属性(`CloudPubSubDeadLetterSourceDeliveryCount`)

### 関連する設計判断

- docs/adr/0301-pubsub-ordering-and-retention.md
- docs/adr/0302-pubsub-vs-kafka.md(第3部の設計判断「Pub/Sub と Kafka の使い分け」。08-design-decisions.md と共有)

### 注意点

- DLQ はサービスエージェント `service-<番号>@gcp-sa-pubsub.iam.gserviceaccount.com` に権限を付けないと動かない。忘れても設定は通るので、受け入れ基準で必ず確かめる。
- 関門2以降は、擬似オンプレからの publish が restricted VIP 経由になる(N4)。エンドポイント名を設定で切り替えられるよう、生成器を作る。

---

## D3 Kafka

- 区分: 必須
- 想定工数: 3h
- 関門: 2(2026-12-23)
- 依存: P7、P8、N2

### 目的

S2 を Managed Service for Apache Kafka で流す。少数の大口テナントにキーが偏る性質を、パーティション設計で扱う。Pub/Sub との使い分けを、実際に両方を運用して判断する。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/data/kafka.tf | クラスタ、トピック、IAM |
| k8s/generators/s2/ | S2 生成器の Deployment、KSA、設定 |
| generator/cmd/s2-producer/ | Kafka への送信(SASL/OAUTHBEARER など鍵なし認証) |

GCP 上のリソース: `google_managed_kafka_cluster`(data-proc、asia-northeast1、Shared VPC のサブネットに接続)、`google_managed_kafka_topic`(s2-inference-traces、s2-inference-traces-dlq)。必要に応じて `google_managed_kafka_acl`。

### 詳細要件

- [ ] D3-R1 クラスタを最小構成(vCPU 3、メモリ 3GiB 程度の下限)で作る。`gcp_config.access_config.network_configs` に Shared VPC のサブネットを指定する。CMEK を `kms_key` で設定する。
- [ ] D3-R2 GKE の生成器から鍵なしで認証する。Workload Identity 連携で KSA を GSA(または直接プリンシパル)に結び付け、`roles/managedkafka.client` をクラスタ単位で付ける。クライアントは Google 提供の認証ハンドラ(OAUTHBEARER)を使う。
- [ ] D3-R3 パーティション数を決める。決め方: 生成器の毎秒件数、Dataflow の読み取り並列度、テナント数と偏り。最初は例えば 6〜12 にし、X1 で偏りを再現したときに見直す。
- [ ] D3-R4 キーを決める。候補: `tenant_id` そのまま、`tenant_id + 乱数サフィックス(ソルト)`、`event_id`。テナント内の順序が要るか、大口テナントがパーティションを占有しないかで比較し、ADR に書く。
- [ ] D3-R5 トピックの `replication_factor`、`configs`(`retention.ms`、`cleanup.policy=delete`、`min.insync.replicas`)を決める。保持期間は D13 の再処理に足る長さにする。
- [ ] D3-R6 プロデューサーの `acks=all` と `enable.idempotence=true` を設定し、プロデューサー側で重複が増えないことを確かめる(生成器が注入する重複とは区別する)。
- [ ] D3-R7 スキーマの扱いを決める。Kafka のスキーマレジストリを使うか、D1 の定義を両側でコード生成して使うか。
- [ ] D3-R8 使わない日はクラスタを破棄できるよう、Terraform の対象を `-target` なしで切り替えられる変数(例: `enable_kafka`)にする。

### 受け入れ基準

- [ ] `gcloud managed-kafka clusters describe` でクラスタが ACTIVE、Shared VPC のサブネットに接続されている。
- [ ] 生成器の Pod にサービスアカウント鍵のファイルも環境変数もない(`kubectl exec ... env`、マウント一覧で確認)。それでも送信できる。
- [ ] コンシューマー(kafka-console-consumer 相当、または Dataflow)でパーティションごとの件数を数え、偏りが ADR の想定どおりである。

### 証拠

- docs/evidence/D3-kafka-cluster.txt
- docs/evidence/D3-partition-distribution.txt: パーティション別の件数とテナント別の件数

### 関連する設計判断

- docs/adr/0303-kafka-partition-key.md
- docs/adr/0302-pubsub-vs-kafka.md

### 注意点

- Kafka クラスタは容量に時間課金される。作業日だけ作る(00-common/04-cost-management.md)。
- Terraform のリソース名は `google_managed_kafka_*`。gcloud は `gcloud managed-kafka`。
- Dataflow から読むときは Beam の `KafkaIO` が Java 前提(Python は cross-language)。D7 の言語選択に影響するので先に確認する。

---

## D4 CDC

- 区分: 必須
- 想定工数: 3h
- 関門: 2(2026-12-23)
- 依存: N8、P6、D17

### 目的

S3(ジョブ台帳とテナント台帳)を、更新と削除を含めて BigQuery に複製する。D11 のストリーム結合と、マート (c) が使う。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/platform/cloudsql.tf | Cloud SQL for PostgreSQL(platform、パブリックIPなし、論理デコード有効) |
| infra/data/datastream.tf | 接続プロファイル、プライベート接続、ストリーム |
| generator/sql/s3_schema.sql | jobs、tenants テーブルの定義と初期データ |
| generator/cmd/s3-mutator/ | 行の挿入、更新、削除を起こすツール |

GCP 上のリソース:

| リソース | Terraform |
| --- | --- |
| Cloud SQL インスタンス | `google_sql_database_instance`(`database_flags` に `cloudsql.logical_decoding=on`) |
| レプリケーション用ユーザー | `google_sql_user`(パスワードは Secret Manager、`google_secret_manager_secret`) |
| プライベート接続 | `google_datastream_private_connection`(方式は N8 で決める) |
| 接続プロファイル(ソース) | `google_datastream_connection_profile`(postgresql_profile) |
| 接続プロファイル(宛先) | `google_datastream_connection_profile`(bigquery_profile) |
| ストリーム | `google_datastream_stream` |

### 詳細要件

- [ ] D4-R1 ソース側で、パブリケーションとレプリケーションスロットを作る(`CREATE PUBLICATION`、`pg_create_logical_replication_slot(..., 'pgoutput')`)。作成手順は SQL ファイルにし、手作業を残さない(Terraform の `postgresql` プロバイダか、初期化ジョブで流す)。
- [ ] D4-R2 台帳テーブルに主キーを持たせる。主キーのないテーブルは削除・更新の反映方法が変わるので避ける。
- [ ] D4-R3 宛先は BigQuery の raw データセット(または専用の raw_cdc データセット)にする。`bigquery_destination_config` で `single_target_dataset` か `source_hierarchy_datasets` を選ぶ。
- [ ] D4-R4 書き込みモードを決める。`merge`(最新状態を保持)か `append_only`(変更履歴を保持)。D11 で「その時点の台帳」が要るか、マートで履歴が要るかで判断する。
- [ ] D4-R5 `data_freshness`(例: 15分〜)を決める。鮮度と BigQuery の MERGE 費用のつり合いを、実際にジョブ履歴で確かめて決める。
- [ ] D4-R6 初回のバックフィル(`backfill_all`)を通し、その後の継続複製を通す。
- [ ] D4-R7 CMEK を `customer_managed_encryption_key` で設定する。
- [ ] D4-R8 レプリケーション用ユーザーのパスワードは Secret Manager に置き、Terraform の状態に平文が残らない書き方にする(`google_secret_manager_secret_version` を別管理、または `random_password` を使う場合は状態の扱いを runbook に書く)。

### 受け入れ基準

- [ ] `gcloud datastream streams describe` で状態が RUNNING。バックフィルが完了している。
- [ ] Cloud SQL で1行更新、1行削除し、`data_freshness` 以内に BigQuery 側へ反映される(`merge` なら行が変わる/消える、`append_only` なら変更種別の列で区別できる)。
- [ ] Cloud SQL にパブリックIPがない(`gcloud sql instances describe` の `ipAddresses` に PRIMARY がない)。
- [ ] D11 の結合結果が、台帳の更新後に変わる(合格条件「CDC」。D11 の受け入れ基準と合わせて確認する)。

### 証拠

- docs/evidence/D4-cdc-update-delete.md: 更新・削除の SQL、反映までの時間、BigQuery 側のクエリ結果
- docs/evidence/D4-datastream-stream.txt

### 関連する設計判断

- docs/adr/0304-cdc-write-mode-and-freshness.md
- docs/adr/(N8 側)Datastream の接続方式は part2-network/04-datastream-connectivity.md の ADR

### 注意点

- 第2部で最も詰まりやすい N8(閉域接続)と一体なので、関門2の前に N8 を先に通す。
- Cloud SQL は使わない日に停止する。停止中は Datastream がエラーになるので、再開後にストリームの状態を確かめる。レプリケーションスロットに WAL がたまるので、長期間止めるときはストリームも一時停止する。

---

## D5 ログ

- 区分: 必須
- 想定工数: 1h
- 関門: 2(2026-12-23)
- 依存: P1、N12、D17

### 目的

S4(VPC Flow Logs と監査ログ)を、組織レベルの集約シンクで BigQuery に送る。X7(通信費用)と X9(権限の最小化)の材料になる。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/bootstrap/log_sinks.tf(または infra/data/) | 組織シンク、宛先の IAM |

GCP 上のリソース: `google_logging_organization_sink`(`include_children = true`)、宛先は data-lake の BigQuery データセット `raw_logs`。P10 の seed 集約シンクと役割を分ける場合は、シンクを2本にする。

### 詳細要件

- [ ] D5-R1 シンクのフィルタを書き、量を絞る。最低限含めるもの: `logName:"compute.googleapis.com%2Fvpc_flows"`、`logName:"cloudaudit.googleapis.com%2Factivity"`、`logName:"cloudaudit.googleapis.com%2Fdata_access"`(X9 で必要な範囲だけ)、`logName:"cloudaudit.googleapis.com%2Fpolicy"`(VPC SC 違反)。
- [ ] D5-R2 `bigquery_options.use_partitioned_tables = true` にし、日付シャードではなく分割テーブルにする。
- [ ] D5-R3 シンクの書き込み ID(`writer_identity`)に、宛先データセットだけの `roles/bigquery.dataEditor` を付ける。VPC Service Controls の境界をまたぐ場合の扱いを N11 と合わせて確認する。
- [ ] D5-R4 データアクセス監査ログを有効にする範囲(BigQuery、Cloud Storage など)を決める。費用が大きいので、X9 に必要なサービスに絞る。
- [ ] D5-R5 `raw_logs` のテーブル有効期限を D17 で決める。
- [ ] D5-R6 P10-R7 と合わせて、seed の集約シンク(P10)とこのシンクを1本で共用するか2本に分けるかを決め、両方のファイルに同じ決定を書く。

### 受け入れ基準

- [ ] `bq ls raw_logs` に vpc_flows と cloudaudit のテーブルがあり、当日分の行がある。
- [ ] フィルタ外のログ(例: GKE のコンテナログ)が入っていない。

### 証拠

- docs/evidence/D5-log-sink.txt: シンク定義と、テーブル別の行数

### 関連する設計判断

- docs/adr/0305-log-sink-filter.md

### 注意点

- 組織シンクの作成には組織レベルの権限が要る。bootstrap 層の CI の ID に付けるか、人の ID で一度だけ作るかを P2/P3 と合わせて決める(コンソール手作業は禁止)。

---

## D6 直行経路

- 区分: 必須
- 想定工数: 1h
- 関門: 1(2026-12-09)
- 依存: D1、D2、D17

### 目的

S1 の生レコードを、Dataflow を通さず BigQuery サブスクリプションで raw テーブルに書く。関門1の「最短経路」そのものであり、X11(SQL だけの実装)の入力にもなる。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/data/pubsub.tf | `s1-bq-direct-sub` の bigquery_config |
| infra/data/bigquery_raw.tf | 書き込み先テーブル `raw.s1_flow_records_direct` |

GCP 上のリソース: `google_pubsub_subscription`(`bigquery_config { table, use_topic_schema, write_metadata, drop_unknown_fields, service_account_email }`)、`google_bigquery_table`。

### 詳細要件

- [ ] D6-R1 `use_topic_schema = true` にし、トピックのスキーマから列を対応させる。BigQuery テーブルのスキーマは D1 の定義と一致させる。
- [ ] D6-R2 `write_metadata = true` にし、`publish_time`、`message_id`、`attributes` を残す。重複の分析に使う。
- [ ] D6-R3 `service_account_email` に専用 SA を指定し、そのテーブルだけに `roles/bigquery.dataEditor` を付ける。
- [ ] D6-R4 書き込み先テーブルを `event_time` の日単位パーティションにする(D17 の方針に合わせる)。
- [ ] D6-R5 書き込み失敗時のデッドレター(サブスクリプションの `dead_letter_policy`)を設定する。
- [ ] D6-R6 直行経路は重複と順不同をそのまま持つ。重複排除は下流(Dataform の staging、X11)で行う前提を README に書く。

### 受け入れ基準

- [ ] 生成器から送った件数と、`SELECT COUNT(*) FROM raw.s1_flow_records_direct WHERE ...` の件数が一致する(重複を含む件数で一致)。
- [ ] `SELECT COUNT(DISTINCT event_id)` が、生成器の正解の一意件数と一致する。

### 証拠

- docs/evidence/D6-direct-path-count.txt
- docs/evidence/gate1-shortest-path.md(関門1の記録として、送信からクエリまでの一連)

### 関連する設計判断

- docs/adr/0306-stream-processing-options.md(第3部の設計判断「3つの使い分け」。08-design-decisions.md と共有)

### 注意点

- BigQuery サブスクリプションは、Pub/Sub サービスエージェントか指定 SA に書き込み権限がないと、作成は通っても配信が止まる。サブスクリプションの状態(`state`)を確認する。
- VPC Service Controls の強制後は、Pub/Sub と BigQuery が同じ境界の中にあることを確かめる(data-proc と data-lake は同じ境界)。

---

## セクション完了の定義

- [ ] S1 が Pub/Sub(スキーマ検査つき)と BigQuery サブスクリプションで raw に入る(関門1)。
- [ ] S2 が Kafka に鍵なしで入り、パーティション設計が ADR になっている。
- [ ] S3 の更新と削除が BigQuery に反映される。
- [ ] S4 が組織シンクで raw_logs に入る。
- [ ] ADR 0300〜0306 の下書きがある。
