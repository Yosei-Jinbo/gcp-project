# 第1部 プラットフォーム基盤 / GKE クラスタとワークロード

> 出典: gcp-project-all.md 第1部「必須要件」P7、P8、P9

## このセクションのゴール

Shared VPC 上の限定公開 Standard クラスタに、S2 の生成器、配信API、不正レコードの再処理ワーカーの3つを載せる。配信APIは Gateway API で内部アプリケーションロードバランサに載り、名前空間をまたぐ通信は既定で拒否され、再処理ワーカーは Pub/Sub の未配信メッセージ数で増減する。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| P7 | GKE クラスタ | 必須 | 3h | 2(2026-12-23) | P1、P4、P5、N1、N2 |
| P8 | GKE 上のワークロード | 必須 | 4h | 2(S2 生成器)、3(配信API、再処理ワーカー) | P7、D3、D12、D23 |
| P9 | 自動スケール | 必須 | 1.5h | 3(2027-01-06) | P8、D2 |

## 前提

- N1 のIP計画で、GKE 用のノードサブネット、Pod 用・Service 用のセカンダリ範囲、プロキシ専用サブネットが決まっている。
- N2 で platform が Shared VPC のサービスプロジェクトになり、GKE サービスエージェントに `roles/container.hostServiceAgentUser` と `roles/compute.networkUser` が付いている。
- 生成器(00-common/02-generator.md)のコンテナイメージをビルドできる。

## P7 GKE クラスタ

- 区分: 必須
- 想定工数: 3h
- 関門: 2(2026-12-23)
- 依存: P1、P4、P5、N1、N2

### 目的

S2 の生成器、配信API、推論サーバ(M9)、学習ジョブ(M6)を載せる共通の実行基盤を作る。外部IPなし、鍵なしのまま運用できる構成を確かめる。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/platform/gke.tf | クラスタとノードプール |
| infra/platform/gke_iam.tf | ノード SA、Workload Identity の対応付け |
| infra/platform/outputs.tf | クラスタ名、DNS エンドポイント、Workload Identity プール名 |

GCP 上に作るリソース:

| リソース | Terraform リソース名 | 主な設定 |
| --- | --- | --- |
| クラスタ | `google_container_cluster` | location = asia-northeast1-a(ゾーンクラスタ。費用の章に従う)、`remove_default_node_pool = true`、`datapath_provider = "ADVANCED_DATAPATH"`(Dataplane V2)、`workload_identity_config.workload_pool = "<project>.svc.id.goog"`、`private_cluster_config.enable_private_nodes = true`、`control_plane_endpoints_config.dns_endpoint_config.allow_external_traffic` の値を決める、`ip_allocation_policy` でセカンダリ範囲名を指定、`network` / `subnetwork` は net-host の self_link、`release_channel`、`gateway_api_config.channel = "CHANNEL_STANDARD"`、`deletion_protection` |
| ノードプール | `google_container_node_pool` | `node_config.spot = true`、`service_account` = gke-nodes SA、`workload_metadata_config.mode = "GKE_METADATA"`、`shielded_instance_config`、オートスケール 0〜N |

### 詳細要件

