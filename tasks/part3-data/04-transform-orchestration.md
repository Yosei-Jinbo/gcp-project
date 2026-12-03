# 第3部 データ分析基盤 / 変換とオーケストレーション

> 出典: gcp-project-all.md 第3部「変換とオーケストレーション」D19、D20、D21、D22

## このセクションのゴール

raw に入った S1〜S5 を、Dataform で staging、mart の3層に整える。マート (a)(b)(c) が生成器の正解と一致し、Airflow の日次 DAG が「取り込み → Spark → 品質スキャン → Dataform → 通知」を順に回し、品質スキャンが失敗した日は mart を更新しない状態にする。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| D19 | Dataform | 必須 | 4h | 3(2027-01-06) | D6、D7、D12、D17 |
| D20 | マート | 必須 | 4h | 3(2027-01-06) | D19、D11、D4 |
| D21 | マテリアライズドビュー | 必須 | 1.5h | 3(2027-01-06) | D20 |
| D22 | 日次ワークフロー | 必須 | 3h | 3(2027-01-06) | D15、D19、D30 |

## 前提

- D17 で raw、staging、mart の3データセットが data-lake に作られ、CMEK(P6)が付いている。
- D6 の BigQuery サブスクリプション経路と D12 の Dataflow 経路で、raw に S1、S2 が入っている。D4 で S3 の複製テーブル、D5 で S4 のログテーブルがある。
- 生成器(00-common/02-generator.md)が、シードを固定したときの正解集計を CSV か BigQuery テーブル(`truth` データセット)に出力できる。
- Dataform の実行用サービスアカウント(P5)が、raw の読み取りと staging、mart の書き込みをデータセット単位で持つ。

---

## D19 Dataform

- 区分: 必須
- 想定工数: 4h
- 関門: 3(2027-01-06)
- 依存: D6、D7、D12、D17

### 目的

raw から staging、mart への変換を SQL のコードとしてリポジトリに置き、依存関係、増分処理、品質の検査を Dataform に任せる。D20 のマート、D22 の日次 DAG、E2 の CI(コンパイルとドライラン)、E8 のスキーマ起点の生成が、この構成を前提にする。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| dataform/workflow_settings.yaml | 既定プロジェクト、既定データセット、既定ロケーション、`vars`(環境名、対象日) |
| dataform/definitions/sources/ | raw テーブルの宣言(`type: "declaration"`)。S1、S2、S3(Datastream の複製)、S4、Iceberg テーブル |
| dataform/definitions/staging/ | `stg_flow_records`、`stg_inference_traces`、`stg_jobs`、`stg_tenants` などの増分テーブル |
| dataform/definitions/marts/ | `mart_inference_quality`(a)、`mart_job_congestion`(b)、`mart_latency_vs_congestion`(c) |
| dataform/definitions/assertions/ | 単独のアサーション(正解との突き合わせ、行数の下限など) |
| dataform/includes/ | 共通の JavaScript(`constants.js`、`partition_filter.js`、テナント ID の正規化関数など) |
| dataform/README.md | 層の責務、命名規則、ローカルでのコンパイル手順 |
| infra/data/dataform.tf | リポジトリ、リリース構成、ワークフロー構成 |

GCP 上に作るリソース(data-proc に置く):

- `google_dataform_repository`(Git リモートに GitHub の単一リポジトリを指定。トークンは Secret Manager に置き、`git_remote_settings.authentication_token_secret_version` で参照する)
- `google_dataform_repository_release_config` × 2(`dev`、`prod`)
- `google_dataform_repository_workflow_config` × 2(`dev`、`prod`)
- Dataform のサービスエージェントと、実行用サービスアカウントへの `roles/iam.serviceAccountTokenCreator` の付与

### 詳細要件

