# 第6部 MLパイプライン / 配信

> 出典: gcp-project-all.md 第6部「配信」M9、M10

## このセクションのゴール

同じモデルを、GKE 上のオンライン推論、BigQuery からのバッチ推論、Dataflow の RunInference によるストリーム推論の3経路で動かす。オンライン推論は Gateway API の重み付きルーティングでカナリアリリースでき、3経路が同じ入力に同じ予測を返すことを自動で確かめられる。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| M9 | オンライン推論 | 必須 | 5h | 7(2027-03-15) | P7、P8、M3、M8 |
| M10 | バッチ推論とストリーム推論 | 必須 | 5h | 7(2027-03-15) | M8、D7 |

## 前提

- Model Registry に登録済みの版があり、成果物(モデルファイル)が CMEK バケットにある(M8)。
- オンライン特徴量が Bigtable(M3)から取れる。
- P8 の Gateway API(内部アプリケーションロードバランサ)と、E5 の GitOps(Config Sync か Argo CD)が使える。

## 推論の入出力の約束

3経路で同じ予測を返すため、入出力を先に固定する。

| 項目 | 内容 |
| --- | --- |
| 推論ライブラリ | ml/serving/predictor.py の `Predictor` クラス1つ。前処理(欠損の扱い、カテゴリの符号化)、モデルの読み込み、予測を持つ。3経路すべてがこれを呼ぶ |
| 入力 | spec.yaml の特徴量の順序どおりの辞書。欠損は None |
| 出力 | `{"model": "a", "model_version": "...", "prediction": 0.123456, "request_id": "..."}`。予測値は小数点以下6桁で丸める |
| モデルの版 | 配信設定ファイル(k8s/ml-serving/model-version.yaml など)の1か所で決め、3経路が同じ値を読む。M12 のプルリクエストはこのファイルを書き換える |

## M9 オンライン推論

- 区分: 必須
- 想定工数: 5h
- 関門: 7(2027-03-15)
- 依存: P7、P8、M3、M8

### 目的

配信APIや他のサービスから、低遅延で予測を返す。モデルの入れ替えを、カナリアで一部の通信から試してから全体に広げる。

### 作成するもの

| パス | 内容 |
| --- | --- |
| ml/serving/predictor.py | 共通の推論ライブラリ |
| ml/serving/server/ | 推論サーバ(KServe のカスタム予測器、または FastAPI 等の素のサーバ) |
| ml/serving/server/Dockerfile | 推論サーバのイメージ(E4 の供給網を通す) |
| k8s/ml-serving/base/ | Deployment か InferenceService、Service、KSA、NetworkPolicy、HPA |
| k8s/ml-serving/overlays/stable、canary/ | 安定版とカナリア版(モデルの版だけが違う) |
| k8s/ml-serving/httproute.yaml | Gateway API の HTTPRoute(重み付きの backendRefs) |
| k8s/ml-serving/model-version.yaml | 配信するモデルの版(stable と canary) |

### 比較して選ぶこと: KServe か素の Deployment か

| 観点 | KServe | 素の Deployment |
| --- | --- | --- |
| 入れる手間 | KServe 本体、証明書管理などの依存を入れる。Knative を使わない RawDeployment モードにできるか確かめる | 追加の部品なし |
| カナリア | InferenceService の `canaryTrafficPercent` を持つが、Gateway API と二重管理になる | HTTPRoute の重みだけで制御 |
| モデルの読み込み | storageUri から自動で取得(GCS の Workload Identity 対応を確かめる) | 初期化コンテナか起動時に自前で取得 |
| 自動スケール | 0台まで縮める機能(Knative 使用時) | HPA |
| Binary Authorization | KServe が作る Pod のイメージ(storage-initializer など)も署名が要る | 自分のイメージだけ |
| 境界と NetworkPolicy | 追加のコントローラの通信を許可する必要 | 単純 |
| 学べること | 標準的な推論の規約(v2 推論プロトコル) | Gateway API の素の使い方 |

選んだ方と理由を docs/adr/0602-inference-paths.md の一部に書く。

### 詳細要件

- [ ] M9-R1 推論サーバは platform の GKE の名前空間 `ml-serving` に置き、専用 KSA を Workload Identity 連携で `sa-ml-serving`(M14)に結びつける。
- [ ] M9-R2 リクエストには `flow_key`(A)か `tenant_id`・`model_id`・`input_tokens`(B)だけを受け取り、残りの特徴量は M3 のオンラインストアから取る。取得できなかった特徴量は欠損として推論し、欠損した特徴量名をログに残す。
- [ ] M9-R3 起動時に model-version.yaml の版のモデルを GCS から読み込み、読み込み完了までは readinessProbe を失敗させる。
- [ ] M9-R4 カナリアは stable と canary の2つの Deployment(または InferenceService)を作り、HTTPRoute の `backendRefs` の `weight` で通信を分ける(例: 90 / 10 → 50 / 50 → 0 / 100)。重みの変更も Git のプルリクエスト経由にする。
- [ ] M9-R5 カナリアの判断に使う指標を決める: エラー率、p95 遅延、予測値の分布(stable との差)。Cloud Monitoring のダッシュボードに stable / canary を並べる(P10 の仕組み)。
- [ ] M9-R6 カナリアの進め方(手動で重みを変えるか、Cloud Deploy や Argo Rollouts で自動にするか)を決め、M12 の昇格と同じ手順に組み込む。
- [ ] M9-R7 全予測を M11 の予測ログに書く(非同期に Pub/Sub へ出す)。
- [ ] M9-R8 NetworkPolicy で、推論サーバへの通信を配信APIとゲートウェイからだけ許可する。

