# 第6部 MLパイプライン / 特徴量とデータ

> 出典: gcp-project-all.md 第6部「題材にするモデル」「特徴量とデータ」M1〜M4

## このセクションのゴール

第3部の mart から、予測時点より前の情報だけを使った学習データを作り、同じ特徴量をバッチ(BigQuery SQL)とストリーム(Dataflow)の両方で計算して一致を自動で確かめる。特徴量はオフライン(BigQuery)とオンライン(Bigtable)の特徴量ストアに登録し、学習データの版を識別子で固定できる状態にする。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| M1 | 学習データ | 必須 | 5h | 6(2027-02-15) | D8、D10、D11、D20 |
| M2 | 特徴量の二重計算の一致 | 必須 | 4h | 7(2027-03-15) | M1、D7 |
| M3 | 特徴量ストア | 必須 | 4h | 7(2027-03-15) | M1、D18 |
| M4 | データの版 | 必須 | 2h | 6(2027-02-15) | M1、D14 |

## 前提

- 第3部のマート (a)(b)(c)、D8 のウィンドウ集計、D10 のマイクロバースト検出結果が BigQuery にある。
- 生成器(00-common/02-generator.md)がシード固定で同じイベント列と正解を出せる。分布を変える設定(ドリフト注入)を後で M12 に使う。
- data-lake に `ml_features`、`ml_training`、`ml_predictions` の3データセットを作る権限と CMEK 鍵(P6)がある。

## 題材のモデル

| 記号 | モデル | 種類 | 予測の単位 | 予測時点 t | 出力 |
| --- | --- | --- | --- | --- | --- |
| A | 輻輳の予測 | 二値分類 | フロー × 10秒刻みの時刻 | 10秒ウィンドウの終端 | (t, t+60s] にマイクロバーストが起きる確率 |
| B | 推論遅延の予測 | 回帰 | 推論リクエスト1件 | リクエスト受付時刻 | 初回トークンまでの時間(ms) |

どちらも表形式のモデル(XGBoost か LightGBM、scikit-learn)にし、CPU で数分以内に学習できる量にとどめる。

## 特徴量の一覧

### モデル A(エンティティ: `flow_key` = 5タプルのハッシュ)

| 名前 | 定義 | 窓 | 出典テーブル | オフライン | オンライン |
| --- | --- | --- | --- | --- | --- |
| a_ecn_rate_1m | ECNマーク数 / パケット数 | 直近60秒(10秒刻みの滑り窓) | staging.s1_sliding_1m(D8) | ○ | ○ |
| a_cnp_rate_1m | CNP数 / パケット数 | 直近60秒 | staging.s1_sliding_1m | ○ | ○ |
| a_queue_len_max_10s | キュー長の最大 | 直近10秒(固定窓) | staging.s1_fixed_10s(D8) | ○ | ○ |
| a_queue_len_avg_1m | キュー長の平均 | 直近60秒 | staging.s1_sliding_1m | ○ | ○ |
| a_bytes_10s | 転送バイト数 | 直近10秒 | staging.s1_fixed_10s | ○ | ○ |
| a_bytes_delta_10s | 直近10秒と、その前10秒のバイト数の差 | 20秒 | staging.s1_fixed_10s | ○ | ○ |
| a_burst_count_10m | マイクロバースト検出回数 | 直近10分 | staging.s1_microburst(D10) | ○ | ○ |
| a_job_type | 学習 / 推論 | なし(台帳の最新) | staging.s3_jobs(D11) | ○ | ○ |
| a_hour_of_day | 予測時点の時(UTC) | なし | 計算列 | ○ | ○(配信時に計算) |

### モデル B(エンティティ: `tenant_id` × `model_id`)