- [ ] D19-R1 `dataform/` を単一リポジトリのサブディレクトリに置き、`google_dataform_repository` の `git_remote_settings` で `main` を既定ブランチにする。Dataform のリポジトリ内のパスはサブディレクトリを指す設定(`workspace_compilation_overrides` ではなく、リポジトリの構成)で合わせる。
- [ ] D19-R2 層の責務を次のとおりに決め、README に書く。
  - sources: raw の宣言だけ。変換しない。
  - staging: 型の変換、列名の統一、重複の除去、不正レコードの除外、テナント ID とジョブ ID の正規化。1ソース1テーブルを原則にする。
  - marts: 業務の問い(D20 の (a)(b)(c))に答える集計。staging どうしの結合はここで行う。
- [ ] D19-R3 命名規則を決める。`stg_<source>`、`mart_<subject>`、アサーションは `assert_<table>_<check>`。列名はスネークケース、時刻列は `_ts`(TIMESTAMP)、日付列は `_date`。
- [ ] D19-R4 staging の主要テーブルは `type: "incremental"` にする。各テーブルについて次を決めて SQLX の `config` に書く。
  - `uniqueKey`: 重複を上書きするキー。S1 は `event_id`、S2 は `request_id`、S3 は主キー(`job_id`、`tenant_id`)。
  - `bigqueryOptions.partitionBy` と `clusterBy`: D17 の物理設計と一致させる。
  - `bigqueryOptions.updatePartitionFilter`: MERGE 時に対象テーブルを全走査しないための条件。遅延の上限(10分)と Dataflow の許容遅延から、「直近2日のパーティションだけを MERGE の対象にする」などと根拠つきで決める。
  - 増分の抽出条件: `${when(incremental(), ...)}` で、取り込み時刻(`ingest_ts` か `_PARTITIONTIME`)が対象テーブルの最大値から余裕幅を引いた時刻より後の行だけを読む。余裕幅は遅延の上限から決める。
- [ ] D19-R5 Datastream で複製した S3 は、削除が論理削除列(`datastream_metadata.is_deleted` など、実際に出る列を確認して使う)で表れるか物理削除で表れるかを確かめ、staging で「現在有効な行」だけを返すビューか増分テーブルにする。
- [ ] D19-R6 アサーションを次の3種類で入れる。
  - 組み込み: `uniqueKey`、`nonNull`、`rowConditions`(例: `bytes >= 0`、`ecn_marks <= packets`)。
  - 単独のアサーション: 正解データとの差分が0行であること(D20-R8 と共通)。
  - 鮮度: staging の最新 `event_ts` が実行時刻から一定時間以内であること。
- [ ] D19-R7 依存関係は `ref()` だけで表し、テーブル名を直接書かない。`dataform compile` の結果で依存グラフが S1 → staging → mart とつながることを確かめる。
- [ ] D19-R8 開発用と本番用を分ける。
  - リリース構成 `dev`: `git_commitish` を作業ブランチか `main`、`code_compilation_config` で `default_database` を data-lake、`schema_suffix` を `_dev`(データセット名は `staging_dev`、`mart_dev` になる)、`vars.env = "dev"`。
  - リリース構成 `prod`: `git_commitish = "main"`、接尾辞なし、`vars.env = "prod"`。
  - ワークフロー構成 `dev`: 手動実行だけ(cron なし)。
  - ワークフロー構成 `prod`: 単独の定期実行は持たせず、D22 の Airflow から呼ぶ。理由を README に書く(実行の順序を Airflow に一本化するため)。
  - 両方とも `invocation_config.service_account` に実行用サービスアカウントを指定する。
- [ ] D19-R9 `_dev` のデータセットは D17 と同じ CMEK とラベルで Terraform から作り、有効期限を短く(例: テーブルの既定有効期限7日)設定する。
- [ ] D19-R10 `includes/constants.js` に、許容遅延、ウィンドウ幅、マイクロバーストの閾値など、生成器と Beam のパイプラインと共有する定数を置く。値の出どころ(どの設定ファイルと一致させるか)をコメントに書く。

### 受け入れ基準

