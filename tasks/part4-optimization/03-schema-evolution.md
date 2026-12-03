# 第4部 統合と最適化 / スキーマ進化

> 出典: gcp-project-all.md 第4部「必須要件」X6

## このセクションのゴール

S1 に列を1つ足す変更を、パイプラインを止めずに、Pub/Sub のスキーマから mart まで端から端まで通す。変更する順序を自分で設計し、各段階で旧スキーマと新スキーマのメッセージが混在しても欠損・拒否・集計の不一致が起きないことを示す。前半の合格条件「スキーマ進化」の根拠になる。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| X6 | スキーマ進化 | 必須 | 3h | 4(2027-01-13)。合格条件の証拠は関門5 | D1、D7、D12、D13、D14、D17、D19、生成器のスキーマ版切り替え |

## 前提

- 生成器がスキーマの版(v1、v2)を切り替えられる(00-common/02-generator.md)。v2 では S1 に列を1つ足す。
- D1 で S1 のスキーマが Pub/Sub スキーマとして登録され、合わないメッセージが publish 時に拒否される。
- D13 の無停止の入れ替え(互換更新とドレイン後の再起動)の手順が確立している。

## X6 スキーマ進化

- 区分: 必須
- 想定工数: 3h
- 関門: 4(2027-01-13)
- 依存: 上記

### 目的

ストリームのスキーマ変更は、送る側と受ける側と保存先が別々に更新されるため、順序を間違えると publish の拒否、パイプラインの例外、BigQuery の書き込み失敗、Dataform の失敗のどれかが起きる。安全な順序を設計して実際に通す。後半の E8(スキーマ起点の生成)は、この手順を自動化する。

### 足す列の決め方

- 例: `pfc_pause_frames`(PFC の一時停止フレーム数、INT64、NULL 許容)や `traffic_class`(STRING、NULL 許容)。
- 次の条件を満たす列にする: 後方互換(旧メッセージに列がなくても解釈できる)、既定値を持つか NULL を許す、mart の少なくとも1つの指標で使う(端から端まで届いたことを mart で確かめるため)。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| schemas/s1/v1.proto(または .avsc) | 現行のスキーマ |
| schemas/s1/v2.proto(または .avsc) | 列を足したスキーマ |
| generator/configs/schema-v2.yaml | 生成器の v2 出力設定 |
| infra/data/pubsub_schemas.tf | スキーマのリビジョン追加と、トピックの許可リビジョン範囲 |
| infra/data/bigquery_tables.tf(または Dataform / スキーマ JSON) | raw と staging のテーブルへの列追加 |
| pipelines/stream/... | v1 と v2 の両方を読めるパース処理、出力行への列追加 |
| pipelines/batch/...(Spark) | Iceberg テーブルの列追加(`ALTER TABLE ... ADD COLUMN`) |
| dataform/definitions/... | staging と mart への列の反映 |
| docs/evidence/X6-schema-evolution.md | 手順、各段階の確認結果、時刻つきの記録 |
| docs/adr/0406-x6-schema-evolution-order.md | 順序の設計と理由 |

GCP 上で変更するリソース:

| リソース | Terraform リソース名 / 操作 |
| --- | --- |
| Pub/Sub スキーマのリビジョン | `google_pubsub_schema`(リビジョンの追加は `gcloud pubsub schemas commit` に相当。Terraform で扱えない場合の方針を決める) |
| トピックのスキーマ設定 | `google_pubsub_topic.schema_settings`(`first_revision_id`、`last_revision_id`) |
| BigQuery テーブル | `google_bigquery_table` の schema(列の追加は破壊的変更にならない) |
| BigQuery サブスクリプション(D6) | `google_pubsub_subscription.bigquery_config`(`use_topic_schema`、`drop_unknown_fields`) |
| Iceberg テーブル | Spark か BigQuery の DDL |

### 詳細要件

- [ ] X6-R1 変更順序を設計し、段階ごとに「この段階で旧メッセージと新メッセージがそれぞれどう扱われるか」の表を作る。基本形は「受け手と保存先を先に広げ、送り手を最後に変える」。設計例:
  1. BigQuery の raw / staging テーブルに NULL 許容の列を追加する(D6 の直行経路のテーブルを含む)
  2. Iceberg テーブルに列を追加する
  3. Beam のコードを v1 / v2 両対応にし、D13 の互換更新(`--update`)で入れ替える。新しい列は出力に含めるが、v1 では NULL
  4. Dataform の staging と mart に列を反映する(NULL を許す集計にする)
  5. Pub/Sub スキーマに v2 のリビジョンを追加し、トピックの許可範囲を v1〜v2 にする
  6. 生成器(送り手)を v2 に切り替える
  7. しばらく v1 と v2 を混在させたあと、v1 の受け入れを止めるか残すかを決める
