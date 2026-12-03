# 第6部 MLパイプライン / 学習と評価

> 出典: gcp-project-all.md 第6部「学習と評価」M5〜M8

## このセクションのゴール

データ検証、特徴量、学習、評価、登録を Kubeflow Pipelines(KFP)の1本のパイプラインにし、Gemini Enterprise Agent Platform(旧 Vertex AI)のパイプライン機能で実行する。学習ジョブ本体は GKE 上で Kueue の待ち行列に入れて Spot VM で動かし、中断から再開できる。全試行を実験管理に残し、現行モデルを上回ったモデルだけをモデルレジストリに登録する。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| M5 | パイプライン定義 | 必須 | 6h | 6(2027-02-15) | M1、M4 |
| M6 | 学習の実行基盤 | 必須 | 6h | 6(2027-02-15) | P7、M5 |
| M7 | 探索と記録 | 必須 | 3h | 7(2027-03-15) | M5、M6 |
| M8 | 評価の関門 | 必須 | 4h | 6(2027-02-15) | M5 |

関門6では、M5 のパイプラインを手動で起動し、M8 の関門を通ってモデル登録まで進めば足りる。M6 の GKE 実行と M7 の並列探索は関門7までに厚くする。

## 前提

- M1 の学習データと M4 のスナップショットがある。
- platform の GKE クラスタ(P7)に学習用の Spot ノードプールを足せる。
- Artifact Registry と E4 の供給網(署名、SBOM)が、遅くとも関門7までに使える。関門6の時点では署名なしでもよいが、M13 で必ず通す。

## M5 パイプライン定義

- 区分: 必須
- 想定工数: 6h
- 関門: 6(2027-02-15)
- 依存: M1、M4

### 目的

学習の手順を、手で順番に実行するものから、1回の起動で最後まで進む定義に変える。M12 の継続学習が、このパイプラインを起動する。

### 作成するもの

| パス | 内容 |
| --- | --- |
| ml/pipeline/pipeline.py | KFP のパイプライン定義(`@dsl.pipeline`) |
| ml/pipeline/compile.py | YAML へのコンパイル(CI と M12 が使う) |
| ml/pipeline/components/<段名>/ | 各段のコード、Dockerfile、component.yaml か `@dsl.container_component` |
| ml/pipeline/config/model_a.yaml、model_b.yaml | モデルごとのパラメータ(特徴量、評価閾値、探索範囲) |
| ml/train/ | 学習コード本体(M6 のコンテナ) |
| ml/eval/ | 評価コード(M8) |
| infra/data/ml_pipeline.tf | パイプライン用のバケット(パイプラインルート)、サービスアカウント、IAM |

### コンポーネント一覧

| 段 | コンポーネント | 入力 | 出力アーティファクト | キャッシュ |
| --- | --- | --- | --- | --- |
| 1 | validate_data | 学習テーブル名、spec.yaml | `Metrics`(行数、NULL率、正例率)、`Artifact`(検証レポート) | 有効 |
| 2 | snapshot(M4) | 学習テーブル名、時刻 | `Dataset`(スナップショット名、行数、ハッシュをメタデータに) | 無効(毎回新しい時点を固定するため) |
| 3 | split | `Dataset` | `Dataset` × 3(train / valid / test、境界時刻をメタデータに) | 有効 |
| 4 | train(M6) | train、valid、ハイパーパラメータ、シード | `Model`(成果物の GCS URI)、`Metrics`(検証指標) | 有効 |
| 5 | tune(M7、任意で 4 と置き換え) | train、valid、探索範囲 | 最良の `Model`、全試行の一覧 | 無効 |
| 6 | evaluate(M8) | 新 `Model`、現行モデルの URI、test | `ClassificationMetrics` / `Metrics`、テナント別指標の `Artifact`、判定(bool) | 有効 |
| 7 | register(条件つき) | 新 `Model`、判定、データの版 | Model Registry のモデル版(リソース名) | 無効 |

段7は `dsl.If(evaluate.outputs["passed"] == True)` で囲み、不合格なら登録もプルリクエストの作成(M12)も起きないようにする。

### 詳細要件