- [ ] P7-R1 Standard クラスタを Shared VPC(net-host のネットワーク、platform 用のサブネット)上に作る。
- [ ] P7-R2 ノードに外部IPを付けない(限定公開ノード)。ノードからの外向き通信は Cloud NAT(N10)経由に限る。
- [ ] P7-R3 コントロールプレーンへは DNS エンドポイント経由でだけ到達させる。IP ベースのエンドポイントを無効にする(`control_plane_endpoints_config.ip_endpoints_config.enabled = false`)。DNS エンドポイントへのアクセスは IAM(`container.clusters.connect` 権限)で制御されることを確かめる。
- [ ] P7-R4 CI(GitHub Actions)と作業者の端末から DNS エンドポイント経由で kubectl を使えるようにし、手順を docs/runbook.md に書く(`gcloud container clusters get-credentials <cluster> --dns-endpoint`)。
- [ ] P7-R5 Dataplane V2 を有効にする(NetworkPolicy の実装と、ネットワークポリシーのログに使う)。
- [ ] P7-R6 Workload Identity 連携を有効にし、ノードのメタデータを `GKE_METADATA` にする。Pod から既定のノード SA の権限が見えないことを確かめる。
- [ ] P7-R7 ノードプールは Spot VM にし、最小ノード数0を許す。費用の章の「使わない時間はノード数を0にする」手順(`gcloud container clusters resize` か Terraform の変数)を runbook に書く。
- [ ] P7-R8 システム Pod(kube-dns、gke-metrics-agent など)が Spot の中断で止まるのを避けるため、小さなオンデマンドのプールを置くか、Spot だけで許容するかを決める。
- [ ] P7-R9 マシンタイプとノード数の上限を、載せるワークロード(生成器、配信API、再処理ワーカー、後半の推論サーバと学習)から見積もって決める。
- [ ] P7-R10 Gateway API を有効にする(P8 で使う)。
- [ ] P7-R11 ノードのイメージは Container-Optimized OS(containerd)、Shielded GKE Nodes と Secure Boot を有効にする。Binary Authorization(E4)は後半で有効にするが、`binary_authorization` ブロックを置く場所を決めておく。
- [ ] P7-R12 クラスタのログとメトリクスは Cloud Logging / Monitoring に送る。システムとワークロードのログを集め、量が多ければ除外フィルタ(P10 の集約シンク側)で絞る。

### 受け入れ基準

- [ ] `gcloud container clusters describe <cluster> --zone=asia-northeast1-a --format="yaml(networkConfig.datapathProvider,workloadIdentityConfig,privateClusterConfig,controlPlaneEndpointsConfig)"` が要件どおり。
- [ ] `gcloud compute instances list --project=<platform> --format="table(name,networkInterfaces[0].accessConfigs)"` でノードに外部IPがない。
- [ ] DNS エンドポイント経由の `kubectl get nodes` が成功し、IP エンドポイントへの接続は失敗する(または存在しない)。
- [ ] `kubectl get nodes -L cloud.google.com/gke-spot` で全ワークロード用ノードが Spot である。

### 証拠

- docs/evidence/P7-cluster-config.txt: describe の出力
- docs/evidence/P7-dns-endpoint-kubectl.txt: DNS エンドポイント経由の kubectl の結果

### 関連する設計判断

- docs/adr/0109-gke-standard-vs-autopilot.md(08-design-decisions.md の「Standard と Autopilot」)

### 注意点

- ゾーンクラスタは1つ目のクラスタ管理料が無料枠に入る(請求先アカウントごと)。後半で devtools にもう1つクラスタを作る(E12)ので、管理料の発生を見込む。
- Shared VPC 上のクラスタは、ホスト側のファイアウォールで GKE が自動作成するルールを作れないことがある。GKE サービスエージェントにホストの `roles/compute.securityAdmin` を付けるか、必要なルールを自分で作るかを N9 で決める。
- Spot ノードは25秒前通知で回収される。配信APIは複数レプリカ + PodDisruptionBudget で耐える。

## P8 GKE 上のワークロード

- 区分: 必須
- 想定工数: 4h
- 関門: 2(S2 生成器を Kafka に流す)、3(配信APIと再処理ワーカー)
- 依存: P7、D3(Kafka)、D12(DLQ)、D23(配信APIの中身)

### 目的