- [ ] `npx @dataform/cli compile` がエラーなしで終わり、出力の依存グラフに sources → staging → marts の順でノードが並ぶ。
- [ ] `gcloud dataform` ではなく Terraform で作ったリリース構成 `dev` からコンパイル結果が作られ、ワークフロー呼び出し(`dataform workflow invocations` の API か コンソールでの確認)が `SUCCEEDED` になる。
- [ ] 同じ日の S1 を2回流して(生成器の重複注入を最大にして)も、`stg_flow_records` の `event_id` の重複が0件になる。

  ```sql
  SELECT event_id, COUNT(*) c FROM `data-lake.staging.stg_flow_records`
  WHERE event_date = @d GROUP BY 1 HAVING c > 1;  -- 0行
  ```

- [ ] 増分実行のジョブの走査バイト数が、全量の再作成より小さい(`INFORMATION_SCHEMA.JOBS` の `total_bytes_processed` で比べる)。
- [ ] わざと負のバイト数を持つ行を raw に入れると、`rowConditions` のアサーションが失敗する。
- [ ] `dev` で実行した結果が `staging_dev`、`mart_dev` にだけ書かれ、本番のデータセットが変わらない。

### 証拠

- docs/evidence/D19-compile-graph.txt: `dataform compile --json` の依存関係の抜粋
- docs/evidence/D19-invocation-dev-prod.txt: dev と prod のワークフロー呼び出しの結果
- docs/evidence/D19-incremental-bytes.txt: 増分と全量の走査バイト数の比較クエリと結果
- docs/evidence/D19-assertion-fail.txt: アサーションを失敗させたときの出力

### 関連する設計判断

- docs/adr/0350-dataform-layering-and-incremental.md(層の責務、増分キー、updatePartitionFilter の決め方)
- docs/adr/0356-orchestration-roles.md(Dataform、Airflow、Workflows の役割分担。08-design-decisions.md を参照)

### 注意点

- Terraform のリソース名は `google_dataform_*`。一部は `google-beta` プロバイダにしかない時期があるので、使うプロバイダを確認する。
- Dataform のサービスエージェント(`service-<番号>@gcp-sa-dataform.iam.gserviceaccount.com`)に、実行用サービスアカウントの借用権限と Secret Manager の読み取り権限が要る。忘れるとコンパイルが通っても実行が失敗する。
- VPC Service Controls の境界(N11)を強制にしたあと、Dataform の API(`dataform.googleapis.com`)が境界内で使えるか、GitHub への到達がどの経路になるかを先に確かめる。

---

## D20 マート

- 区分: 必須
- 想定工数: 4h
- 関門: 3(2027-01-06)
- 依存: D19、D11、D4

### 目的

基盤の利用者が見る3つの集計を作る。(a) は D21、D24、D26、D27 の対象、(b) は D25 と X3 の対象、(c) は X4 の対象になる。第6部の特徴量(M1)もここから作る。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| dataform/definitions/marts/mart_inference_quality.sqlx | (a) テナント別・モデル別の推論品質 |
| dataform/definitions/marts/mart_job_congestion.sqlx | (b) ジョブ別の輻輳指標とマイクロバースト回数 |
| dataform/definitions/marts/mart_latency_vs_congestion.sqlx | (c) 推論の遅延とネットワーク輻輳の突き合わせ |
| dataform/definitions/assertions/assert_mart_*_matches_truth.sqlx | 正解との突き合わせ |
| docs/data/marts.md | 各マートの粒度、列定義、計算式、想定クエリ |

### 詳細要件

#### (a) mart_inference_quality

- [ ] D20-R1 粒度を「テナント × モデル × 1分」にする。1分を選んだ理由(ダッシュボードの表示粒度と、分位点を出すのに十分な件数)を docs/data/marts.md に書く。
- [ ] D20-R2 列を次のとおりにする。

  | 列 | 型 | 定義 |
  | --- | --- | --- |
  | window_start_ts | TIMESTAMP | 1分ウィンドウの開始(イベント時刻) |
  | tenant_id | STRING | テナント |
  | model_id | STRING | モデル |
  | request_count | INT64 | リクエスト件数 |
  | input_tokens_sum / output_tokens_sum | INT64 | トークン数の合計 |
  | ttft_p50_ms / ttft_p90_ms / ttft_p99_ms | FLOAT64 | 初回トークンまでの時間の分位点 |
  | ttft_avg_ms | FLOAT64 | 平均 |
  | event_date | DATE | パーティション列 |