| 名前 | 定義 | 窓 | 出典テーブル | オフライン | オンライン |
| --- | --- | --- | --- | --- | --- |
| b_tenant_id | テナント(カテゴリ) | なし | リクエスト本体 | ○ | ○(リクエストから) |
| b_model_id | モデル(カテゴリ) | なし | リクエスト本体 | ○ | ○(リクエストから) |
| b_input_tokens | 入力トークン数 | なし | リクエスト本体 | ○ | ○(リクエストから) |
| b_req_count_1m | 同じテナント × モデルのリクエスト数 | 直近60秒 | staging.s2_requests | ○ | ○ |
| b_ttft_p50_5m | 初回トークンまでの時間の中央値 | 直近5分(確定済みのみ) | staging.s2_requests | ○ | ○ |
| b_ttft_p95_5m | 同 95パーセンタイル | 直近5分 | staging.s2_requests | ○ | ○ |
| b_job_ecn_rate_1m | そのテナントのジョブに属するフローの ECN マーク率 | 直近60秒 | mart.c_latency_vs_congestion(D20 c) | ○ | ○ |
| b_job_burst_flag_1m | 直近60秒にバーストがあったか | 直近60秒 | staging.s1_microburst | ○ | ○ |

分位点はバッチとストリームで一致させにくいので、近似ではなく厳密な計算(BigQuery は `PERCENTILE_CONT`、Beam は窓内の全件ソート)にそろえる。M2 で一致させられない特徴量は採用しない。

## 正解ラベルの定義と確定までの遅れ

| モデル | ラベル | 定義 | 確定する時刻 | 遅れの理由 |
| --- | --- | --- | --- | --- |
| A | `label_burst_next_1m` | (t, t+60s] に D10 の検出区間が1つでも重なれば 1 | t + 60s + 許容遅延10分 | S1 は最大10分遅れて届く。ウォーターマークが t+70s+10分を越えるまで確定しない |
| B | `label_ttft_ms` | そのリクエストの初回トークンまでの時間 | リクエスト受付 + 初回トークン到着 + S2 の取り込み遅延 | トレースは応答後に出る |

生成器の正解(注入したバースト区間)を使った `label_burst_next_1m_truth` も作り、D10 由来のラベルとの差を記録する(ラベルの質の確認に使う)。

## M1 学習データ

- 区分: 必須
- 想定工数: 5h
- 関門: 6(2027-02-15)
- 依存: D8、D10、D11、D20

### 目的

予測時点より後の情報が混ざらない(リークしない)学習データを作る。M5 のパイプラインの入力、M8 の評価データ、M11 の正解結合の土台になる。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| dataform/definitions/ml/features_a.sqlx | モデル A の特徴量テーブル(増分) |
| dataform/definitions/ml/features_b.sqlx | モデル B の特徴量テーブル(増分) |
| dataform/definitions/ml/labels_a.sqlx | モデル A のラベル(確定済みのみ) |
| dataform/definitions/ml/labels_b.sqlx | モデル B のラベル |
| dataform/definitions/ml/training_a.sqlx | 時点整合で結合した学習データ |
| dataform/definitions/ml/training_b.sqlx | 同 モデル B |
| ml/features/spec.yaml | 特徴量の定義(名前、型、窓、出典)。M2、M3、M11 が共通で読む |
| ml/features/split.py | 学習・検証・評価の分割(時刻で切る) |
| docs/ml/feature-catalog.md | 特徴量の一覧表(本ファイルの表を正式版にしたもの) |

GCP 上のリソース: BigQuery データセット `ml_features`、`ml_training`(google_bigquery_dataset、CMEK、data-lake)。

### 詳細要件

