# 第3部 データ分析基盤 / 配信と利用

> 出典: gcp-project-all.md 第3部「配信と利用」D23、D24、D25、D26

## このセクションのゴール

整えたデータを4つの経路で使えるようにする。GKE の配信APIが Bigtable と BigQuery から返し、Data Studio がマートを表示し、BigQuery ML が輻輳の異常を検知し、BigQuery Sharing がマート (a) を境界の外の external に届ける。境界を越える正規のデータ経路は BigQuery Sharing だけにする。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| D23 | 配信API | 必須 | 3h | 3(2027-01-06) | P8、D12、D18、D20 |
| D24 | ダッシュボード | 必須 | 1.5h | 3(2027-01-06) | D20、D27、D28 |
| D25 | 異常検知 | 必須 | 2h | 3(2027-01-06) | D20、D10 |
| D26 | データ共有 | 必須 | 1.5h | 3(2027-01-06) | D20、N11 |

## 前提

- P8 で配信APIの Deployment と Gateway(内部アプリケーションロードバランサ)があり、N7 でサービスアタッチメントとして external に公開されている。
- D12 で Bigtable にフローごとの最新状態が書かれ、D18 の行キー設計が決まっている。
- D20 のマート (a)(b)(c) がある。

---

## D23 配信API

- 区分: 必須
- 想定工数: 3h
- 関門: 3(2027-01-06)
- 依存: P8、D12、D18、D20

### 目的

外部の利用者とダッシュボード以外のアプリケーションが、直近のフロー状態(低遅延、Bigtable)と集計(分析、BigQuery)を1つの API で取れるようにする。合格条件「利用者の経路」(external から PSC 経由で呼べる)の対象になる。第6部の M9(オンライン推論)も同じ構成を参考にする。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| services/serving-api/(または k8s と同じ単一リポジトリ内の Go のモジュール) | API の実装(Go を想定) |
| services/serving-api/openapi.yaml | API 定義 |
| k8s/serving-api/ | Deployment、Service、HTTPRoute、KSA、NetworkPolicy、HealthCheckPolicy |
| infra/platform/serving_api_iam.tf | GSA と、Workload Identity 連携の権限付与 |

提出物の表に services/ がないので、置き場所(pipelines/ か k8s/ の下か、新しいディレクトリか)を決めて docs/runbook.md に書く。

### 詳細要件

- [ ] D23-R1 エンドポイントを次のとおりにする。

  | メソッド・パス | パラメータ | 返すもの | 読み先 |
  | --- | --- | --- | --- |
  | `GET /v1/tenants/{tenant_id}/flows/recent` | `minutes`(1〜60、既定5)、`limit`(既定100、上限1000) | 直近 N 分のフローの最新状態の一覧 | Bigtable(D18 の行キーで範囲読み取り) |
  | `GET /v1/flows/{flow_id}` | なし | 1フローの最新状態 | Bigtable(1行読み取り) |
  | `GET /v1/tenants/{tenant_id}/inference-quality` | `from`、`to`(RFC 3339、最大7日)、`model_id`(任意) | マート (a) の行 | BigQuery |
  | `GET /v1/jobs/{job_id}/congestion` | `from`、`to` | マート (b) の行 | BigQuery |
  | `GET /healthz`、`GET /readyz` | なし | 生存確認と準備確認 | なし / Bigtable と BigQuery への疎通 |

- [ ] D23-R2 レスポンスは共通の封筒にする。

  ```json
  { "success": true, "data": [ ... ], "error": null,
    "meta": { "source": "bigtable", "generated_at": "2027-01-05T10:00:00Z", "next_page_token": null } }
  ```

  エラー時は `success: false`、`error: {"code": "INVALID_ARGUMENT", "message": "..."}`。HTTP ステータスは 400(入力不正)、404(該当なし)、429(上限超え)、503(下流の障害)を使い分ける。内部のエラー詳細(クエリ文、スタックトレース)は返さない。