- [ ] D20-R3 分位点の計算方式を決める。正解と「完全に一致」させる比較には厳密な分位点が要るので、次のどちらかにする。
  - 厳密: `PERCENTILE_CONT(ttft_ms, 0.9) OVER (PARTITION BY ...)` を使い、生成器も同じ定義(線形補間)で正解を出す。
  - 近似: `APPROX_QUANTILES(ttft_ms, 100)[OFFSET(90)]` を使い、正解との比較は許容誤差つきにする。この場合は合格条件「完全に一致」の対象から外す列として明記する。
  - どちらにしたかと、生成器の正解の定義を一致させた方法を ADR に書く。X4 の近似集計の比較材料にもなる。

#### (b) mart_job_congestion

- [ ] D20-R4 粒度を「ジョブ × 1分」にし、日次の集計ビュー(ジョブ × 日)を別に作る。
- [ ] D20-R5 列と式を次のとおりにする。

  | 列 | 定義 |
  | --- | --- |
  | job_id、tenant_id | D11 で付けたジョブとテナント |
  | bytes_sum、packets_sum | フロー計測の合計 |
  | ecn_mark_rate | `SUM(ecn_marks) / NULLIF(SUM(packets), 0)` |
  | cnp_rate | `SUM(cnp_count) / NULLIF(SUM(packets), 0)` |
  | queue_len_max、queue_len_p99 | キュー長の最大と99%点 |
  | microburst_count | D10 の検出結果(Dataflow が書いた検出テーブル)のうち、区間の開始がこの1分に入る件数 |
  | congestion_score | 輻輳の総合指標。式(例: `ecn_mark_rate` と `cnp_rate` の加重和)と重みの根拠を書く |

- [ ] D20-R6 ECN マーク率と CNP 率は、D8 の1分幅・10秒スライドの集計と同じ定義(分母がパケット数)にそろえる。Dataflow 側の値と mart の値を突き合わせるクエリを用意する。

#### (c) mart_latency_vs_congestion

- [ ] D20-R7 S2(推論トレース)、S1(フロー計測)、S3(ジョブ台帳)を結合する。結合キーと時間の合わせ方を決める。
  - S2 の `tenant_id` → S3 のテナント台帳 → そのテナントが動かしているジョブ(推論ジョブ)の `job_id`。
  - S1 は D11 で `job_id` が付いているので、`job_id` と1分ウィンドウで (b) と結合する。
  - 台帳が更新される(ジョブの開始、終了、テナントの変更)ので、結合はイベント時刻時点で有効な台帳の行を使う。Datastream の複製に有効期間がない場合は、staging で `valid_from`、`valid_to` を組み立てる方法を決める。
  - 粒度は「テナント × モデル × 1分」とし、(a) の推論品質と (b) の輻輳指標を横に並べる。相関係数などの統計は mart では計算せず、利用側に任せるか別ビューにする。

#### 正解との照合

- [ ] D20-R8 生成器の正解(`truth.inference_quality`、`truth.job_congestion` など)と mart を `FULL OUTER JOIN` で突き合わせ、差分行が0件であることを検査する単独のアサーションを (a)(b)(c) それぞれに作る。浮動小数の比較は、丸めの桁(例: 小数第6位)を決めて `ROUND` してから比べる。
- [ ] D20-R9 突き合わせの対象期間を、Dataflow の許容遅延が過ぎて確定した期間(現在時刻 − 10分 − 余裕)に限る。未確定の区間を比べて失敗しないようにする。
- [ ] D20-R10 各マートの想定クエリ(ダッシュボード、API、BigQuery Sharing の利用者が投げるもの)を docs/data/marts.md に3本ずつ書き、パーティション列とクラスタ列(D17)をそれに合わせる。

### 受け入れ基準