- [ ] X6-R2 順序を入れ替えた場合に何が壊れるかを、少なくとも2通り予想して書く(例: 送り手を先に変えると publish が拒否される、Beam より先にテーブルを変えないと書き込みが失敗する)。1通りは検証用の環境で実際に再現する。
- [ ] X6-R3 Pub/Sub スキーマのリビジョン追加は、互換性の規則(Avro / Protocol Buffers それぞれの後方互換の条件)を満たすことを確かめる。Protocol Buffers ならフィールド番号を再利用しない。
- [ ] X6-R4 Beam のパースは、Pub/Sub が付けるメッセージ属性(`googclient_schemarevisionid`)で版を判定するか、スキーマの後方互換に任せて1つのパーサで読むかを決める。
- [ ] X6-R5 Dataflow の更新は互換更新(in-place update)で行い、ジョブを止めない。更新時の互換性チェック(変換名、コーダの変更)で失敗しないよう、変換の名前を固定しておく。コーダが変わる場合の扱い(更新が拒否されるならドレイン後の再起動)を事前に確かめる。
- [ ] X6-R6 D6 の BigQuery サブスクリプションは、トピックスキーマを使う設定の場合、テーブルに列がないと書き込みに失敗する。列追加の順序に含める。
- [ ] X6-R7 Dataform の staging は、列の追加をスキーマの自動更新(増分テーブルの `onSchemaChange` 相当の設定)で吸収するか、明示的に定義するかを決める。
- [ ] X6-R8 Iceberg テーブルの列追加は、BigQuery 側(Lakehouse のカタログ経由)と Spark 側の両方から読めることを確かめる(D16 の相互運用と同じ確認)。
- [ ] X6-R9 切り替えの間、生成器の正解データ(v1 と v2 の混在期間を含む)と mart の集計が一致することを確かめる。新しい列を使う mart の指標も正解と一致させる。
- [ ] X6-R10 全段階の時刻、操作、確認結果を evidence に時系列で残す。ジョブが止まっていないこと(ジョブIDが変わらない、ウォーターマークが途切れない)を示す。

### 受け入れ基準

- [ ] 生成器が v2 を送り始めてから、新しい列の値が raw、staging、mart、Iceberg テーブルに現れる(`SELECT COUNT(*) FROM ... WHERE <new_col> IS NOT NULL`)。
- [ ] 切り替え前後で Dataflow のジョブIDが同じ(互換更新の場合)で、ウォーターマークのグラフに途切れがない。
- [ ] v1 / v2 混在期間を含めて、mart の集計が正解と完全に一致する。
- [ ] 切り替えの間、Pub/Sub の publish 拒否、DLQ への流入、BigQuery の書き込みエラーが0件(または、予想して再現した1通りの失敗だけ)である。

### 証拠

- docs/evidence/X6-schema-evolution.md: 段階表、時系列の操作記録、各段の確認クエリと結果、ウォーターマークのグラフ
- docs/evidence/X6-wrong-order-repro.txt: 順序を誤った場合の失敗の再現

段階表の形式:

| 段階 | 操作 | v1 メッセージの扱い | v2 メッセージの扱い | 確認方法 | 結果 |
| --- | --- | --- | --- | --- | --- |

### 関連する設計判断

- docs/adr/0406-x6-schema-evolution-order.md: 採用した順序、捨てた順序とその失敗、見直す条件(例: 列の削除や型変更のような非互換変更が必要になったとき)

### 注意点

- Pub/Sub のスキーマはリビジョン数に上限がある。検証で何度もリビジョンを足すと上限に近づく。
- E8 で後半にこの手順を自動化するので、各段階で何を生成・変更したかをファイル単位で記録しておくと、E8 の生成対象の一覧になる。
- 合格条件「スキーマ進化」の証拠は、X10 の再構築後にもう一度取り直す必要はないが、再構築後に v2 のスキーマで全体が動くことは確かめる。
