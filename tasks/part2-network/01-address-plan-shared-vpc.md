# 第2部 ネットワーク / アドレス設計と Shared VPC

> 出典: gcp-project-all.md 第2部「必須要件」N1、N2

## このセクションのゴール

構築前に、全 VPC のアドレス範囲を1枚の IP 計画書に確定させる。その計画どおりに net-host を Shared VPC ホストとして作り、platform と data-proc がサブネット単位の権限で GKE と Dataflow を載せられる状態にする。関門1(2026-12-09)では、この最小構成の上で Pub/Sub → BigQuery サブスクリプションの最短経路が通っていればよい。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| N1 | アドレス設計 | 必須 | 2h | 1(2026-12-09) | なし |
| N2 | Shared VPC | 必須 | 3h | 1(2026-12-09) | N1、P1、P2 |

## 前提

- P1 で 7 プロジェクト(net-host、platform、data-proc、data-lake、external ほか)ができている。
- P2 で network 層の Terraform 状態(seed のバケット内の `network/` プレフィックス)が使える。
- P4 の組織ポリシー「デフォルトネットワークの作成スキップ」が効いており、各プロジェクトに default VPC がない。

---

## N1 アドレス設計

- 区分: 必須
- 想定工数: 2h
- 関門: 1(2026-12-09)
- 依存: なし

### 目的

後から範囲を変えるとサブネット、GKE、VPN の経路広告、ファイアウォール、DNS がすべて作り直しになる。N3(BGP 広告)、N7(PSC)、N9(ファイアウォール)、N15(アドレス重複の発展)が、この計画書の値をそのまま参照する。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| docs/ip-plan.md | IP 計画書。下記の表と、範囲を選んだ理由 |
| infra/network/locals.tf | 計画書の値を `locals` の map にしたもの(サブネット作成と経路広告の唯一の出典) |

GCP 上のリソースはこの要件では作らない。

### 計画書に載せる表の列

| 列 | 内容 |
| --- | --- |
| 名前 | `snet-tyo-gke` のようにリージョン略号と用途を含める |
| VPC | `vpc-host`、`vpc-onprem`、`vpc-consumer` のどれか |
| プロジェクト | net-host / external |
| リージョン | asia-northeast1 / asia-northeast2 / global |
| 種別 | プライマリ、セカンダリ(Pod / Service)、プロキシ専用、PSC NAT、PSC エンドポイント、VIP、BGP リンク、予約 |
| CIDR | 範囲 |
| 使える数 | ホスト数、Pod 数、Service 数の上限 |
| 使うもの | GKE ノード、Dataflow ワーカー、ILB、Datastream 等 |
| 共有先 | Shared VPC で利用権限を与えるサービスプロジェクトとプリンシパル |
| BGP 広告 | 相手側に広告するか(する/しない) |
| 備考 | 拡張余地、N15 で意図的に重ねる対象か など |

### CIDR 案の例

以下はたたき台である。最終値は自分で決め、理由を計画書に書く。