- [ ] 生成器を固定シード、重複・順序入れ替え・遅延を注入した設定で流し、確定後に D20-R8 のアサーションが3つとも成功する。
- [ ] 次のような差分クエリが0行を返す(例は (a))。

  ```sql
  SELECT * FROM `data-lake.mart.mart_inference_quality` m
  FULL OUTER JOIN `data-lake.truth.inference_quality` t
    USING (window_start_ts, tenant_id, model_id)
  WHERE m.request_count IS DISTINCT FROM t.request_count
     OR ROUND(m.ttft_p90_ms, 6) IS DISTINCT FROM ROUND(t.ttft_p90_ms, 6);
  ```

- [ ] Cloud SQL のジョブ台帳でテナントの割り当てを変えると、変更後の時刻以降の (c) の行のテナントが変わる(合格条件「CDC」と共通)。
- [ ] (b) の `microburst_count` の合計が、生成器が注入したバースト区間の数と一致する(合格条件「検出の一致」と共通)。

### 証拠

- docs/evidence/D20-truth-diff-a.txt、D20-truth-diff-b.txt、D20-truth-diff-c.txt: 差分クエリと0行の結果
- docs/evidence/D20-cdc-effect-c.txt: 台帳変更前後の (c) の比較
- docs/data/marts.md(提出物そのもの)

### 関連する設計判断

- docs/adr/0351-mart-grain-and-quantiles.md(粒度、分位点の厳密と近似、輻輳指標の式)

### 注意点

- 「完全一致」の判定を崩す要因は、浮動小数の丸め、タイムゾーン(すべて UTC で持つ)、ウィンドウ境界の含み方(開始を含み終了を含まない)、遅延データの確定タイミングの4つ。生成器と Beam と SQL で同じ約束にする。
- (c) の結合はデータ量のわりに重くなりやすい。X4 で実行計画を読むので、最初は素直に書いてよい。

---

## D21 マテリアライズドビュー

- 区分: 必須
- 想定工数: 1.5h
- 関門: 3(2027-01-06)
- 依存: D20

### 目的

マート (a) を、Dataform の増分テーブルとは別にマテリアライズドビューでも作り、BigQuery が増分で更新することを確かめる。両者の使い分けを判断する材料にする。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| dataform/definitions/marts/mv_inference_quality.sqlx | `type: "view"`、`materialized: true` の定義 |
| docs/data/mv-vs-incremental.md | 比較の記録 |

GCP 上のリソース: BigQuery のマテリアライズドビュー `data-lake.mart.mv_inference_quality`(Dataform から作る。Terraform の `google_bigquery_table` の `materialized_view` ブロックで作る方式との比較も記録する)。

### 詳細要件

- [ ] D21-R1 マテリアライズドビューの制約を調べ、(a) をそのまま書けるかを判断する。確かめる点は次のとおり。
  - 増分更新できる集計関数(`COUNT`、`SUM`、`AVG`、`MIN`、`MAX`、`APPROX_COUNT_DISTINCT`、`HLL_COUNT.*` など)と、できないもの(`PERCENTILE_CONT` のような分析関数、`APPROX_QUANTILES` は増分では使えない)。
  - 結合の制約(増分更新を保つには内部結合の形に制限がある)。
  - 非決定的な関数(`CURRENT_TIMESTAMP` など)が使えないこと。
- [ ] D21-R2 分位点を増分のマテビューで出せない場合は、次のどれかにする。
  - 件数、合計、平均だけをマテビューにし、分位点は Dataform 側に残す。
  - `allow_non_incremental_definition = true` にして非増分のマテビューにし、`max_staleness` で鮮度を決める。
  - どちらを選んだかと理由を docs/data/mv-vs-incremental.md に書く。
- [ ] D21-R3 `enable_refresh = true`、`refresh_interval_minutes` を決める(既定30分。鮮度と費用から決める)。パーティション列を基表と合わせ、パーティション単位で無効化されるようにする。
- [ ] D21-R4 基表は `stg_inference_traces`(staging)にする。基表が増分テーブルの MERGE で更新されたとき、マテビューのどのパーティションが無効になるかを確かめる。

### 受け入れ基準

- [ ] 次のクエリで、最終更新時刻と更新の状態が取れる。

  ```sql
  SELECT table_name, last_refresh_time, refresh_watermark
  FROM `data-lake.mart.INFORMATION_SCHEMA.MATERIALIZED_VIEWS`;
  ```