- [ ] M5-R1 各段を別のコンテナイメージにする(共通の基底イメージから派生させてよい)。イメージはダイジェスト(`@sha256:`)で指定し、タグで指定しない。
- [ ] M5-R2 パイプラインのパラメータは、モデル(A / B)、学習テーブル、シード、探索の有無、評価閾値の設定ファイルのパスとする。同じ定義でモデル A と B の両方を回す。
- [ ] M5-R3 キャッシュを有効にし、入力が同じ段は再実行しない。キャッシュを無効にする段(snapshot、tune、register)は理由をコードのコメントに書く。キャッシュが効いたことを2回目の実行で確かめる。
- [ ] M5-R4 パイプラインルートは data-lake の CMEK バケット(`gs://<proj>-ml-pipeline-root`)にする。パイプラインジョブ自体にも CMEK を指定する(`encryption_spec_key_name`)。
- [ ] M5-R5 パイプラインは専用サービスアカウント `sa-ml-pipeline` で実行し、ネットワークは Shared VPC を指定する(ピアリングが要る機能を使う場合は、PSC インターフェースを選ぶ)。
- [ ] M5-R6 実行は `aiplatform.PipelineJob(...).submit()` で行い、起動スクリプトを ml/pipeline/run.py に置く。M12 の自動起動も同じスクリプトを使う。
- [ ] M5-R7 validate_data は閾値を超えたら失敗させ、下流を止める(行数の下限、NULL率の上限、正例率の範囲)。

### 受け入れ基準

- [ ] `python ml/pipeline/run.py --model a` で起動し、全段が成功して Model Registry に版が増える(関門6の条件)。
- [ ] 入力を変えずに2回目を実行すると、split、train、evaluate がキャッシュで飛ばされる。
- [ ] 不正な学習データ(NULL 率を上げた生成器の出力)で起動すると validate_data で止まり、train 以降が実行されない。

### 証拠

- docs/evidence/M5-pipeline-run.png: パイプラインの実行グラフ(全段成功)
- docs/evidence/M5-cache-hit.png: 2回目の実行でキャッシュが効いた画面
- docs/evidence/M5-validate-fail.txt: 検証段で止まった記録

### 関連する設計判断

- docs/adr/0601-managed-vs-self-hosted-pipeline.md

### 注意点

- Terraform の名称は `google_vertex_ai_*` のまま。パイプラインジョブ自体は Terraform で作らず、パイプラインルートや権限だけを Terraform で作る。
- KFP v2 の SDK を使う。v1 の書き方の情報が多いので混ぜない。

## M6 学習の実行基盤

- 区分: 必須
- 想定工数: 6h
- 関門: 6(2027-02-15)、厚くするのは 7
- 依存: P7、M5

### 目的

学習ジョブを GKE の待ち行列に入れ、安い Spot VM で動かしても中断から再開できるようにする。同じコンテナをマネージドのカスタム学習でも動かし、両者の違いを自分で確かめる。

### 作成するもの

| パス | 内容 |
| --- | --- |
| infra/platform/gke_training_pool.tf | 学習用の Spot ノードプール(CPU、0 台まで縮む自動スケール、taint) |
| k8s/kueue/ | Kueue のインストール(Config Sync か Helm)と、下表のリソース |
| k8s/ml-training/ | 学習用の名前空間、KSA、NetworkPolicy |
| ml/train/checkpoint.py | チェックポイントの保存と再開 |
| ml/pipeline/components/train/launch_gke.py | パイプラインの段から GKE に Job を投入し、完了を待つ |

### Kueue のリソース

| リソース | 名前(例) | 内容 |
| --- | --- | --- |
| ResourceFlavor | `spot-cpu` | nodeLabels: `cloud.google.com/gke-spot: "true"`、`pool: training`。tolerations で学習プールの taint を許可 |
| ResourceFlavor | `ondemand-cpu`(任意) | Spot が取れないときの退避先 |
| ClusterQueue | `cq-training` | `spot-cpu` の CPU / メモリの nominalQuota(例: 16 vCPU、64Gi)。`preemption` と `queueingStrategy: BestEffortFIFO` を決める |
| LocalQueue | `lq-training`(名前空間 ml-training) | `cq-training` に接続。Job に `kueue.x-k8s.io/queue-name: lq-training` を付ける |
| WorkloadPriorityClass | `retrain-scheduled`、`hpo-trial` | 定期再学習を探索より優先する |

### 詳細要件

- [ ] M6-R1 学習用ノードプールは Spot VM、外部IPなし、Workload Identity 連携、`taint: workload=training:NoSchedule`、最小0台。ノードの自動プロビジョニングは使わず、プールを明示的に作る。
- [ ] M6-R2 学習 Job は Kubernetes の `batch/v1 Job` として投入し、`suspend: true` で作って Kueue に起動を任せる。リソース要求(requests)を必ず書く。
- [ ] M6-R3 チェックポイントは一定間隔(例: ブースティングの N 回ごと、または 1 分ごと)で GCS(CMEK)に保存する。再起動時は最新のチェックポイントから再開する。XGBoost なら `xgb_model` 引数で続きから学習する。
- [ ] M6-R4 Spot の中断に備え、SIGTERM を受けたらチェックポイントを書いて終了するハンドラを入れる。Job の `backoffLimit` と `podFailurePolicy` で、中断による失敗は再試行、コードの失敗は再試行しないように分ける。
- [ ] M6-R5 中断と再開を実際に試す。学習中のノードを `gcloud compute instances simulate-maintenance-event` か Pod の削除で止め、再開後の最終モデルが中断なしの実行と一致すること(シード固定)を確かめる。
- [ ] M6-R6 同じコンテナを Vertex AI のカスタム学習(`CustomJob`、Spot を指定)でも実行し、次の観点で比べて ADR に書く: 起動までの時間、1回あたりの費用、待ち行列と優先度の制御、中断時の挙動、ネットワークと境界の設定の手間、ログとメトリクスの見え方。
- [ ] M6-R7 パイプラインの train 段は、設定で `gke` と `vertex` を切り替えられるようにする。既定値は ADR の結論に従う。

