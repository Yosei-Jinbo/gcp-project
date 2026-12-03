# 第4部 統合と最適化 / BigQuery の最適化と課金モデル

> 出典: gcp-project-all.md 第4部「必須要件」X3、X4、X5

## このセクションのゴール

マート (b) の物理設計を3案で比べて最終案を選び、マート (c) の結合クエリを実行計画から最適化し、クエリ費用をテナント別に配賦したうえでオンデマンドとエディションの損益分岐点と、論理課金と物理課金の差を出す。判断はすべて INFORMATION_SCHEMA と課金エクスポートの数値にもとづく。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| X3 | 物理設計の比較 | 必須 | 2.5h | 4(2027-01-13) | D17、D20(b) |
| X4 | クエリの最適化 | 必須 | 2.5h | 4(2027-01-13) | D20(c)、X3 |
| X5 | 課金モデルの判断 | 必須 | 2.5h | 4(2027-01-13) | 課金データの BigQuery エクスポート(初日に有効化)、D27 |

## 前提

- 初日に課金データの BigQuery エクスポート(詳細な使用量コスト)を有効にしている(00-common/04-cost-management.md)。
- D20 のマート (b)(c) が Dataform で動いている。
- 比較用に十分な量のデータがある。毎秒数百件で数週間分たまっていなければ、生成器で過去日付のデータを一括生成して staging に入れる(比較の公平さのため、全案で同じデータを使う)。

## 共通: 計測の手順

- 比較するクエリには `SET @@query_label = "x3:case-a:q1"` などのラベル、またはジョブラベル(`bq query --label=exp:x3 --label=case:a`)を付け、INFORMATION_SCHEMA から抜き出せるようにする。
- キャッシュを無効にする(`--nouse_cache`、または `use_query_cache=false`)。
- 各クエリを3回以上実行し、中央値を使う。
- ジョブ履歴の取り出し(リージョン修飾子は asia-northeast1):

```sql
SELECT
  (SELECT value FROM UNNEST(labels) WHERE key = 'case') AS case_name,
  (SELECT value FROM UNNEST(labels) WHERE key = 'q') AS query_name,
  COUNT(*) AS runs,
  APPROX_QUANTILES(total_bytes_processed, 2)[OFFSET(1)] AS bytes_processed_median,
  APPROX_QUANTILES(total_bytes_billed, 2)[OFFSET(1)] AS bytes_billed_median,
  APPROX_QUANTILES(total_slot_ms, 2)[OFFSET(1)] AS slot_ms_median,
  APPROX_QUANTILES(TIMESTAMP_DIFF(end_time, start_time, MILLISECOND), 2)[OFFSET(1)] AS elapsed_ms_median
FROM `region-asia-northeast1`.INFORMATION_SCHEMA.JOBS_BY_PROJECT
WHERE creation_time > TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 1 DAY)
  AND EXISTS (SELECT 1 FROM UNNEST(labels) WHERE key = 'exp' AND value = 'x3')
GROUP BY 1, 2
ORDER BY 2, 1;
```

## X3 物理設計の比較

- 区分: 必須
- 想定工数: 2.5h
- 関門: 4(2027-01-13)
- 依存: D17、D20(b)

### 目的