- [ ] M1-R1 特徴量テーブルは `(entity_key, feature_timestamp)` を主キーにし、`feature_timestamp` は「その値が計算に使える状態になった時刻」(窓の終端)とする。`DATE(feature_timestamp)` でパーティション、`entity_key` でクラスタする。
- [ ] M1-R2 ラベルテーブルは `(entity_key, label_timestamp)` と `label_finalized_at`(確定時刻)を持つ。確定前の行は入れない。
- [ ] M1-R3 時点整合の結合は「予測時点 t 以前で最新の特徴量」を取る。方針は次のとおり。
  - スパイン(予測時点の一覧)を作る: モデル A はフロー × 10秒刻み、モデル B はリクエスト1件ごと。
  - 特徴量を `feature_timestamp <= t` かつ `feature_timestamp > t - 有効期限` の範囲で LEFT JOIN し、`QUALIFY ROW_NUMBER() OVER (PARTITION BY spine_id ORDER BY feature_timestamp DESC) = 1` で最新1件に絞る。
  - 有効期限(古すぎる特徴量を使わない上限)は特徴量ごとに spec.yaml に書く(例: 1分窓は2分)。期限切れは NULL にし、学習コードで欠損として扱う。
  - BigQuery の `AS OF` ではなく、明示的な範囲結合で書く(Dataflow 側と意味をそろえるため)。
- [ ] M1-R4 リーク検査を Dataform のアサーションにする。`feature_timestamp > t` の行が0件、ラベル窓と特徴量窓が重ならないこと。
- [ ] M1-R5 学習・検証・評価は時刻で分割する(例: 古い順に 70% / 15% / 15%)。ランダム分割はしない。評価区間は M8 で現行モデルと新モデルが同じものを使えるよう、境界の時刻を記録する。
- [ ] M1-R6 モデル A はクラス不均衡になる。正例率を学習データの統計として記録し、重み付けかダウンサンプリングを M5 の学習段で行う(学習データ自体は加工しない)。
- [ ] M1-R7 生成器でシードを固定した1日分(約数十万行以下)で作り、行数と正例率を記録する。

### 受け入れ基準

- [ ] `bq query` でリーク検査の SQL を実行し、違反行が0件である。
- [ ] Dataform のアサーション(リーク、主キーの一意性、NULL 率の上限)がすべて通る。
- [ ] 同じシードで生成器を2回流して作った学習データの行数とハッシュ(`FARM_FINGERPRINT` の合計など)が一致する。
- [ ] わざと `feature_timestamp <= t + 60s` に変えた版を作ると、アサーションが失敗する(検査が効いていることの確認)。

### 証拠

- docs/evidence/M1-leakage-check.txt: リーク検査の SQL と結果
- docs/evidence/M1-training-stats.md: 行数、期間、正例率、分割の境界時刻

### 関連する設計判断

- docs/adr/0603-feature-dual-implementation.md(M2 と共通)

### 注意点

- S1 の遅延で、同じ窓の集計が後から訂正される(D8 の遅延トリガー)。学習データは「確定後の値」を使い、配信時は「その時点の暫定値」を使うので、ここが学習と配信の差(スキュー)の主な原因になる。M11 で計測する。
- 分位点を特徴量にすると M2 の一致が難しい。苦しければ平均・最大に置き換えてよい。

## M2 特徴量の二重計算の一致

- 区分: 必須
- 想定工数: 4h
- 関門: 7(2027-03-15)
- 依存: M1、D7

### 目的

同じ特徴量を、学習用のバッチ(BigQuery SQL)と配信用のストリーム(Dataflow)で計算し、値が一致することを自動で保証する。合格条件「特徴量と推論の一致」の前半にあたる。

### 作成するもの

| パス | 内容 |
| --- | --- |
| pipelines/features/ | Beam の特徴量計算(D7 のパイプラインに枝を足すか、別ジョブ) |
| pipelines/features/tests/ | テスト用ストリーム(遅延・重複あり)での単体テスト |
| ml/features/parity_check.sql | 突き合わせの SQL |
| dags/feature_parity_dag.py か Dataform のアサーション | 日次で突き合わせを実行 |
| ml_features.stream_features_a / _b | Dataflow が書くストリーム側の特徴量(BigQuery) |

### 詳細要件

