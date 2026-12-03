# 第6部 MLパイプライン / 発展

> 出典: gcp-project-all.md 第6部「発展」M15〜M17

## このセクションのゴール

必須要件が終わったあとに、任意で取り組む3項目。GPU での学習、実物の推論サーバ、自前のワークフロー基盤のいずれも、必須の仕組み(Kueue、Gateway API、KFP の定義)をそのまま使い回せることを示す。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| M15 | GPU での学習 | 発展 | 6h | なし(3/31 までに任意) | M6、M8 |
| M16 | 実物の推論サーバ | 発展 | 6h | なし | P8、D3 |
| M17 | 自前のワークフロー基盤 | 発展 | 5h | なし | M5 |

工数は 300h の配分の外に置く。必須が遅れているときは着手しない。

## 前提

- GPU の割り当て(asia-northeast1 の Spot GPU、例: NVIDIA L4 か T4)を早めに申請し、承認されている(00-common/01-prerequisites.md)。
- GPU は時間課金なので、取り組む時間だけノードプールを作り、終わったら Terraform で破棄する。

## M15 GPU での学習

- 区分: 発展
- 想定工数: 6h
- 関門: なし
- 依存: M6、M8

### 目的

Kueue で CPU と GPU の資源を使い分け、同じパイプラインでニューラルネットのモデルも学習できることを示す。

### 作成するもの

| パス | 内容 |
| --- | --- |
| infra/platform/gke_gpu_pool.tf | Spot GPU のノードプール(最小0台、taint、ドライバの自動インストール) |
| k8s/kueue/flavor-spot-gpu.yaml | ResourceFlavor `spot-gpu` と ClusterQueue への追加 |
| ml/train/nn/ | モデル A の小さなニューラルネット(PyTorch など) |
| ml/pipeline/config/model_a_nn.yaml | NN 版の設定 |

### 詳細要件

- [ ] M15-R1 GPU ノードプールは Spot、最小0台、`nvidia.com/gpu` の taint、GPU ドライバは GKE の自動インストールを使う。
- [ ] M15-R2 Kueue に `spot-gpu` の ResourceFlavor を足し、ClusterQueue に `nvidia.com/gpu` の枠を設ける。CPU の Job が GPU ノードに載らないこと、GPU の Job が GPU の枠で待つことを確かめる。
- [ ] M15-R3 モデル A を小さな多層パーセプトロン(または時系列向けの1次元畳み込み)で作り直し、M5 のパイプラインの train 段を差し替えるだけで動かす。
- [ ] M15-R4 チェックポイントからの再開(M6-R3、R4)を GPU でも確かめる。
- [ ] M15-R5 再現性(シード、決定的なアルゴリズムの設定)を確保し、M8 の評価の関門を通す。表形式モデルとの比較を記録する。

### 受け入れ基準

- [ ] GPU の Job が `spot-gpu` で Admitted になり、GPU ノードで動く。
- [ ] NN 版のモデルが評価の関門を通るか、通らない理由が記録されている。

### 証拠

- docs/evidence/M15-gpu-workload.txt
- docs/evidence/M15-nn-vs-gbdt.md

### 注意点

- GPU の Spot は取れないことがある。取れない場合の待ち時間も記録する。

## M16 実物の推論サーバ

- 区分: 発展
- 想定工数: 6h
- 関門: なし
- 依存: P8、D3

### 目的

S2 の推論トレースを合成値ではなく、実際の推論サーバの実測値にする。

### 作成するもの

| パス | 内容 |
| --- | --- |
| k8s/vllm/ | vLLM の Deployment、Service、HTTPRoute |
| generator/s2_real/ | vLLM に負荷をかけ、実測値を S2 の形式で Kafka に送るクライアント |

### 詳細要件

- [ ] M16-R1 小さなオープンモデル(例: 1B 前後)を vLLM で GPU ノードに載せる。モデルの重みは境界内の Cloud Storage(CMEK)から読み込み、外部からのダウンロードは Cloud NAT の許可先に限る。
- [ ] M16-R2 負荷クライアントは、テナントとモデルの偏り(D3 の設定)を再現してリクエストを送り、初回トークンまでの時間を実測して S2 のスキーマ(D1)で Kafka に送る。
- [ ] M16-R3 合成の S2 と実測の S2 を切り替えられるようにし、モデル B の学習データに実測値を混ぜたときの違いを記録する。

### 受け入れ基準

- [ ] vLLM のエンドポイントに推論を投げ、応答が返る。
- [ ] 実測の S2 が Kafka → Dataflow → BigQuery に届き、マート (a) に反映される。

### 証拠

- docs/evidence/M16-vllm-ttft.txt

### 注意点

- イメージが大きく、Binary Authorization の署名対象にもなる。E4 の供給網を通すか、例外の扱いを記録する。

## M17 自前のワークフロー基盤

- 区分: 発展
- 想定工数: 5h
- 関門: なし
- 依存: M5

### 目的

マネージドのパイプラインと同じ定義を、GKE 上に自前で立てた基盤でも動かし、運用の負担と得られる自由度を比べる。

### 作成するもの

| パス | 内容 |
| --- | --- |
| k8s/kfp/ または k8s/argo-workflows/ | 自前の Kubeflow Pipelines か Argo Workflows のインストール定義 |
| ml/pipeline/run_selfhosted.py | 同じパイプラインを自前の基盤に投入する起動コード |
| docs/evidence/M17-managed-vs-selfhosted.md | 比較の記録 |

### 詳細要件

- [ ] M17-R1 Kubeflow Pipelines(スタンドアロン)か Argo Workflows のどちらかを GKE に入れる。KFP なら M5 の YAML がそのまま使える。Argo なら変換が要る。
- [ ] M17-R2 メタデータの保存先(MySQL 相当、オブジェクトストア)を境界の中に置き、CMEK で暗号化する。
- [ ] M17-R3 M5 と同じパイプラインを実行し、キャッシュ、成果物の追跡、Experiments との連携がどこまで同じにできるかを比べる。
- [ ] M17-R4 比較の観点: 構築・運用の手間、費用(常時動くコンポーネント)、アップグレード、権限と境界の設定、Kueue との統合。

### 受け入れ基準

- [ ] 自前の基盤で同じパイプラインが最後まで動く。
- [ ] 比較の記録が M5/M6 の ADR から参照されている。

### 証拠

- docs/evidence/M17-selfhosted-run.png
- docs/evidence/M17-managed-vs-selfhosted.md

### 注意点

- 常時動くコンポーネントがあるので、検証が終わったら破棄する。

## セクション完了の定義

発展は任意。取り組んだ項目は、証拠と比較の記録が残っていれば完了とする。
