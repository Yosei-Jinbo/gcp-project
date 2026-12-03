# 第3部 データ分析基盤 / ガバナンス

> 出典: gcp-project-all.md 第3部「ガバナンス」D27、D28、D29、D30、D31

## このセクションのゴール

テナントAの利用者にはテナントAの行だけを返し、権限のない利用者には IP アドレス列をハッシュ値で返す。全テーブルを Knowledge Catalog で検索でき、S1 から mart までのリネージが1本につながる。raw と staging の品質スキャンが不正レコードを検出し、Sensitive Data Protection の検査結果がカタログに載る。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| D27 | テナント分離 | 必須 | 1h | 3(2027-01-06) | D17、D20 |
| D28 | 列の保護 | 必須 | 1.5h | 3(2027-01-06) | D17、P6 |
| D29 | カタログと来歴 | 必須 | 1.5h | 3(2027-01-06) | D7、D19 |
| D30 | データ品質 | 必須 | 1h | 3(2027-01-06) | D17、生成器 |
| D31 | 機微情報の検査 | 必須 | 0.5h | 3(2027-01-06) | D17、D29 |

## 前提

- 検証用の利用者を Cloud Identity に作ってある。最低限、`tenant-a-analyst`、`tenant-b-analyst`、`pii-reader`(IP を平文で見てよい人)、`no-pii-analyst`(見てはいけない人)の4つと、それぞれのグループ。
- グループ単位で権限を与え、個人には与えない(P5)。
- Knowledge Catalog は Terraform のリソース名に旧名 `dataplex` が残っている。

---

## D27 テナント分離

- 区分: 必須
- 想定工数: 1h
- 関門: 3(2027-01-06)
- 依存: D17、D20

### 目的