- [ ] M2-R1 ストリーム側は spec.yaml から窓と集計を読み、BigQuery 側と同じ定義で計算する。ウィンドウの境界(10秒の起点、滑り幅)を両方で同じにする。
- [ ] M2-R2 ストリーム側はオンライン用に Bigtable へ(M3)、検査用に BigQuery の `stream_features_*` へ、同じ値を書く。BigQuery には確定後のペイン(遅延トリガーの最終発火)を区別できる列 `pane_timing`(EARLY / ON_TIME / LATE)と `pane_index` を残す。
- [ ] M2-R3 突き合わせは `(entity_key, feature_timestamp)` をキーに FULL OUTER JOIN し、各特徴量の差を出す。比較対象はストリーム側の最終ペイン(許容遅延が過ぎた後の値)とする。
- [ ] M2-R4 許容誤差は 0 とする。浮動小数点は比較前に同じ桁で丸める規則を spec.yaml に決める(例: 小数点以下6桁)。比率は分子と分母を別々に持ち、両方を整数で比べる。
- [ ] M2-R5 検査結果は `ml_features.parity_results` に日付・特徴量ごとに「一致件数、不一致件数、片側だけにある件数」を書く。不一致が1件でもあれば失敗とし、通知する(D22 の完了通知の仕組みを使う)。
- [ ] M2-R6 Beam の単体テストで、テスト用ストリーム(TestStream)に遅延・重複・順序入れ替えを入れても、期待値(BigQuery 側と同じ計算を Python で書いたもの)と一致することを確かめる。

### 受け入れ基準

- [ ] 生成器で重複・遅延を注入した1時間分について、parity_results の不一致件数と片側だけの件数がすべて0。
- [ ] Beam の窓の起点を5秒ずらした版で実行すると、検査が失敗する。
- [ ] 単体テストが CI(M13)で通る。

### 証拠

- docs/evidence/M2-parity-results.txt: parity_results の集計
- docs/evidence/M2-parity-negative.txt: わざとずらしたときに失敗した記録

### 関連する設計判断

- docs/adr/0603-feature-dual-implementation.md

### 注意点

- ストリーム側の早期発火の値は暫定値なので、比較に含めない。
- 片側だけにある行は、ウォーターマークの遅れか重複排除の差が原因であることが多い。D9 と同じイベントIDで重複排除する。

## M3 特徴量ストア

- 区分: 必須
- 想定工数: 4h
- 関門: 7(2027-03-15)
- 依存: M1、D18

### 目的

学習はオフライン(BigQuery)、配信はオンライン(Bigtable)から同じ定義の特徴量を取れるようにする。M9 の推論サーバがオンライン取得に使う。

### 作成するもの

| パス | 内容 |
| --- | --- |
| infra/data/ml_feature_store.tf | Vertex AI Feature Store(特徴量オンラインストア、特徴量ビュー、特徴量グループ) |
| ml/features/register.py | spec.yaml から特徴量グループと特徴量を登録する(Terraform で書けない部分がある場合) |
| ml/features/online_client.py | オンライン取得のクライアント(M9 が使う) |

GCP 上のリソース(Terraform リソース名は旧名称 vertex_ai が残る):

- `google_vertex_ai_feature_group`、`google_vertex_ai_feature_group_feature`: BigQuery の特徴量テーブルを特徴量グループとして登録する。
- `google_vertex_ai_feature_online_store`(Bigtable オンラインサービング): オンラインストア。
- `google_vertex_ai_feature_online_store_featureview`: 特徴量グループからオンラインストアへの同期定義。

### 詳細要件

- [ ] M3-R1 オフラインストアは M1 の `ml_features.features_a` / `features_b` をそのまま使い、コピーを作らない。特徴量グループのエンティティID列と時刻列を指定する。
- [ ] M3-R2 オンラインストアは Bigtable オンラインサービングにする。ノードの自動スケールの上下限を最小(1ノード)にし、使わない日は破棄できるよう Terraform の別ファイルにする。
- [ ] M3-R3 同期方式を決める。(a) 特徴量ビューの定期同期(cron)、(b) ストリーム側から D18 の Bigtable に直接書き、推論サーバはそこを読む。課題書の「Bigtable に置く」「特徴量ストア機能に登録」の両方を満たす構成を選び、ADR に書く。
- [ ] M3-R4 オンライン取得は Workload Identity 連携の専用サービスアカウント(M14)で行い、鍵を置かない。
- [ ] M3-R5 オンラインとオフラインで同じエンティティ・同じ時刻の値が一致することを検査する(最新値をオンラインから取り、オフラインの最新行と比べる)。
- [ ] M3-R6 特徴量ストアは境界(VPC Service Controls)の中で使えることを確かめる。`aiplatform.googleapis.com` を境界の対象サービスに含め、PSC か restricted VIP 経由で到達させる。