### 受け入れ基準

- [ ] `kubectl get workloads -n ml-training` で学習 Job が Kueue に入り、Admitted になってから Pod が起動する。
- [ ] 枠を超える Job を同時に投入すると、超えた分が Pending(Kueue 上で待機)になる。
- [ ] 中断して再開した学習の評価指標が、中断なしの実行と一致する。

### 証拠

- docs/evidence/M6-kueue-workloads.txt: Workload の状態遷移
- docs/evidence/M6-preempt-resume.txt: 中断、再開、指標の比較
- docs/evidence/M6-gke-vs-vertex.md: 比較表

### 関連する設計判断

- docs/adr/0601-managed-vs-self-hosted-pipeline.md

### 注意点

- 学習プールはノード0台にしておき、学習のときだけ増える構成にする(費用)。
- Kueue のバージョンと API(v1beta1 など)を固定する。Config Sync で入れる場合は CRD の適用順に気をつける。

## M7 探索と記録

- 区分: 必須
- 想定工数: 3h
- 関門: 7(2027-03-15)
- 依存: M5、M6

### 目的

ハイパーパラメータ探索を並列に走らせても基盤を食いつぶさないようにし、どの試行がどのデータ・どのコードで何点だったかを後から追えるようにする。

### 作成するもの

| パス | 内容 |
| --- | --- |
| ml/pipeline/components/tune/ | 探索の段(試行を Kueue に投入し、結果を集める) |
| ml/pipeline/config/search_space_a.yaml、_b.yaml | 探索範囲 |
| ml/tracking.py | Vertex AI Experiments への記録の共通処理 |

### 詳細要件

- [ ] M7-R1 探索方式は、試行ごとに1つの Kubernetes Job を作り Kueue に投入する方式を基本にする(同時実行数を ClusterQueue の枠で縛るため)。Vertex AI のハイパーパラメータチューニングジョブを使う場合は、同時実行数を `parallel_trial_count` で縛り、Kueue を通らない理由を ADR に書く。
- [ ] M7-R2 同時実行数の上限は、ClusterQueue の枠と1試行の requests から決める(例: 枠 16 vCPU / 1試行 4 vCPU = 4 並列)。試行数は 20 程度にとどめる。
- [ ] M7-R3 Vertex AI Experiments に、試行ごとの実行(ExperimentRun)として次を残す。

| 種類 | 項目 |
| --- | --- |
| パラメータ | モデル(A/B)、全ハイパーパラメータ、シード、特徴量の一覧(spec.yaml のハッシュ) |
| データの版 | スナップショットのテーブル名、行数、内容ハッシュ、分割の境界時刻(M4) |
| コードの版 | Git のコミット、学習イメージのダイジェスト |
| 実行環境 | 実行先(gke / vertex)、ノード種別、Spot か、中断回数 |
| 指標 | 検証指標(A: PR-AUC、ROC-AUC、ログ損失。B: MAE、RMSE、p90 絶対誤差)、学習時間 |
| 成果物 | モデルの GCS URI |

- [ ] M7-R4 パイプラインの実行(PipelineJob)と Experiments を関連づけ、パイプラインの画面から試行一覧に飛べるようにする。
- [ ] M7-R5 最良の試行の選び方(検証指標の主指標、同点のときの規則)を config に書き、コードで選ぶ。

### 受け入れ基準

- [ ] 探索を起動すると、ClusterQueue の枠を超える試行が待機し、同時に動く数が上限を超えない(`kubectl get workloads` の時系列)。
- [ ] Experiments の一覧で、全試行のパラメータ、指標、データの版、イメージのダイジェストが見える。
- [ ] 同じデータの版、同じシード、同じパラメータの試行を2回走らせると指標が一致する(合格条件「学習の再現性」)。

### 証拠

- docs/evidence/M7-experiments.png: 試行一覧の画面
- docs/evidence/M7-concurrency.txt: 同時実行数の推移
- docs/evidence/M7-reproducibility.txt: 2回の実行の指標の比較

### 関連する設計判断

- docs/adr/0601-managed-vs-self-hosted-pipeline.md

### 注意点