| 名前 | VPC | リージョン | 種別 | CIDR | 使うもの |
| --- | --- | --- | --- | --- | --- |
| snet-tyo-gke | vpc-host | asia-northeast1 | プライマリ | 10.10.0.0/22 | GKE ノード(platform) |
| snet-tyo-gke / pods | vpc-host | asia-northeast1 | セカンダリ | 10.20.0.0/16 | GKE Pod |
| snet-tyo-gke / services | vpc-host | asia-northeast1 | セカンダリ | 10.30.0.0/20 | GKE Service |
| snet-tyo-dataflow | vpc-host | asia-northeast1 | プライマリ | 10.10.4.0/22 | Dataflow ワーカー(data-proc) |
| snet-tyo-general | vpc-host | asia-northeast1 | プライマリ | 10.10.8.0/24 | DNS 受信転送先、Datastream 用プロキシ VM、検証用 VM |
| snet-tyo-proxy | vpc-host | asia-northeast1 | プロキシ専用 | 10.10.16.0/23 | 内部アプリケーション LB(Gateway API) |
| snet-tyo-psc-nat | vpc-host | asia-northeast1 | PSC NAT | 10.10.20.0/24 | N7 のサービスアタッチメント |
| snet-tyo-netattach | vpc-host | asia-northeast1 | プライマリ | 10.10.21.0/28 | N8 で PSC インターフェースを選んだ場合のネットワークアタッチメント |
| psc-googleapis | vpc-host | global | PSC エンドポイント | 10.255.255.10/32 | N6 の Google API 向けエンドポイント(どのサブネットとも重ならない値) |
| snet-osk-general | vpc-host | asia-northeast2 | プライマリ | 10.11.0.0/22 | 副系(D34)の VM |
| snet-osk-dataflow | vpc-host | asia-northeast2 | プライマリ | 10.11.4.0/22 | 副系の Dataflow |
| snet-osk-proxy | vpc-host | asia-northeast2 | プロキシ専用 | 10.11.16.0/23 | 副系の内部 LB |
| (予約) | vpc-host | — | 予約 | 10.12.0.0/14 | 将来の拡張。今は使わない |
| snet-onprem-tyo | vpc-onprem | asia-northeast1 | プライマリ | 192.168.1.0/24 | 擬似オンプレ VM、CoreDNS(192.168.1.10) |
| (onprem 集約) | vpc-onprem | — | 予約 | 192.168.0.0/20 | 擬似オンプレ側が広告する集約範囲 |
| snet-consumer-tyo | vpc-consumer | asia-northeast1 | プライマリ | 172.20.0.0/24 | 外部利用者 VM、PSC エンドポイント(172.20.0.100) |
| restricted VIP | — | — | VIP | 199.36.153.4/30 | restricted.googleapis.com |
| private VIP | — | — | VIP | 199.36.153.8/30 | private.googleapis.com(比較用。使わない) |
| DNS 転送元 | — | — | Google 予約 | 35.199.192.0/19 | Cloud DNS の転送クエリの送信元。N5 で擬似オンプレへ広告 |
| BGP トンネル0 | — | asia-northeast1 | BGP リンク | 169.254.0.0/30 | HA VPN トンネル0 |
| BGP トンネル1 | — | asia-northeast1 | BGP リンク | 169.254.0.4/30 | HA VPN トンネル1 |
| psc-cloudsql | vpc-host | asia-northeast1 | PSC エンドポイント | 10.10.8.50/32(snet-tyo-general 内) | Cloud SQL(PSC 有効)への利用者側エンドポイント。N8 で使う |

ASN の例: net-host 側 Cloud Router は 64512、擬似オンプレ側 Cloud Router は 64513。

### 詳細要件

- [ ] N1-R1 上記の列をすべて持つ表を docs/ip-plan.md に作り、構築より前にコミットする。
- [ ] N1-R2 vpc-host、vpc-onprem、vpc-consumer の範囲が互いに重ならない。N15(発展)で意図的に重ねる範囲は「備考」に明記し、必須の段階では重ねない。
- [ ] N1-R3 GKE の Pod 範囲は「ノード数の上限 × ノードあたり最大 Pod 数(既定 110 → /24)」から逆算する。計算式を計画書に書く。
- [ ] N1-R4 Service 範囲は想定 Service 数(配信 API、推論サーバ、再処理ワーカー、PR ごとの検証環境 E3 の分)から決める。
- [ ] N1-R5 Dataflow サブネットは最大ワーカー数(X2 で決める自動スケール上限)+ 余裕で決める。
- [ ] N1-R6 プロキシ専用サブネットは東京と大阪に1つずつ置き、/23 以上にする(内部アプリケーション LB の推奨サイズ)。
- [ ] N1-R7 PSC 用に「サービスアタッチメントの NAT サブネット」と「Google API 向け PSC エンドポイントの IP」を別に確保する。PSC エンドポイントの IP はどのサブネットにも含まれない値にする。
- [ ] N1-R8 restricted VIP と DNS 転送元範囲(35.199.192.0/19)が経路広告の対象になることを「BGP 広告」列に書く。
- [ ] N1-R9 RFC1918 の中で 10.0.0.0/8 をGCP、192.168.0.0/16 を擬似オンプレ、172.16.0.0/12 を外部利用者、のように大きく分けた理由を書く。
- [ ] N1-R10 計画書の値を infra/network/locals.tf に写し、サブネットや広告範囲を Terraform 内で直書きしない。

### 受け入れ基準