テナント列を持つテーブルで、利用者が自分のテナントの行だけを見られるようにする。合格条件「テナント分離と列の保護」の前半を満たす。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/data/row_access.tf | 行アクセスポリシー(Terraform に専用リソースがなければ、`google_bigquery_job` で DDL を流すか、Dataform の `post_operations` で作る) |
| dataform/definitions/marts/*.sqlx の `post_operations` | テーブル再作成後に行アクセスポリシーを付け直す DDL |
| docs/data/tenant-isolation.md | 対象テーブル、ポリシー名、グループとテナントの対応表 |

### 詳細要件

- [ ] D27-R1 対象テーブルを列挙する。最低限、mart の (a)(b)(c) と、staging のうちテナント列を持つテーブル。
- [ ] D27-R2 ポリシーを次の形で作る。

  ```sql
  CREATE OR REPLACE ROW ACCESS POLICY tenant_a_only
  ON `data-lake.mart.mart_inference_quality`
  GRANT TO ('group:tenant-a-analysts@<domain>')
  FILTER USING (tenant_id = 'tenant-a');
  ```

  テナントが増えたときの書き方(テナントごとにポリシーを並べるか、利用者とテナントの対応表を参照する `SESSION_USER()` を使った1本のポリシーにするか)を比べて決める。
- [ ] D27-R3 運用者とパイプラインのサービスアカウントには、全行を見る `FILTER USING (TRUE)` のポリシーを付ける。ポリシーが1つでもあるテーブルでは、どのポリシーにも含まれない ID は0行になることを確かめる。
- [ ] D27-R4 Dataform の `type: "table"` は再作成のたびにポリシーが消える。増分テーブルの MERGE では消えないことも確かめ、`post_operations` で付け直すか、増分テーブルにして消えないようにするかを決める。
- [ ] D27-R5 マテリアライズドビュー(D21)、BigQuery Sharing(D26)、Data Studio(D24)との組み合わせで、ポリシーがどう効くかを確かめて記録する。

### 受け入れ基準

- [ ] テナントAの利用者で次を実行すると、0行になる。

  ```sql
  SELECT COUNT(*) FROM `data-lake.mart.mart_inference_quality` WHERE tenant_id != 'tenant-a';
  ```

- [ ] 同じ利用者で `WHERE` なしに数えた件数が、運用者で `tenant_id = 'tenant-a'` に絞った件数と一致する。
- [ ] どのグループにも入っていない利用者(データセットの閲覧権限だけを持つ)では0行になる。
- [ ] Dataform を再実行したあとも、上の結果が変わらない。

### 証拠

- docs/evidence/D27-tenant-a-query.txt: テナントAの利用者での実行結果
- docs/evidence/D27-policies.txt: `bq ls --row_access_policies` 相当の一覧(または `INFORMATION_SCHEMA.ROW_ACCESS_POLICIES`)

### 注意点

- 利用者の照会を `bq` で再現するには、その利用者でログインした端末が要る。サービスアカウントの借用(`--impersonate-service-account`)で代用する場合は、グループに検証用のサービスアカウントを入れる。

---

## D28 列の保護

- 区分: 必須
- 想定工数: 1.5h
- 関門: 3(2027-01-06)
- 依存: D17、P6

### 目的

送信元と宛先の IP アドレス列にポリシータグを付け、権限のない利用者にはハッシュ値を見せる。合格条件「テナント分離と列の保護」の後半を満たす。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/data/policy_tags.tf | 分類、ポリシータグ、データポリシー、IAM |
| infra/data/bigquery_tables.tf(D17 と共通) | 対象列の `policy_tags` の指定 |
| dataform の該当 SQLX | 列の説明と `bigqueryPolicyTags` の指定 |

GCP 上のリソース(data-lake、`asia-northeast1`):

- `google_data_catalog_taxonomy`(`activated_policy_types = ["FINE_GRAINED_ACCESS_CONTROL"]`)
- `google_data_catalog_policy_tag`(例: `network_identifier` の下に `ip_address`)
- `google_bigquery_datapolicy_data_policy`(`data_policy_type = "DATA_MASKING_POLICY"`、`data_masking_policy.predefined_expression = "SHA256"`)
- `google_data_catalog_policy_tag_iam_member`(`pii-readers` に `roles/datacatalog.categoryFineGrainedReader`)
- `google_bigquery_datapolicy_data_policy_iam_member`(マスクされた値を見る利用者に `roles/bigquerydatapolicy.maskedReader`)

### 詳細要件

- [ ] D28-R1 対象列を列挙する。S1 の `src_ip`、`dst_ip`(raw、staging、Iceberg の外部テーブル)と、IP を含む S4 の列(VPC Flow Logs の `jsonPayload.connection.src_ip` など)。S4 のように入れ子の列にポリシータグを付けられるかを確かめる。
- [ ] D28-R2 マスクの方式を SHA256 にする。同じ IP は同じハッシュになるので、権限のない利用者でも集計や結合ができる。ハッシュから元の IP を推測される危険(IPv4 は空間が小さく総当たりできる)を記録し、より強い方式(`DEFAULT_MASKING_VALUE`、ソルトつきのカスタムマスキングルーチン)と比べる。
- [ ] D28-R3 権限を3段にする。
  - `pii-readers`: `categoryFineGrainedReader` で平文を見る。
  - `no-pii-analysts`: `maskedReader` でハッシュ値を見る。
  - どちらでもない利用者: 列を選ぶとアクセス拒否になる。`SELECT * EXCEPT(src_ip, dst_ip)` は通る。
- [ ] D28-R4 Dataflow と Dataform のサービスアカウントは、書き込みに平文が要るかを確かめ、要る場合だけ `categoryFineGrainedReader` を与える。
- [ ] D28-R5 Iceberg テーブル(D14)のポリシータグの扱い(BigLake テーブルでの列レベルのアクセス制御)を確かめ、Spark から読んだときにも効くかを記録する。

### 受け入れ基準

- [ ] `no-pii-analyst` で `SELECT src_ip FROM ... LIMIT 5` を実行すると、64文字の16進のハッシュ値が返る。
- [ ] `pii-reader` で同じクエリを実行すると、IP アドレスが返る。
- [ ] どちらの権限もない利用者では `Access Denied: ... policy tag` で失敗する。
- [ ] `no-pii-analyst` のハッシュ値が、`TO_HEX(SHA256(src_ip))` を平文から計算した値と一致する(マスクの定義の確認)。

### 証拠

- docs/evidence/D28-masked-vs-clear.txt: 3種類の利用者での結果
- docs/evidence/D28-policy-tags.txt: 分類とデータポリシーの一覧

### 注意点

- ポリシータグの分類はリージョンごとのリソース。データセットと同じロケーションに作る。
- `SHA256` のマスクは BYTES ではなく文字列で返る型の扱いになる。列の型が STRING であることを確かめる。

---

## D29 カタログと来歴

- 区分: 必須
- 想定工数: 1.5h
- 関門: 3(2027-01-06)
- 依存: D7、D19

### 目的

Knowledge Catalog(旧 Dataplex Universal Catalog)で全テーブルを検索でき、S1 から mart までのリネージがつながって見え、主要指標の定義が用語集にある状態にする。合格条件「品質と来歴」の後半を満たす。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/data/catalog.tf | API の有効化、用語集、用語、エントリへの紐づけ、カスタムのリネージ |
| docs/data/glossary.md | 用語の定義(用語集の元データ) |

GCP 上のリソース:

- API: `dataplex.googleapis.com`、`datalineage.googleapis.com`、`datacatalog.googleapis.com`
- 用語集: `google_dataplex_glossary`、`google_dataplex_glossary_term`(Terraform プロバイダに未対応ならその旨と代替手段を記録する)
- 用語集のカテゴリ: `google_dataplex_glossary_category`
- 必要に応じて、エントリグループとアスペクト(`google_dataplex_entry_group`、`google_dataplex_aspect_type`)

### 詳細要件

- [ ] D29-R1 BigQuery、Cloud Storage、Pub/Sub、Bigtable のリソースが自動でカタログに載ることを確かめる。Iceberg テーブル(Lakehouse のカタログ)が載るか、載らない場合の扱いを記録する。
- [ ] D29-R2 Data Lineage API を data-proc と data-lake の両方で有効にし、次の各段のリネージが自動で記録されることを確かめる。
  - Pub/Sub トピック → Dataflow → BigQuery(Dataflow のリネージ機能を有効にする。ジョブのパイプラインオプション `--experiments=enable_lineage` などを確認して付ける)
  - BigQuery の raw → staging → mart(BigQuery のクエリジョブから自動)
  - Dataform の実行(BigQuery のジョブとして記録される)
- [ ] D29-R3 自動で取れない区間(例: 擬似オンプレの VM → Pub/Sub、Spark → Iceberg、Datastream → BigQuery)を洗い出し、Data Lineage API でカスタムのプロセス、実行、リネージイベントを書いて1本につなぐ。どの区間をカスタムで書いたかを記録する。
- [ ] D29-R4 主要指標を用語集に登録する。最低限、`ECNマーク率`、`CNP率`、`マイクロバースト`、`初回トークンまでの時間(TTFT)`、`輻輳スコア`、`テナント`、`ジョブ`。定義は D20 の式と一致させ、該当する列(mart の列)に紐づける。
- [ ] D29-R5 各テーブルと主要な列に説明(description)を付ける。Dataform の `description` と `columns` で付け、Terraform で作るテーブルは `description` に書く。

### 受け入れ基準

- [ ] カタログの検索で `mart_job_congestion` や `ecn_mark_rate` を検索すると、該当のテーブルと用語が出る。

  ```bash
  gcloud dataplex entries search "ecn_mark_rate" --project=data-lake --location=global
  ```

- [ ] `mart_latency_vs_congestion` のリネージのグラフで、上流をたどると S1 の Pub/Sub トピック(とカスタムで足した擬似オンプレのノード)まで1本につながる。
- [ ] 用語 `ECNマーク率` から、紐づけた列にたどれる。

### 証拠

- docs/evidence/D29-lineage-graph.png: S1 から mart までのリネージ
- docs/evidence/D29-search.txt: 検索の結果
- docs/evidence/D29-glossary.png: 用語集と列の紐づけ

### 注意点

- リネージの保持は30日程度で、作り直したリソースのリネージは新しく記録し直しになる。証拠の取得は X10 の再構築のあとにもう一度行う。
- gcloud のコマンド群(`gcloud dataplex`)と API の版は変わりやすい。実在するコマンドを `--help` で確かめてから runbook に書く。

---

## D30 データ品質

- 区分: 必須
- 想定工数: 1h
- 関門: 3(2027-01-06)
- 依存: D17、生成器

### 目的

raw と staging にデータ品質スキャンを設定し、生成器が注入した不正レコードを検出する。D22 の DAG がこの結果で下流を止める。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/data/dq_scans.tf | `google_dataplex_datascan`(`data_quality_spec`)を raw と staging の主要テーブルに |
| docs/data/data-quality.md | ルールの一覧、閾値、注入する不正と検出するルールの対応表 |

### 詳細要件

- [ ] D30-R1 対象テーブルを決める。最低限、`raw.flow_records`(D6 の直行経路)、`raw.inference_traces`、`staging.stg_flow_records`、`staging.stg_inference_traces`。
- [ ] D30-R2 生成器で注入できる不正(00-common/02-generator.md の不正レコード)と、それを検出するルールを1対1で表にする。例:

  | 注入する不正 | ルール | 種類 |
  | --- | --- | --- |
  | `bytes` が負 | `range_expectation`(`min_value: 0`) | 行 |
  | `event_id` が空 | `non_null_expectation` | 行 |
  | `tenant_id` が台帳にない | `sql_assertion`(台帳との反結合が0行) | 集約 |
  | ECN マーク数 > パケット数 | `row_condition_expectation` | 行 |
  | `event_id` の重複(staging) | `uniqueness_expectation` | 列 |
  | 当日の行数が極端に少ない | `table_condition_expectation`(`COUNT(*) > N`) | 表 |

- [ ] D30-R3 各ルールの `threshold`(合格とみなす行の割合)と `dimension`(`VALIDITY`、`COMPLETENESS`、`UNIQUENESS` など)を決める。raw は不正を含みうるので閾値を緩く、staging は不正を除外したあとなので厳しくする。
- [ ] D30-R4 `execution_spec.trigger` は `on_demand` にし、D22 の DAG から実行する。`incremental_field` を使って当日のパーティションだけを走査する(または `row_filter` で `event_date = @run_date` に絞る)。
- [ ] D30-R5 結果を BigQuery にエクスポートする(`post_scan_actions.bigquery_export`)。結果のテーブルを Knowledge Catalog のテーブルのページで見られるように公開する設定(`data_quality_spec` の公開ラベル)を確かめる。

### 受け入れ基準

- [ ] 不正なしの日のスキャンが `passed = true` になる。
- [ ] 生成器で不正レコードを注入した日のスキャンが `passed = false` になり、表の各ルールが期待どおりに失敗する。

  ```bash
  gcloud dataplex datascans jobs list --datascan=dq-raw-flow-records --location=asia-northeast1 --project=data-lake
  ```

- [ ] エクスポート先のテーブルで、ルール別の失敗行数が取れる。

### 証拠

- docs/evidence/D30-scan-pass.txt、D30-scan-fail.txt: 正常日と注入日のスキャン結果
- docs/data/data-quality.md の対応表

### 注意点

- データ品質スキャンは走査量に応じて課金される。当日のパーティションだけに絞る。
- Terraform の `google_dataplex_datascan` は `data` ブロックに対象テーブルの完全なリソース名(`//bigquery.googleapis.com/projects/.../datasets/.../tables/...`)を書く。

---

## D31 機微情報の検査

- 区分: 必須
- 想定工数: 0.5h
- 関門: 3(2027-01-06)
- 依存: D17、D29

### 目的

Sensitive Data Protection(旧 Cloud DLP)で raw を走査し、IP アドレスなどの機微情報がどの列にあるかを検出して、カタログに反映する。D28 でタグを付けた列と検出結果が一致するかを確かめる。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/data/sdp.tf | 検査テンプレートと、データプロファイルの構成か検査ジョブのトリガー |
| docs/data/sensitive-data.md | 検出する情報の種類、走査範囲、結果、D28 との突き合わせ |

GCP 上のリソース:

- `google_data_loss_prevention_inspect_template`(情報の種類に `IP_ADDRESS`、`EMAIL_ADDRESS` など。必要ならカスタムの情報の種類でテナント ID の形式)
- 次のどちらかを選ぶ。
  - データプロファイル: `google_data_loss_prevention_discovery_config`(BigQuery を対象、結果を Knowledge Catalog に公開する `publish_to_dataplex_catalog` 相当のアクション)
  - 検査ジョブ: `google_data_loss_prevention_job_trigger`(`inspect_job.storage_config.big_query_options`、`actions.publish_findings_to_cloud_data_catalog` と `save_findings`)

### 詳細要件

- [ ] D31-R1 データプロファイル(継続的、データセット全体)と検査ジョブ(指定テーブル、サンプリング)のどちらにするかを、費用と課題の要件(raw を走査し、結果をカタログに反映)から決める。
- [ ] D31-R2 走査範囲を raw に限り、サンプリング(行数の上限か割合)を設定して費用を抑える。
- [ ] D31-R3 結果を Knowledge Catalog に公開し、テーブルのページで機微情報の検出結果が見られるようにする。検出結果は BigQuery の `governance` データセット(CMEK、ラベルつき)にも保存する。
- [ ] D31-R4 検出された列と、D28 でポリシータグを付けた列を突き合わせる。タグが付いていない列で機微情報が検出されたら、D28 の対象に足す。

### 受け入れ基準

- [ ] raw の `src_ip`、`dst_ip` で `IP_ADDRESS` が検出される。
- [ ] カタログのテーブルのページに検出結果(またはデータプロファイル)が表示される。
- [ ] D28 との突き合わせの表で、漏れが0件である。

### 証拠

- docs/evidence/D31-findings.txt: 検出結果のクエリと出力
- docs/evidence/D31-catalog.png: カタログでの表示

### 注意点

- Sensitive Data Protection は走査量に課金される。毎秒数百件の生成器で数日分なら小さいが、サンプリングは必ず入れる。
- VPC Service Controls の境界に `dlp.googleapis.com` を含めるかを N11 で決めておく。境界外のサービスとして扱うと、raw を読めなくなる。