- 再現性を崩す原因: 学習ライブラリの並列スレッド数(`nthread` を固定)、データの読み順(ORDER BY を付ける)、ライブラリのバージョン(イメージで固定)。

## M8 評価の関門

- 区分: 必須
- 想定工数: 4h
- 関門: 6(2027-02-15)
- 依存: M5

### 目的

新しいモデルが現行モデルより良いときだけ登録し、特定のテナントだけ悪くなるモデルを止める。合格条件「関門の働き」の本体。

### 作成するもの

| パス | 内容 |
| --- | --- |
| ml/eval/evaluate.py | 新旧モデルを同じ評価データで比べ、判定を出す |
| ml/eval/gate_rules.yaml | 判定ルール(モデルごと) |
| ml/eval/tests/ | 判定ルールの単体テスト |
| ml_training.eval_results | 評価結果の記録(全体とテナント別) |

### 判定ルール

| 判定 | モデル A(二値分類) | モデル B(回帰) |
| --- | --- | --- |
| 主指標 | PR-AUC(正例が少ないため ROC-AUC より優先) | MAE |
| 全体の合格条件 | 新 PR-AUC ≥ 現行 PR-AUC + δ_A | 新 MAE ≤ 現行 MAE × (1 − δ_B) |
| 副指標の悪化上限 | ログ損失が現行より ε 以上悪化しない | p90 絶対誤差が現行より ε 以上悪化しない |
| テナント別の条件 | テナント(またはジョブ種別)ごとの PR-AUC が、現行より τ_A を超えて下がらない | テナントごとの MAE が、現行より τ_B を超えて上がらない |
| 対象にするテナント | 評価データに一定件数(n_min)以上あるテナントだけ。少ないものは「判定不能」として記録 | 同左 |
| 現行モデルがないとき | 固定の下限(例: PR-AUC ≥ 正例率の2倍)を満たせば合格 | ベースライン(テナント × モデルの過去中央値)より MAE が小さければ合格 |

閾値(δ、ε、τ、n_min)の決め方:

- [ ] M8-R0 同じモデルをシードだけ変えて5回学習し、評価指標のばらつき(標準偏差 σ)を測る。δ は σ 程度(ノイズで合格しない値)、τ はテナント別指標のブートストラップ信頼区間の幅を目安にする。決めた値と根拠を gate_rules.yaml のコメントと ADR に残す。

### 詳細要件

- [ ] M8-R1 現行モデルは Model Registry の別名(alias)`production` が付いた版とし、評価のたびにその版を取り出す。
- [ ] M8-R2 新旧モデルは同じ評価データ(M1 の test 区間、同じスナップショット)で評価する。現行モデルの学習区間と評価区間が重なっていないことを確かめる。
- [ ] M8-R3 テナント別の指標を出し、`eval_results` に (model, version, tenant_id, metric, value, baseline_value, passed) で書く。
- [ ] M8-R4 判定結果(合否と理由)を KFP の出力にし、M5 の register 段の条件に使う。不合格の理由(どのテナントのどの指標か)をパイプラインのログと通知に出す。
- [ ] M8-R5 登録時は Model Registry の版に、データの版(M4)、評価指標、判定の詳細、学習イメージのダイジェストをラベルとメタデータで付ける。`production` の別名はここでは付け替えない(付け替えは M12 のプルリクエストのマージ後)。
- [ ] M8-R6 わざと劣化させたモデルを作る手段を用意する(特徴量を1つ外す、学習データの一部テナントのラベルを入れ替える、学習回数を極端に減らす)。設定1つで切り替えられるようにする。

### 受け入れ基準

- [ ] 通常の学習ではモデルが登録され、`eval_results` に全体とテナント別の結果が入る。
- [ ] わざと劣化させたモデル(全体の劣化)は全体の条件で止まり、登録されない。
- [ ] 特定のテナントだけ劣化させたモデル(全体は改善)はテナント別の条件で止まり、登録されない。
- [ ] 判定ルールの単体テストが通る(境界値: ちょうど δ、n_min 未満のテナントなど)。

### 証拠

- docs/evidence/M8-gate-pass.txt: 合格した評価結果
- docs/evidence/M8-gate-fail-overall.txt、M8-gate-fail-tenant.txt: 止まった記録と理由
- docs/evidence/M8-threshold-calibration.md: 閾値を決めた計測

### 関連する設計判断

- docs/adr/0605-promotion-automation-boundary.md

### 注意点

- 評価データの件数が少ないと、テナント別の判定がノイズで揺れる。n_min を置き、判定不能は不合格にしない。

## セクション完了の定義

- 手動起動1回で、検証からモデル登録まで進む(関門6)。
- 学習は GKE の Kueue 経由で Spot VM 上で動き、中断から再開できる。
- 全試行が実験管理に残り、同じ条件の2回の学習で指標が一致する。
- 劣化させたモデルは評価の関門で止まる。