- [ ] D23-R3 入力を境界で検査する。`tenant_id`、`job_id` は形式(正規表現)で検査し、`from`、`to` の範囲の上限を設ける。BigQuery へのクエリは必ずパラメータつきクエリにし、文字列を連結しない。
- [ ] D23-R4 認証は Workload Identity 連携で行う。KSA `serving-api` を GSA `sa-serving-api@platform...` に結びつけ、GSA には次だけを与える。
  - Bigtable: 対象インスタンスかテーブルに `roles/bigtable.reader`。
  - BigQuery: data-lake の mart データセットに `roles/bigquery.dataViewer`、platform プロジェクトで `roles/bigquery.jobUser`(ジョブを実行するプロジェクトと課金先を決める)。
- [ ] D23-R5 API の利用者の識別とテナントの制限を決める。最低限、リクエストヘッダ(例: 内部ロードバランサの手前で付ける `X-Tenant-Id` か、利用者ごとの API トークン)で利用者を識別し、自分のテナント以外のパスを 403 にする。BigQuery 側は D27 の行アクセスポリシーと二重にする方式か、API が利用者ごとのサービスアカウントを借用する方式かを比べ、選んだ方式を記録する。
- [ ] D23-R6 BigQuery への問い合わせ結果を短時間(例: 60秒)メモリにキャッシュし、同じ問い合わせでジョブを重ねて作らない。Bigtable の読み取りは行キーの接頭辞での範囲読み取りにし、全表走査をしない。
- [ ] D23-R7 Gateway API の `HTTPRoute` でパスを振り分け、`HealthCheckPolicy` で `/readyz` をヘルスチェックに使う。NetworkPolicy で、Gateway(プロキシ専用サブネット)からの受信と、Google API への送信(PSC エンドポイントか restricted VIP)だけを許す。
- [ ] D23-R8 構造化ログ(JSON)に、リクエスト ID、テナント、読み先、所要時間を出す。Cloud Monitoring で遅延と 5xx の割合を見られるようにする(P10 のダッシュボードに足す)。
- [ ] D23-R9 単体テスト(入力検査、封筒、エラーの写像)と、Bigtable エミュレータを使う結合テストを書く。

### 受け入れ基準

- [ ] external の利用者 VPC の VM から、PSC エンドポイントの内部 IP に対して呼べる。

  ```bash
  curl -s "http://<psc-endpoint-ip>/v1/tenants/tenant-a/flows/recent?minutes=5" | jq '.success, (.data|length)'
  ```

- [ ] `inference-quality` の返す行が、同じ条件で BigQuery を直接集計した結果と一致する。
- [ ] 不正な `tenant_id`(例: `../`、長すぎる文字列)と、7日を超える期間が 400 になる。
- [ ] Pod の中にサービスアカウント鍵のファイルがなく、`gcloud auth list` 相当の確認で GSA として認証されている。
- [ ] 他のテナントのパスを呼ぶと 403 になる。

### 証拠

- docs/evidence/D23-psc-call.txt: external からの呼び出しと結果
- docs/evidence/D23-validation.txt: 入力不正と権限外の呼び出しの結果
- docs/evidence/D23-wi-binding.txt: KSA と GSA の結びつけ(`kubectl get sa -o yaml` と IAM ポリシー)

### 関連する設計判断

- docs/adr/0326-serving-store-choice.md(配信用ストアの選定。08-design-decisions.md を参照)

### 注意点

- BigQuery のジョブを API のたびに作ると、遅延が秒単位になり費用もかかる。集計の読み取りは、短期のキャッシュか、BigQuery Storage Read API で mart の当日分を読む方式も検討する。
- Bigtable は使わない日に破棄するので、`/readyz` が Bigtable の不在で失敗する。作業日以外は配信APIのレプリカを0にする。

---

## D24 ダッシュボード

- 区分: 必須
- 想定工数: 1.5h
- 関門: 3(2027-01-06)
- 依存: D20、D27、D28

### 目的

マート (a)(b)(c) を Data Studio(旧 Looker Studio)で表示し、BI Engine の予約が要るかを数値で判断する。