3つの性質の違うワークロード(常時送信する生成器、リクエストに応答する API、キュー駆動のワーカー)を同じクラスタで分離して動かす。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| k8s/base/namespaces.yaml | 名前空間: `generator`、`serving`、`reprocessor`(後半で `ml-serving`、`training` を追加) |
| k8s/base/network-policies/default-deny.yaml | 各名前空間の既定拒否(Ingress と Egress) |
| k8s/base/network-policies/allow-*.yaml | 必要な通信だけを許可するポリシー |
| k8s/generator/ | S2 生成器の Deployment、KSA、ConfigMap(シード、偏りの設定) |
| k8s/serving/ | 配信APIの Deployment、Service、KSA、HealthCheckPolicy、PodDisruptionBudget |
| k8s/serving/gateway.yaml | `Gateway`(gatewayClassName = `gke-l7-rilb`)と `HTTPRoute` |
| k8s/reprocessor/ | 再処理ワーカーの Deployment、KSA |
| k8s/kustomization.yaml | Kustomize の構成(E5 の GitOps でそのまま使う) |
| generator/、pipelines/ または services/ 配下 | 各コンテナのソースと Dockerfile(配信APIと再処理ワーカーは Go で書いてよい) |

GCP 上に作るリソース:

| リソース | Terraform リソース名 |
| --- | --- |
| Artifact Registry リポジトリ(イメージ置き場) | `google_artifact_registry_repository`(format = DOCKER、location = asia-northeast1、CMEK) |
| プロキシ専用サブネット(N1 で作成済み) | `google_compute_subnetwork`(purpose = REGIONAL_MANAGED_PROXY) |
| KSA と GSA の対応付け | `google_service_account_iam_member` |

### 詳細要件

- [ ] P8-R1 S2 生成器を `generator` 名前空間で動かし、Managed Service for Apache Kafka へ鍵なし(Workload Identity + Kafka の OAuth / SASL OAUTHBEARER)で書き込む。シードと偏りの設定は ConfigMap で渡す。
- [ ] P8-R2 配信APIを `serving` 名前空間で動かし、`Gateway`(`gke-l7-rilb`)と `HTTPRoute` で内部アプリケーションロードバランサに載せる。N7 のサービスアタッチメントはこの LB を公開する。
- [ ] P8-R3 配信APIに readiness / liveness プローブを付け、`HealthCheckPolicy` で LB のヘルスチェックのパスを合わせる。
- [ ] P8-R4 再処理ワーカーを `reprocessor` 名前空間で動かす。D12 のデッドレタートピックのサブスクリプションを購読し、修正できるレコードは S1 のトピックに再 publish、できないものは GCS か BigQuery の隔離テーブルに書く。処理の仕様(何を直せるか)を D12 と合わせて決める。
- [ ] P8-R5 3つのワークロードそれぞれに専用 KSA を作り、P5 の GSA(s2-generator、serving-api、reprocessor)に対応付ける。
- [ ] P8-R6 全名前空間に既定拒否の NetworkPolicy(`podSelector: {}`、`policyTypes: [Ingress, Egress]`)を置く。
- [ ] P8-R7 許可するのは次の通信だけにする: 各名前空間から kube-dns(kube-system の 53/UDP,TCP)、メタデータサーバ(169.254.169.254/32 の 80、988)、Google API(PSC エンドポイントか restricted VIP のアドレス、443)、Kafka のブローカー(9092 など)、LB のプロキシ専用サブネットとヘルスチェック範囲(35.191.0.0/16、130.211.0.0/22)から配信APIへの Ingress。
- [ ] P8-R8 名前空間をまたぐ通信は原則なし。必要になった場合だけ `namespaceSelector` で個別に許可し、理由をマニフェストのコメントに書く。
- [ ] P8-R9 リソースの requests / limits を設定する(Spot ノードの詰め込みと HPA の前提)。
- [ ] P8-R10 イメージは Artifact Registry から取得し、タグではなくダイジェストで指定する(E4 の署名検証の前提)。

### 受け入れ基準