- [ ] 基表に新しいパーティションの行を足したあとの自動更新のジョブが、`INFORMATION_SCHEMA.JOBS` で `job_type = 'QUERY'` かつ対象がマテビューのジョブとして見え、走査バイト数が全量より小さい(増分で更新された)。
- [ ] 基表を直接集計するクエリを投げたとき、実行計画(またはジョブの統計の `materialized_view_statistics`)でマテビューが使われた(スマートチューニング)ことを確かめる。
- [ ] マテビューの結果と Dataform の (a) の件数・合計が一致する。

### 証拠

- docs/evidence/D21-mv-refresh.txt: `INFORMATION_SCHEMA.MATERIALIZED_VIEWS` と自動更新ジョブの統計
- docs/evidence/D21-smart-tuning.txt: マテビューが使われたことを示すジョブ統計
- docs/data/mv-vs-incremental.md

### 関連する設計判断

- docs/adr/0352-materialized-view-vs-dataform-incremental.md

### 注意点

- マテビューは基表と同じデータセット、同じ CMEK の扱いになる。基表のデータセットと別に作ろうとすると失敗する場合がある。
- 行アクセスポリシー(D27)を基表に付けると、マテビューの作成や利用に制約がかかる。D27 と組み合わせたときの挙動も確かめて記録する。

---

## D22 日次ワークフロー

- 区分: 必須
- 想定工数: 3h
- 関門: 3(2027-01-06)
- 依存: D15、D19、D30

### 目的

日次で回す処理を1本の DAG にまとめ、品質スキャンが失敗した日は Dataform の実行と mart の更新を止める。合格条件「品質と来歴」の前半(不正レコードを注入した日の DAG が止まる)を満たす。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| dags/daily_pipeline.py | 日次 DAG |
| dags/config/daily_pipeline.yaml | 環境ごとの値(プロジェクト、バケット、Dataform の構成名、スキャン名) |
| dags/tests/test_daily_pipeline.py | DAG の読み込みとタスク依存の単体テスト |
| infra/data/airflow.tf | 環境(`google_composer_environment`)。`count` か変数で作成と破棄を切り替える |
| docs/runbook.md の該当節 | 環境の作成、DAG の配置、破棄の手順 |

GCP 上に作るリソース(data-proc):

- `google_composer_environment`(Airflow 3 系か 2 系の最新のイメージ、環境サイズは最小、限定公開 IP、Shared VPC のサブネット、専用サービスアカウント、CMEK)
- 環境用のサービスアカウントと、Dataproc(Spark)、Dataform、Dataplex、BigQuery、Pub/Sub への最小権限

### 詳細要件

- [ ] D22-R1 タスクを次の順に組む。

  | 順 | タスク ID | オペレータ | 内容 |
  | --- | --- | --- | --- |
  | 1 | `wait_batch_landing` | `GCSObjectsWithPrefixExistenceSensor`(`mode="reschedule"`) | S5 の当日分が Cloud Storage に届くのを待つ |
  | 2 | `spark_ingest_iceberg` | `DataprocCreateBatchOperator` | D15 のサーバーレスバッチで Iceberg に書く |
  | 3 | `dq_scan_raw`、`dq_scan_staging` | `DataplexRunDataQualityScanOperator`(もしくは `DataplexCreateOrUpdateDataQualityScanOperator` との組み合わせ) | D30 の品質スキャンを実行する |
  | 4 | `check_dq_result` | `DataplexDataQualityJobStatusSensor` か、結果を読んで失敗させる `PythonOperator` | スキャン結果が不合格ならタスクを失敗させる |
  | 5 | `dataform_compile` | `DataformCreateCompilationResultOperator` | リリース構成 `prod` でコンパイル |
  | 6 | `dataform_run` | `DataformCreateWorkflowInvocationOperator`(`asynchronous=True`)+ `DataformWorkflowInvocationStateSensor` | staging、mart を更新する |
  | 7 | `notify_done` | `PubSubPublishMessageOperator` | 完了通知を Pub/Sub に出す(後続の購読者がメールや Chat に流す) |
  | 8 | `notify_failed` | `PubSubPublishMessageOperator`(`trigger_rule="one_failed"`) | 失敗通知 |