### 作成するもの

| パス / リソース | 内容 |
| --- | --- |
| Data Studio のレポート1本(3ページ) | (a) 推論品質、(b) 輻輳、(c) 突き合わせ |
| docs/data/dashboard.md | ページ構成、データソース、フィルタ、共有範囲、認証方式の記録 |
| infra/data/bi_engine.tf(判断の結果、作る場合だけ) | `google_bigquery_bi_reservation` |

### 詳細要件

- [ ] D24-R1 ページを次のとおりにする。
  - (a): テナントとモデルで絞れる、TTFT の p50/p90/p99 の時系列、リクエスト件数の棒グラフ。
  - (b): ジョブ別の ECN マーク率と CNP 率の時系列、マイクロバースト回数の上位ジョブ表。
  - (c): 同じ時間軸に TTFT p90 と congestion_score を並べた2軸の時系列、テナント別の散布図。
- [ ] D24-R2 データソースの認証方式を決める。「閲覧者の認証情報」にすると D27 の行アクセスポリシーと D28 のマスキングが閲覧者ごとに効く。「オーナーの認証情報」にすると全員が同じ行を見る。テナント分離を崩さない方を選び、理由を書く。
- [ ] D24-R3 期間の既定値を直近7日にし、すべてのグラフで `event_date` のパーティションが絞られるようにする(データソースの日付範囲を `event_date` に結びつける)。
- [ ] D24-R4 BI Engine の要否を次の手順で判断する。
  1. 予約なしでレポートを開き、各グラフのクエリを `INFORMATION_SCHEMA.JOBS` から取り出す(`labels` の `requestor` などで Data Studio のジョブを識別する)。
  2. 走査バイト数、所要時間、1日の推定クエリ数を表にする。
  3. 小さい予約(例: 1GiB)を短時間だけ作り、同じ操作で `bi_engine_statistics.bi_engine_mode`(`FULL`、`PARTIAL`、`DISABLED`)と所要時間を比べる。
  4. 予約の時間課金と、削減できるオンデマンドの走査費用を比べ、要否を決める。比べたあとは予約を破棄する。

### 受け入れ基準

- [ ] 3ページが表示され、(a) と (c) のテナントのフィルタが効く。
- [ ] テナントAの利用者アカウントで開くと、テナントBの行が表示されない(D27 と共通)。権限のない利用者には IP アドレス列がハッシュ値で表示される(D28 と共通)。
- [ ] BI Engine の比較表が docs/data/dashboard.md にある。

### 証拠

- docs/evidence/D24-dashboard-pages.png: 3ページの画面
- docs/evidence/D24-tenant-view.png: テナントAの利用者で開いた画面
- docs/evidence/D24-bi-engine-compare.md: 予約なし、ありの比較表

### 関連する設計判断

- docs/adr/0357-bigquery-pricing-model.md(課金モデル。BI Engine の判断材料をここに含める)

### 注意点

- Data Studio は Terraform で作れない。レポートの作り方(手順と設定値)を docs/data/dashboard.md に残し、課題の「コンソールの手作業は調査目的に限る」の例外として記録する。
- VPC Service Controls の境界を強制にすると、Data Studio から境界内の BigQuery を読めなくなる場合がある。アクセスレベルか上りルールが要るかを、N11 の設計(許可は3つだけ)と合わせて判断する。合わない場合の扱い(閲覧者を境界内の ID に限るなど)を記録する。

---

## D25 異常検知

- 区分: 必須
- 想定工数: 2h
- 関門: 3(2027-01-06)
- 依存: D20、D10

### 目的

BigQuery ML の時系列モデルで輻輳指標の異常を検知し、生成器が注入したマイクロバースト区間と突き合わせる。合格条件「検出の一致」の後半(D25 の異常検知も注入区間を拾う)を満たす。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| dataform/definitions/ml/congestion_arima.sqlx | `CREATE OR REPLACE MODEL`(`type: "operations"`) |
| dataform/definitions/ml/congestion_anomalies.sqlx | `ML.DETECT_ANOMALIES` の結果テーブル |
| dataform/definitions/ml/anomaly_vs_truth.sqlx | 注入区間との突き合わせ |
| docs/data/anomaly-detection.md | 学習期間、パラメータ、閾値、結果の記録 |