- [ ] `kubectl get pods -A` で3つのワークロードが Running。
- [ ] Kafka のトピックに S2 のメッセージが届く(`kafka-console-consumer` か Dataflow 側の取り込み件数で確認)。
- [ ] 内部 LB の IP に、同じ VPC 内の検証用 VM(外部IPなし)から `curl http://<ilb-ip>/healthz` が 200 を返す。
- [ ] `generator` 名前空間の Pod から `serving` の Service に `curl` すると接続できない(タイムアウト)。
- [ ] `kubectl get networkpolicy -A` で全名前空間に default-deny がある。

### 証拠

- docs/evidence/P8-workloads-running.txt: Pod 一覧
- docs/evidence/P8-gateway-ilb.txt: Gateway の状態(`kubectl describe gateway`)と curl の結果
- docs/evidence/P8-networkpolicy-deny.txt: 名前空間をまたぐ通信が拒否された記録

### 関連する設計判断

- docs/adr/0110-gke-workload-isolation.md: 名前空間の切り方、NetworkPolicy の許可一覧

### 注意点

- Dataplane V2 の NetworkPolicy では、ノード上のメタデータサーバへの Egress を許可しないと Workload Identity のトークン取得が失敗する。
- `gke-l7-rilb` にはプロキシ専用サブネットが必要。Shared VPC ではホスト側に作る。
- Kafka の OAuth 認証は Managed Kafka が提供する認証ハンドラ(ライブラリ)を使う。言語ごとの対応を D3 で確認する。

## P9 自動スケール

- 区分: 必須
- 想定工数: 1.5h
- 関門: 3(2027-01-06)
- 依存: P8、D2、D12

### 目的

キューの滞留に応じてワーカーを増減させる。CPU ではなく外部メトリクスで HPA を動かす構成を作る。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| k8s/platform/custom-metrics-adapter/ | Custom Metrics Stackdriver Adapter のマニフェスト(公式のものを固定バージョンで取り込む) |
| k8s/reprocessor/hpa.yaml | `autoscaling/v2` の HorizontalPodAutoscaler |
| infra/platform/gke_iam.tf | アダプタの KSA に `roles/monitoring.viewer` |

### 詳細要件

- [ ] P9-R1 Custom Metrics Stackdriver Adapter を導入し、Workload Identity で Cloud Monitoring を読む。
- [ ] P9-R2 HPA の指標は外部メトリクス `pubsub.googleapis.com|subscription|num_undelivered_messages` とし、`metric.selector` で DLQ のサブスクリプション(`resource.labels.subscription_id`)に絞る。
- [ ] P9-R3 目標値(`target.type: AverageValue`、1 Pod あたりの未配信数)と、minReplicas / maxReplicas を決める。minReplicas = 0 にしたい場合は HPA だけでは不可なので、1にするか、KEDA などの別手段にするかを決めて書く。
- [ ] P9-R4 増減の振動を抑えるため `behavior.scaleDown.stabilizationWindowSeconds` を設定する。
- [ ] P9-R5 Cloud Monitoring のメトリクスは数分遅れることを踏まえ、増加までの時間を計測して記録する。

### 受け入れ基準

- [ ] 生成器で不正レコードを大量に注入すると、`kubectl get hpa -n reprocessor -w` で REPLICAS が増え、捌き終わると減る。
- [ ] `kubectl get --raw "/apis/external.metrics.k8s.io/v1beta1/namespaces/reprocessor/pubsub.googleapis.com|subscription|num_undelivered_messages"` が値を返す。

### 証拠

- docs/evidence/P9-hpa-scaleout.txt: HPA の推移(時刻つき)
- docs/evidence/P9-hpa-scaleout.png: Cloud Monitoring の未配信数とレプリカ数を並べたグラフ

### 関連する設計判断

- 単独の ADR は不要。0110 に指標と上下限の決め方を追記する。

### 注意点

- アダプタは Workload Identity 有効のクラスタで、KSA `custom-metrics-stackdriver-adapter`(名前空間 `custom-metrics`)に GSA を対応付けるか、principal に直接ロールを付ける。
- Spot ノードのオートスケールと HPA が重なるので、ノードの最大数が足りないと Pending のまま止まる。