- [ ] `python3 -c` などの短いスクリプト、または `ipcalc` で、計画書の全 CIDR の重複がないことを機械的に確認できる(スクリプトを tools/ に置いてもよい)。
- [ ] `git log --follow docs/ip-plan.md` の最初のコミットが、network 層の最初の apply より前である。
- [ ] N2 で作ったサブネットを `gcloud compute networks subnets list --project=<net-host> --format="table(name,region,ipCidrRange,secondaryIpRanges)"` で出すと、計画書と一致する。

### 証拠

- docs/evidence/N1-ip-plan-overlap-check.txt: 重複検査スクリプトの出力
- docs/evidence/N1-subnets-list.txt: 上記 `subnets list` の出力

### 関連する設計判断

- docs/adr/0201-address-plan.md(任意。範囲の大分けと拡張余地の考え方)

### 注意点

- GKE の DNS エンドポイントを使う限定公開クラスタ(P7)では、コントロールプレーン用の /28 は不要になる場合がある。使うクラスタのバージョンで確認し、必要なら 172.16.0.0/28 などを予約する。
- Cloud SQL はプライベートサービスアクセス(PSA、servicenetworking)ではなく PSC 有効(`psc_config.psc_enabled = true`)で作る。PSA は servicenetworking との VPC ピアリングを1本作るので、合格条件 ac13「VPC ピアリングは1本も存在しない」に反する。このため PSA 用の範囲(purpose = VPC_PEERING の global address)は計画書に載せない。Datastream のピアリング型プライベート接続用の /29 も同じ理由で載せない(N8)。

---

## N2 Shared VPC

- 区分: 必須
- 想定工数: 3h
- 関門: 1(2026-12-09)
- 依存: N1、P1、P2

### 目的

ネットワークの管理を net-host に集め、platform(GKE、Cloud SQL)と data-proc(Dataflow、Datastream)が自分のプロジェクトの課金と IAM のまま、共通のサブネットを使えるようにする。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/network/vpc.tf | vpc-host とサブネット(N1 の locals から生成) |
| infra/network/shared_vpc.tf | ホスト登録、サービスプロジェクト紐づけ、サブネット単位の IAM |
| infra/network/outputs.tf | サブネットの self_link、セカンダリ範囲名を platform / data 層へ出力 |
| docs/network/service-agents.md | GKE と Dataflow のサービスエージェントに必要な権限を特定した記録 |

GCP 上に作るリソース:

| リソース | Terraform リソース名 |
| --- | --- |
| VPC(vpc-host、auto_create_subnetworks = false、routing_mode = GLOBAL) | google_compute_network |
| サブネット(東京・大阪、セカンダリ範囲、Private Google Access 有効) | google_compute_subnetwork |
| プロキシ専用サブネット(purpose = REGIONAL_MANAGED_PROXY、role = ACTIVE) | google_compute_subnetwork |
| PSC NAT サブネット(purpose = PRIVATE_SERVICE_CONNECT) | google_compute_subnetwork |
| Shared VPC ホスト登録 | google_compute_shared_vpc_host_project |
| サービスプロジェクト紐づけ(platform、data-proc) | google_compute_shared_vpc_service_project |
| サブネット単位の利用権限 | google_compute_subnetwork_iam_member |
| ホストプロジェクトでの追加権限(GKE 用) | google_project_iam_member |

### 詳細要件

- [ ] N2-R1 net-host を Shared VPC ホストに登録し、platform と data-proc だけをサービスプロジェクトにする。data-lake、devtools、external は紐づけない。
- [ ] N2-R2 `roles/compute.networkUser` はプロジェクト単位で与えず、サブネット単位で与える。対応は次を基準にする。

  | サブネット | 与える相手 |
  | --- | --- |
  | snet-tyo-gke | platform の GKE サービスエージェント(`service-<platform番号>@container-engine-robot.iam.gserviceaccount.com`)、platform の Google API サービスエージェント(`<platform番号>@cloudservices.gserviceaccount.com`) |
  | snet-tyo-dataflow、snet-osk-dataflow | data-proc の Dataflow サービスエージェント(`service-<data-proc番号>@dataflow-service-producer-prod.iam.gserviceaccount.com`)、Dataflow ワーカーの専用 SA(P5) |
  | snet-tyo-general | 用途ごとに必要な SA だけ(Datastream 用プロキシ VM の SA など) |
  | snet-tyo-proxy | 与えない(LB が使う) |