GCP 上のリソース: data-lake に `ml` データセット(CMEK、ラベルつき)を作り、モデル `ml.congestion_arima` を置く。

### 詳細要件

- [ ] D25-R1 入力の時系列を決める。マート (b) の `congestion_score`(または `ecn_mark_rate`)を、ジョブごとの1分間隔の系列にする。系列の数を、ジョブ数が多すぎない範囲(例: 上位20ジョブ)に絞る。
- [ ] D25-R2 モデルを `model_type = 'ARIMA_PLUS'`、`time_series_timestamp_col = 'window_start_ts'`、`time_series_data_col = 'congestion_score'`、`time_series_id_col = 'job_id'` で作る。`data_frequency = 'PER_MINUTE'`、祝日効果は使わない(`holiday_region` を指定しない)。
- [ ] D25-R3 学習期間は、バーストを注入していない区間にする(生成器の設定で「バーストなしの区間」を作る)。注入した区間を学習に含めると、異常が正常として学習される。
- [ ] D25-R4 検知は `ML.DETECT_ANOMALIES(MODEL ml.congestion_arima, STRUCT(0.99 AS anomaly_prob_threshold), (SELECT ... 評価期間 ...))` で行う。閾値を 0.95、0.99、0.999 で試し、注入区間との一致の度合いで決める。
- [ ] D25-R5 突き合わせを次の定義で行う。
  - 注入区間: 生成器の正解(`truth.microbursts`)の `job_id`、`start_ts`、`end_ts`。
  - 検知: `is_anomaly = TRUE` の1分の点。
  - 区間が拾えた: 区間の開始から終了(1分単位に切り上げ)の間に、同じジョブの検知点が1つ以上ある。
  - 再現率(拾えた区間 / 注入区間)と、適合率(注入区間に入る検知点 / 全検知点)を出す。
- [ ] D25-R6 D10(Dataflow のステートフル検出)の結果とも並べ、3者(注入、D10、D25)の一致表を作る。D10 は区間と完全に一致させるが、D25 は統計的な検知なので、拾えなかった区間があれば理由(区間が1分より短い、系列の分散が大きいなど)を書く。
- [ ] D25-R7 モデルの再学習の頻度と、D22 の DAG に組み込むかを決める(組み込む場合は Dataform の `ml` タグで別に実行する)。

### 受け入れ基準

- [ ] 次のクエリで、注入区間の再現率が出る。

  ```sql
  SELECT COUNTIF(hit) / COUNT(*) AS recall FROM (
    SELECT t.job_id, t.start_ts,
           LOGICAL_OR(a.is_anomaly AND a.window_start_ts BETWEEN TIMESTAMP_TRUNC(t.start_ts, MINUTE) AND t.end_ts) AS hit
    FROM `data-lake.truth.microbursts` t
    LEFT JOIN `data-lake.ml.congestion_anomalies` a USING (job_id)
    GROUP BY 1, 2);
  ```

- [ ] 合格条件のための水準を決めて満たす(例: 注入区間をすべて拾う。拾えないものがあれば、その区間が D25 で拾えない理由と、D10 では拾えていることを示す)。
- [ ] `ML.ARIMA_EVALUATE` で各系列のモデルの次数と AIC が取れる。

### 証拠

- docs/evidence/D25-recall-precision.txt: 閾値ごとの再現率と適合率
- docs/evidence/D25-three-way.txt: 注入、D10、D25 の一致表
- docs/data/anomaly-detection.md

### 関連する設計判断

- なし(第6部のモデル A と比べるときの基準として記録を残す)

### 注意点

- BigQuery ML の学習はオンデマンドでは別料金(学習の走査量)になる。系列数と学習期間を絞る。
- 生成器の毎秒数百件では、1分あたりの系列が平らになりやすい。バーストの強さを設定で調整し、統計的に検知できる大きさにする。