パーティションとクラスタの選び方で、走査バイト数(オンデマンドの費用)とスロット時間(エディションの費用)がどう変わるかを、自分のクエリで確かめる。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| dataform/definitions/experiments/x3_mart_b_case_a.sqlx 〜 case_c.sqlx | マート (b) の3案(または `bq` の DDL を tools/experiments/x3/ に置く) |
| tools/experiments/x3/queries/*.sql | 想定クエリ(3〜5本)。ラベル付きで実行するスクリプト |
| docs/evidence/X3-physical-design.md | 比較表と最終案 |
| docs/adr/0403-x3-mart-b-physical-design.md | 結果の記録 |

### 詳細要件

- [ ] X3-R1 マート (b)(ジョブ別の輻輳指標とマイクロバースト回数)に対する想定クエリを3〜5本書く。例: (1) 特定ジョブの直近1日の時系列、(2) 特定テナントの全ジョブの日次集計、(3) 全ジョブのバースト回数ランキング(直近7日)、(4) 特定日の全件スキャン。各クエリが「誰が、どれくらいの頻度で」実行するかを書き、重みとして使う。
- [ ] X3-R2 3案を作る。例:
  - 案A: パーティション = イベント日(DAY)、クラスタなし
  - 案B: パーティション = イベント日(DAY)、クラスタ = tenant_id, job_id
  - 案C: パーティション = イベント時刻(HOUR)か job_id の整数範囲パーティション、クラスタ = job_id
  案の組み合わせは自分のクエリから決めてよいが、パーティション列かクラスタ列の少なくとも一方を変えた3案にする。
- [ ] X3-R3 3案に同じデータを入れる(`CREATE TABLE ... AS SELECT` で staging から作る)。各案のテーブルの物理バイト数とパーティション数を `INFORMATION_SCHEMA.TABLE_STORAGE` と `INFORMATION_SCHEMA.PARTITIONS` で記録する。
- [ ] X3-R4 想定クエリを各案で実行し、走査バイト数、課金バイト数、スロット時間、経過時間を取る。ドライラン(`bq query --dry_run`)の推定値と実測の差も記録する(クラスタはドライランに効かない点を確かめる)。
- [ ] X3-R5 クエリの重みを掛けた合計で、オンデマンド換算の費用とスロット時間の合計を出し、最終案を選ぶ。
- [ ] X3-R6 クラスタの自動再クラスタリングと、書き込み(Dataform の増分 MERGE)の費用への影響も見る。増分の MERGE がパーティションの刈り込みを使えているかを実行計画で確認する。
- [ ] X3-R7 最終案を本番のマート (b) の Dataform 定義に反映し、`require_partition_filter` を付けるかどうかを決める。

### 受け入れ基準

- [ ] 比較表に3案 × 想定クエリの4指標が揃っている。
- [ ] 最終案の選定理由が、重み付きの合計値で説明されている。
- [ ] 本番のマート (b) が最終案の設定になっている: `bq show --format=prettyjson <data-lake>:mart.<table_b> | jq '.timePartitioning, .rangePartitioning, .clustering'`。

### 証拠

- docs/evidence/X3-physical-design.md: 比較表(形式は下記)、INFORMATION_SCHEMA の抽出 SQL と結果

| 案 | パーティション | クラスタ | 物理バイト | クエリ | 走査バイト | 課金バイト | スロット秒 | 経過秒 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |

### 関連する設計判断

- docs/adr/0403-x3-mart-b-physical-design.md: 最終案、捨てた2案の理由、見直す条件(例: 主なクエリの形が変わったとき、データ量が1パーティション1GB未満のまま増えないとき)

### 注意点

- データ量が小さすぎると、クラスタの効果が出ない(BigQuery はブロック単位で刈り込むため)。比較用には少なくとも数GBを用意する。生成と保存の費用を見積もってから作り、比較が終わったら実験用テーブルを消す(有効期限を付けておく)。
- オンデマンドの課金は最小10MB/テーブルなので、小さいクエリでは課金バイトが走査バイトより大きく出る。

## X4 クエリの最適化

- 区分: 必須
- 想定工数: 2.5h
- 関門: 4(2027-01-13)
- 依存: D20(c)、X3

### 目的

マート (c)(推論の遅延とネットワーク輻輳の突き合わせ、S1・S2・S3 の結合)の実行計画を読み、どこに時間とバイトがかかっているかを特定して、効く手段だけを適用する。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| tools/experiments/x4/baseline.sql | 最適化前のクエリ |
| tools/experiments/x4/v1.sql 〜 vN.sql | 手段を1つずつ足したクエリ |
| dataform/definitions/mart/mart_c_*.sqlx | 最終版を反映 |
| docs/evidence/X4-query-plan.md | 実行計画の読み取り、比較表、考察 |
| docs/adr/0404-x4-mart-c-query.md | 結果の記録 |

### 詳細要件

- [ ] X4-R1 ベースラインのクエリを実行し、実行計画(コンソールの実行の詳細、または `INFORMATION_SCHEMA.JOBS` の `job_stages`)から、各段の入力行数、出力行数、シャッフル量、待ち時間・読み取り・計算・書き込みの時間の比率を書き出す。最も重い段を特定する。
- [ ] X4-R2 次の4手段について、効く見込みがあるかを実行計画から判断し、効くものを適用する。効かないと判断したものも理由を書く。
  - 結合順序: 大きいテーブル(S1 の集計)と小さいテーブル(S3 の台帳)の順序、ブロードキャスト結合になっているか
  - 事前集約: S1 を結合キー(ジョブ、時間窓)で先に集約してから結合する
  - 近似集計: 分位点を `APPROX_QUANTILES`、件数を `APPROX_COUNT_DISTINCT` / HLL++ にした場合の誤差と効果
  - 検索インデックス: `CREATE SEARCH INDEX` が効く形(高カーディナリティ列の等価検索、例: IP アドレスやトレースID)のクエリがあるか
- [ ] X4-R3 手段は1つずつ足し、各段階で同じ計測(走査バイト、スロット時間、経過時間、シャッフル量)を取る。
- [ ] X4-R4 近似集計を使う場合は、正確な値との誤差を測り、マート (c) の用途(ダッシュボード、D25 の異常検知)で許容できるかを書く。正解データとの完全一致が求められる集計(合格条件の「集計の正しさ」)には近似を使わない。
- [ ] X4-R5 最終版を Dataform のマート (c) に反映し、結果がベースラインと一致する(近似を使った列を除く)ことを `EXCEPT DISTINCT` で確かめる。

### 受け入れ基準

- [ ] 最も重い段とその理由が実行計画の数値で示されている。
- [ ] 4手段それぞれについて、適用した / しなかった理由が書かれている。
- [ ] ベースラインと最終版の結果の差分が0件(近似列を除く)。

### 証拠

- docs/evidence/X4-query-plan.md: 段ごとの表、比較表(形式は下記)、差分確認の SQL と結果

| 版 | 適用した手段 | 走査バイト | スロット秒 | 経過秒 | 最大シャッフル | 結果の差分 |
| --- | --- | --- | --- | --- | --- | --- |

### 関連する設計判断

- docs/adr/0404-x4-mart-c-query.md

### 注意点

- 検索インデックスは作成と維持に費用がかかり、インデックスの対象が小さい(10GB未満)と使われないことがある。`INFORMATION_SCHEMA.SEARCH_INDEXES` で状態(coverage)を確認する。
- BigQuery の実行計画は同じクエリでも実行ごとに多少変わる。3回の中央値で比べる。

## X5 課金モデルの判断

- 区分: 必須
- 想定工数: 2.5h
- 関門: 4(2027-01-13)
- 依存: 課金エクスポート、D27(テナントの定義)

### 目的

クエリの費用をテナント別に配賦し、オンデマンドとエディション(容量ベース)の損益分岐点、論理課金と物理課金の差を、自分の基盤の実データから出す。第3部の設計判断「BigQuery の課金をオンデマンドと容量ベースのどちらにするか」の根拠にする。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| dataform/definitions/mart/finops_query_cost_by_tenant.sqlx | テナント別のクエリ費用配賦(mart に置く) |
| dataform/definitions/staging/stg_billing_export.sqlx | 課金エクスポートの整形 |
| tools/experiments/x5/breakeven.sql | 損益分岐点の計算 |
| tools/experiments/x5/storage_billing.sql | 論理課金と物理課金の比較 |
| docs/evidence/X5-billing-model.md | 結果と判断 |
| docs/adr/0405-x5-bigquery-billing-model.md | 結果の記録 |

### 詳細要件

- [ ] X5-R1 テナントの特定方法を決める。候補: (1) クエリのジョブラベル `tenant`(配信API や Data Studio からのクエリに付ける)、(2) 実行主体(テナント別のグループ・SA)、(3) 参照したテーブル(`referenced_tables`)と行アクセスポリシーの対応。どれを使うかと、特定できないクエリ(共通処理、Dataform)の配賦ルール(件数比、走査量比など)を決める。
- [ ] X5-R2 `INFORMATION_SCHEMA.JOBS_BY_ORGANIZATION`(組織全体)か `JOBS_BY_PROJECT` から、テナント別の課金バイトとスロット時間を集計し、オンデマンド単価(料金表の東京リージョンの単価を変数で持つ)を掛けて費用を出す。課金エクスポートの BigQuery の合計と突き合わせ、差の理由を書く。
- [ ] X5-R3 オンデマンドとエディションの損益分岐点を出す。手順: (1) `INFORMATION_SCHEMA.JOBS_TIMELINE` から時間ごとのスロット使用量(`SUM(period_slot_ms)/1000/3600`)を出す、(2) Standard / Enterprise エディションのスロット時間単価(変数)で、ベースライン0 + 自動スケールの場合の費用を試算する(自動スケールは50スロット単位・最低1分の課金を考慮)、(3) オンデマンドの実費と比べ、月間の走査量が何TBを超えるとエディションが安くなるかを式とグラフで示す。
- [ ] X5-R4 論理課金と物理課金の差を出す。`INFORMATION_SCHEMA.TABLE_STORAGE` の `active_logical_bytes`、`long_term_logical_bytes`、`active_physical_bytes`、`long_term_physical_bytes`、`time_travel_physical_bytes`、`fail_safe_physical_bytes` から、データセットごとに両方式の月額を計算する。圧縮率とタイムトラベル期間(D17 で決めた値)が結果にどう効くかを書く。
- [ ] X5-R5 結論を、データセット単位のストレージ課金モデル(`storage_billing_model`)と、クエリの課金(オンデマンド / エディション)の設定に反映する。変更した場合は Terraform に反映する(`google_bigquery_dataset` の `storage_billing_model`)。
- [ ] X5-R6 テナント別の費用を Data Studio(D24)か Monitoring に出すかは任意。少なくとも mart のテーブルとして残す。

### 受け入れ基準

- [ ] テナント別のクエリ費用が mart のテーブルにあり、合計が課金エクスポートの BigQuery 分析料金と(説明のつく差の範囲で)一致する。
- [ ] 損益分岐点が、式と自分のスロット使用量の実測値から示されている。
- [ ] データセットごとの論理課金と物理課金の月額比較があり、採用した課金モデルが Terraform に反映されている。

### 証拠

- docs/evidence/X5-billing-model.md: 配賦ルール、テナント別費用の表、損益分岐点の計算とグラフ、ストレージ課金の比較表(形式は下記)

| データセット | 論理(アクティブ/長期) | 物理(アクティブ/長期/タイムトラベル/フェイルセーフ) | 論理の月額 | 物理の月額 | 採用 |
| --- | --- | --- | --- | --- | --- |

### 関連する設計判断

- docs/adr/0405-x5-bigquery-billing-model.md、および第3部の設計判断「オンデマンドと容量ベースのどちらにするか」

### 注意点

- 物理課金に切り替えると14日間は戻せない。切り替えの判断は計算を終えてから行う。
- 料金は改定されるので、単価はコードに直書きせず、計算時点の料金表の値と取得日を evidence に書く。
- `JOBS_BY_ORGANIZATION` を読むには組織レベルの `roles/bigquery.resourceViewer` が要る。