### 受け入れ基準

- [ ] 内部ロードバランサ経由で推論を呼び、モデルの版と予測値が返る。
- [ ] 重み 90 / 10 のとき、1,000 回呼ぶと canary の版を返す割合がおよそ1割になる。
- [ ] 重みを 0 / 100 に変えるプルリクエストをマージすると、GitOps で反映され、全リクエストが新しい版を返す。
- [ ] 署名のない推論サーバのイメージは Binary Authorization で拒否される(E4)。

### 証拠

- docs/evidence/M9-online-predict.txt: 推論の呼び出し結果
- docs/evidence/M9-canary-split.txt: 版ごとの応答件数
- docs/evidence/M9-canary-dashboard.png: stable / canary の指標

### 関連する設計判断

- docs/adr/0602-inference-paths.md
- docs/adr/0605-promotion-automation-boundary.md

### 注意点

- 内部アプリケーションロードバランサの Gateway で重み付き分割が使えることを、使う GatewayClass(`gke-l7-rilb`)で確かめる。
- オンライン特徴量の取得が遅延の大半になる。取得の p95 を別に計測する。

## M10 バッチ推論とストリーム推論

- 区分: 必須
- 想定工数: 5h
- 関門: 7(2027-03-15)
- 依存: M8、D7

### 目的

同じモデルを、まとめて大量に予測する経路(バッチ)と、流れてくるデータに順に予測を付ける経路(ストリーム)でも動かし、用途に応じた使い分けを示す。

### 作成するもの

| パス | 内容 |
| --- | --- |
| ml/batch/ | バッチ推論の起動コード(下記のどちらか) |
| dataform/definitions/ml/batch_predictions_a.sqlx | BigQuery ML で予測する場合の変換 |
| pipelines/inference/ | Dataflow の RunInference パイプライン |
| pipelines/inference/model_handler.py | `Predictor` を包む RunInference のモデルハンドラ |
| ml/serving/parity/three_way_check.py | 3経路の予測の突き合わせ |

### バッチ推論の方式(1つ選ぶ)

| 方式 | 内容 | 確かめること |
| --- | --- | --- |
| (a) BigQuery ML に取り込む | XGBoost のモデルを `CREATE MODEL ... OPTIONS(model_type='XGBOOST' ...)` で取り込み(または ONNX で取り込み)、`ML.PREDICT` で予測 | 前処理を SQL で再現できるか。取り込める形式とバージョン。予測値が Python と6桁まで一致するか |
| (b) Vertex AI のバッチ予測 | Model Registry の版に対し BigQuery を入出力にしたバッチ予測ジョブを起動 | カスタムコンテナ(`Predictor` を使う)で動かせるか。境界の中で動かせるか。費用 |

前処理を `Predictor` に寄せているので、一致させやすいのは (b)。(a) を選ぶ場合は、前処理の SQL と Python の一致を M2 と同じ方法で検査する。

### 詳細要件

- [ ] M10-R1 バッチ推論は日次で、前日分のスパイン(M1 と同じ)に対して予測し、`ml_predictions.batch_a` / `batch_b` に書く。起動は D22 の Airflow DAG の末尾か、M12 のスケジューラから行う。
- [ ] M10-R2 ストリーム推論は Dataflow の RunInference で、D7 の特徴量の出力(M2 のストリーム側)を入力にし、予測を `ml_predictions.stream_a` と Pub/Sub(下流の通知用)に書く。ワーカーは Shared VPC、外部IPなし、専用サービスアカウント。
- [ ] M10-R3 モデルハンドラは `Predictor` を使い、モデルの版は model-version.yaml から読む。版を切り替えるときは D13 の無停止の入れ替え(互換性のある更新)で行う。
- [ ] M10-R4 3経路の突き合わせ: 評価用に固定した入力集合(例: 1,000 件の特徴量ベクトル、ml_training.parity_inputs)を、オンライン(HTTP で呼ぶ)、バッチ、ストリーム(テスト用トピックに流す)の3経路に通し、`request_id` で結合して予測値を比べる。許容誤差は丸め後の完全一致。
- [ ] M10-R5 突き合わせは CI(M13)の結合テストとしても、本番の配信設定の変更後にも実行する。結果を `ml_predictions.parity_results` に残す。
- [ ] M10-R6 予測にはすべてモデルの版を付け、版の違う予測を比べないようにする。

### 受け入れ基準

- [ ] バッチ推論の結果テーブルに前日分の予測が入る。
- [ ] ストリーム推論のジョブが動き、生成器のデータに数十秒以内に予測が付く。
- [ ] 3経路の突き合わせで、1,000 件すべての予測が一致する(合格条件「特徴量と推論の一致」の後半)。
- [ ] model-version.yaml を書き換えると、3経路とも新しい版で予測する(突き合わせを再実行して一致)。

### 証拠

- docs/evidence/M10-batch-predictions.txt: バッチ推論の件数と抜粋
- docs/evidence/M10-stream-job.png: RunInference のジョブグラフ
- docs/evidence/M10-three-way-parity.txt: 3経路の突き合わせ結果

### 関連する設計判断

- docs/adr/0602-inference-paths.md

### 注意点

- ストリーム推論の入力は暫定値の特徴量なので、M2 の確定値で学習したモデルとのずれが出る。M11 で計測する。
- RunInference は Python SDK が中心。D7 を Java で書いた場合は、推論だけ別の Python ジョブにするか、言語をまたぐ変換を使う。

## セクション完了の定義

- オンライン推論がカナリアで入れ替えられる。
- バッチとストリームの推論が動き、3経路の予測が同じ入力で一致する。
- モデルの版が配信設定ファイル1か所で決まる。