---

## D26 データ共有

- 区分: 必須
- 想定工数: 1.5h
- 関門: 3(2027-01-06)
- 依存: D20、N11

### 目的

マート (a) を、境界の外の external プロジェクトに BigQuery Sharing(旧 Analytics Hub)で公開する。境界を越える正規の経路をこれだけにし、合格条件「持ち出しの拒否」(external から読めるのは共有だけ)を満たす。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/data/sharing.tf | exchange、listing、IAM |
| infra/external/sharing_subscriber.tf(層の分け方に従う) | external 側の購読(リンク済みデータセット) |
| docs/data/sharing.md | 共有するもの、しないもの、受け手の権限、境界のルール |

GCP 上のリソース:

- `google_bigquery_analytics_hub_data_exchange`(data-lake、`asia-northeast1`)
- `google_bigquery_analytics_hub_listing`(共有元は (a) だけを含む共有用データセット)
- `google_bigquery_analytics_hub_listing_iam_member`(external の購読者に `roles/analyticshub.subscriber`)
- external 側のリンク済みデータセット(`google_bigquery_analytics_hub_listing_subscription` か、購読 API)

### 詳細要件

- [ ] D26-R1 共有元のデータセット `share_tenant_quality` を data-lake に作り、マート (a) の承認済みビュー(またはテーブルのコピー)だけを置く。mart データセットを丸ごと listing にしない。
- [ ] D26-R2 共有する列を決める。テナント ID を含めるか、外部の受け手ごとにテナントを絞るか(行アクセスポリシーを共有元に付けるか、受け手ごとに listing を分けるか)を決めて docs/data/sharing.md に書く。
- [ ] D26-R3 listing の `restricted_export_config` を有効にし、受け手がリンク済みデータセットからデータを書き出せない(コピー、エクスポート、クエリ結果の保存が制限される)ようにする。`restrict_query_result` を有効にするかも決める。
- [ ] D26-R4 VPC Service Controls の扱いを決める。external は境界の外なので、受け手が共有を購読・照会できるように、境界の下りルール(egress)か上りルール(ingress)を最小限で書く。N11 の「許可するのは3つだけ」のうちの1つがこのルールになる。ルールの対象(ID、サービス `bigquery.googleapis.com` と `analyticshub.googleapis.com`、メソッド、リソース)を表にする。
- [ ] D26-R5 external 側の利用者アカウント(グループ)を決め、購読と照会だけができるようにする。照会の課金は external 側に付くことを確かめる。

### 受け入れ基準

- [ ] external の利用者が、リンク済みデータセットを通して (a) を照会できる。

  ```bash
  bq --project_id=external query --nouse_legacy_sql \
    'SELECT COUNT(*) FROM `external.linked_tenant_quality.mart_inference_quality`'
  ```

- [ ] 同じ利用者が、data-lake の mart データセットを直接照会すると拒否される(権限か VPC Service Controls の違反)。
- [ ] リンク済みデータセットから external のバケットへのエクスポートが拒否される。
- [ ] 監査ログに、境界のルールで許可された照会と、拒否された操作の両方が残る。

### 証拠

- docs/evidence/D26-subscriber-query.txt: external からの照会の成功
- docs/evidence/D26-direct-denied.txt: mart を直接読もうとして拒否された出力
- docs/evidence/D26-export-denied.txt: エクスポートが拒否された出力
- docs/evidence/D26-vpcsc-rules.md: 境界のルールの表

### 関連する設計判断

- docs/adr/0358-sharing-as-only-egress.md(共有を唯一の越境経路にした理由。第2部 N11 の境界設計の ADR から参照する)

### 注意点

- Terraform のリソース名は旧名の `analytics_hub` のまま残っている。gcloud も `gcloud bigquery-analytics-hub` など旧名の場合があるので確認する。
- 承認済みビューを共有元に置く場合、ビューの参照先(mart)をビューの承認済みデータセットに登録しないと、受け手の照会が失敗する。