### 受け入れ基準

- [ ] `online_client.py` で任意の flow_key の特徴量が取れ、全特徴量が NULL でない。
- [ ] オンラインとオフラインの最新値の比較で不一致0件。
- [ ] 境界の外(external の VM)からオンライン取得を呼ぶと拒否される。

### 証拠

- docs/evidence/M3-online-fetch.txt: オンライン取得の出力
- docs/evidence/M3-online-offline-diff.txt: 比較結果

### 関連する設計判断

- docs/adr/0603-feature-dual-implementation.md

### 注意点

- 特徴量ストアの API と Terraform リソースは改定が多い。着手前に最新の提供状況(Bigtable オンラインサービングと最適化オンラインサービングの違い)を確かめる。
- 同期の頻度が低いと、オンライン値が古くなり M11 のスキューに出る。

## M4 データの版

- 区分: 必須
- 想定工数: 2h
- 関門: 6(2027-02-15)
- 依存: M1、D14

### 目的

学習に使ったデータを後から同じ状態で取り出せるようにする。合格条件「学習の再現性」の前提になる。

### 作成するもの

| パス | 内容 |
| --- | --- |
| ml/pipeline/components/snapshot/ | 学習データのスナップショットを作る KFP コンポーネント |
| ml_training.training_a_snap_<YYYYMMDDHHMM> | BigQuery のテーブルスナップショット |

### 詳細要件

- [ ] M4-R1 方式を1つ選ぶ。(a) BigQuery のテーブルスナップショット(`CREATE SNAPSHOT TABLE ... CLONE ... FOR SYSTEM_TIME AS OF`)、(b) Iceberg テーブルのスナップショットID。学習データは Dataform が BigQuery に作るので (a) を基本にし、(b) を選ぶ場合は理由を ADR に書く。
- [ ] M4-R2 スナップショットには有効期限を付ける(例: 180日)。昇格したモデルの学習データは期限なしにする。
- [ ] M4-R3 識別子(スナップショットのテーブル名、作成時刻、元テーブル、行数、内容ハッシュ)を次の3か所に残す。
  - Vertex AI Experiments の実行パラメータ(M7)
  - Vertex AI Model Registry のモデルのラベルとメタデータ(M8)
  - KFP の出力アーティファクト(Dataset のメタデータ)
- [ ] M4-R4 学習コードは識別子を引数で受け取り、スナップショットからだけ読む。元テーブルを直接読まない。

### 受け入れ基準

- [ ] 登録済みのモデルから、メタデータをたどって学習データのスナップショットに到達できる(`gcloud ai models describe` → スナップショット名 → `bq show`)。
- [ ] 元テーブルを更新したあとでも、同じスナップショットで学習した評価指標が一致する(合格条件「学習の再現性」と同じ手順)。

### 証拠

- docs/evidence/M4-lineage-model-to-snapshot.txt: モデルからスナップショットまでたどった出力

### 関連する設計判断

- 必要なら docs/adr/0606-training-data-versioning.md

### 注意点

- テーブルスナップショットは CMEK のテーブルでも作れるが、同じ鍵を使う。鍵の権限を学習用サービスアカウントに付ける。
- タイムトラベル期間(D17)を過ぎた時点は指定できない。

## セクション完了の定義

- 学習データ2本(A、B)がリークなしで作られ、スナップショットの識別子で固定できる。
- バッチとストリームの特徴量が許容誤差0で一致し、日次で自動検査される。
- オンラインストアから推論サーバ用に特徴量が取れる。