- [ ] D22-R2 品質スキャンが失敗したときに下流を止める方法を決める。`DataplexRunDataQualityScanOperator` の `fail_on_dq_failure=True` を使う方式と、結果を読んで `AirflowFailException` を出す方式を比べ、どちらかにする。下流のタスクは既定の `trigger_rule="all_success"` のままにし、上流の失敗で `upstream_failed` になることを確かめる。
- [ ] D22-R3 DAG の `schedule` は日次(例: `0 1 * * *` UTC)、`catchup=False`、`max_active_runs=1`。データの対象日は `{{ ds }}` で渡し、Spark、Dataform(`vars` の `run_date`)、スキャンの対象パーティションをすべて同じ日にそろえる。
- [ ] D22-R4 各タスクは冪等にする。同じ日を再実行しても Iceberg と mart が重複しないことを、Spark 側の上書き(パーティション単位の `overwrite` か `MERGE INTO`)と Dataform の増分の `uniqueKey` で保証する。
- [ ] D22-R5 再試行は `retries=2`、`retry_delay=5分`。品質スキャンの不合格は再試行しても結果が変わらないので、`check_dq_result` は `retries=0` にする。
- [ ] D22-R6 接続情報やプロジェクト ID を DAG に直書きせず、`dags/config/daily_pipeline.yaml` か Airflow の変数から読む。鍵ファイルは使わず、環境のサービスアカウントで認証する。
- [ ] D22-R7 環境は使う日だけ作る。`infra/data/airflow.tf` を `var.enable_airflow` で切り替え、DAG は Terraform か CI で環境のバケットに同期する。破棄しても DAG のコードはリポジトリに残る。
- [ ] D22-R8 DAG の単体テストで、DAG が読み込めること、タスクの依存の順序、`check_dq_result` の下流に `dataform_compile` があることを検査する(E2 の CI でも走らせる)。

### 受け入れ基準

- [ ] 正常なデータの日に DAG を実行すると、全タスクが成功し、mart の当日パーティションが更新され、完了通知が Pub/Sub に届く。
- [ ] 生成器で不正レコードを注入した日に実行すると、`check_dq_result` が失敗し、`dataform_compile` と `dataform_run` が `upstream_failed` になり、mart の当日パーティションの最終更新時刻が変わらない。

  ```sql
  SELECT partition_id, last_modified_time
  FROM `data-lake.mart.INFORMATION_SCHEMA.PARTITIONS`
  WHERE table_name = 'mart_job_congestion' AND partition_id = FORMAT_DATE('%Y%m%d', @d);
  ```

- [ ] 同じ日を2回実行しても、mart の行数が変わらない。
- [ ] `terraform apply -var enable_airflow=false` で環境が消え、再度 `true` にすると同じ DAG が動く。

### 証拠

- docs/evidence/D22-dag-success.png: 正常日のグラフビュー
- docs/evidence/D22-dag-dq-stop.png: 品質スキャンで止まった日のグラフビュー
- docs/evidence/D22-mart-not-updated.txt: 止まった日の mart のパーティション更新時刻
- docs/evidence/D22-dag-test.txt: 単体テストの結果

### 関連する設計判断

- docs/adr/0356-orchestration-roles.md(Dataform、Airflow、Workflows の役割分担)

### 注意点

- Managed Service for Apache Airflow(旧 Cloud Composer)は環境がある間ずっと課金される。D22 に取り組む数日だけ作り、作業の終わりに破棄する(00-common/04-cost-management.md)。
- 環境の作成に20〜40分かかる。作成を作業の最初に始め、その間に DAG の単体テストを書く。
- 限定公開 IP の環境は、Shared VPC のサブネットのセカンダリ範囲と、Composer のサービスエージェントへのホストプロジェクトでの権限(N2)が要る。VPC Service Controls の境界内に置くときのサポート状況を先に調べる。
- オペレータ名は `apache-airflow-providers-google` のバージョンで変わる。環境のイメージに入っている版を確認してから書く。