- [ ] N2-R3 GKE のサービスエージェントにホストプロジェクトの `roles/container.hostServiceAgentUser` を与える。ファイアウォールを GKE に自動作成させるかどうか(`roles/compute.securityAdmin` を与えるか)を判断し、N9 の方針(旧式ルールを使わない)と矛盾しない形にする。
- [ ] N2-R4 Dataflow で必要な権限は、最初に最小の権限で起動し、エラーメッセージから不足分を特定する手順で決める。特定した経緯を docs/network/service-agents.md に残す(試したこと、エラー文、足した権限)。
- [ ] N2-R5 全サブネットで Private Google Access を有効にする(N4 / N6 の閉域到達の前提)。
- [ ] N2-R6 VPC の routing_mode は GLOBAL にし、大阪のサブネットも同じ Cloud Router 経由の動的経路を使えるようにする。
- [ ] N2-R7 サブネットの self_link とセカンダリ範囲名を network 層の出力にし、platform 層(GKE)と data 層(Dataflow)は `terraform_remote_state` か同等の手段で受け取る。直書きしない。
- [ ] N2-R8 external プロジェクトに vpc-onprem と vpc-consumer を作る(N3、N7 の土台)。どちらも Shared VPC にしない。vpc-onprem の subnet は Private Google Access を **無効** にする(N4 で VPN 経由になることを確かめるため)。
- [ ] N2-R9 関門1の最小構成として、snet-tyo-gke と snet-tyo-general だけ先に作って GKE か VM からの publish を通してもよい。その場合、残りのサブネットを足しても既存リソースが再作成されないことを plan で確かめる。
- [ ] N2-R10 vpc-host にはプライベートサービスアクセス(`google_service_networking_connection`)を作らない。Cloud SQL は PSC 有効で作り(N8)、VPC ピアリングを1本も作らない(合格条件 ac13)。

### 受け入れ基準

- [ ] `gcloud compute shared-vpc get-host-project <platform>` と `<data-proc>` が net-host を返す。
- [ ] `gcloud compute shared-vpc list-associated-resources <net-host>` が platform と data-proc の2つだけを返す。
- [ ] `gcloud compute networks subnets get-iam-policy snet-tyo-dataflow --region=asia-northeast1 --project=<net-host>` に Dataflow のサービスエージェントとワーカー SA だけが載り、`gcloud projects get-iam-policy <net-host>` のプロジェクト単位には `roles/compute.networkUser` が載っていない。
- [ ] platform の GKE と data-proc の Dataflow(テスト用の小さなジョブ)が、それぞれのサブネットで外部 IP なしに起動する。
- [ ] 関門1: GKE の Pod か net-host 上の VM から publish したメッセージが、Pub/Sub の BigQuery サブスクリプションで raw テーブルに入る(D6 と共通)。

### 証拠

- docs/evidence/N2-shared-vpc-associations.txt: `list-associated-resources` の出力
- docs/evidence/N2-subnet-iam.txt: 主要サブネットの IAM ポリシー
- docs/evidence/N2-service-agents.md: 権限特定の経緯(docs/network/service-agents.md へのリンクでもよい)

### 関連する設計判断

- docs/adr/0202-shared-vpc-subnet-iam.md(任意。サブネット単位にした理由、GKE にファイアウォールを作らせるか)
- docs/adr/0206-network-connectivity-choice.md(必須。09 の設計判断2)

### 注意点

- サービスプロジェクトの紐づけ前に GKE API と Dataflow API を有効化しておかないと、サービスエージェントが存在せず IAM の付与が失敗する。`google_project_service_identity` でエージェントを先に作ると順序の問題を避けやすい。
- GKE は Shared VPC 上でファイアウォールルールを自動作成しようとする。権限を与えない場合はイベントに警告が出るだけで動くが、必要なルール(ヘルスチェック、Webhook 用のポート)を N9 のポリシー側で用意する必要がある。
- Dataflow のワーカーには `--subnetwork=https://www.googleapis.com/compute/v1/projects/<net-host>/regions/asia-northeast1/subnetworks/snet-tyo-dataflow` の完全 URL を渡し、`--no_use_public_ips`(Java は `--usePublicIps=false`)を付ける。
