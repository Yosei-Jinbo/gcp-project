# 第2部 ネットワーク / Private Service Connect

> 出典: gcp-project-all.md 第2部「必須要件」N6、N7

## このセクションのゴール

Shared VPC の中から Google API へ出る経路を PSC エンドポイントで作り、N4 の VIP 方式と並べて違いを説明できるようにする。あわせて、配信 API の内部ロードバランサを PSC のサービスアタッチメントとして公開し、external の利用者 VPC から VPC ピアリングなしで呼べるようにする。関門3(2027-01-06)までに完了させる。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| N6 | PSC(Google API 向け) | 必須 | 2h | 3(2027-01-06) | N2、N5 |
| N7 | PSC(公開サービス) | 必須 | 3h | 3(2027-01-06) | N2、P8(配信 API と Gateway) |

## 前提

- N1 で PSC エンドポイントの IP(例 10.255.255.10)と PSC NAT サブネット(例 10.10.20.0/24)を確保している。
- N2 で PSC NAT サブネット(purpose = PRIVATE_SERVICE_CONNECT)が vpc-host にできている。
- P8 で配信 API が Gateway API の内部アプリケーション LB に載っている(N7)。

---

## N6 PSC(Google API 向け)

- 区分: 必須
- 想定工数: 2h
- 関門: 3(2027-01-06)
- 依存: N2、N5

### 目的

Shared VPC 内のワークロード(GKE、Dataflow、VM)が Google API に到達する経路を、自分の VPC 内の IP を持つ PSC エンドポイントにする。N4 の restricted VIP 方式との違い(IP の持ち主、DNS、対象 API の束、VPC Service Controls との関係)を実物で比べる。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/network/psc_googleapis.tf | PSC エンドポイントと DNS |
| docs/network/vip-vs-psc.md | N4 と N6 を比べた表と試した結果 |

GCP 上に作るリソース:

| リソース | Terraform リソース名 | 設定 |
| --- | --- | --- |
| PSC エンドポイントの内部 IP | google_compute_global_address | `purpose = "PRIVATE_SERVICE_CONNECT"`、`address_type = "INTERNAL"`、`address = "10.255.255.10"`、`network = vpc-host` |
| PSC エンドポイント(転送ルール) | google_compute_global_forwarding_rule | `target = "vpc-sc"`(VPC-SC 対応 API の束)、`load_balancing_scheme = ""`、名前は英小文字と数字の 1〜20 文字(例 `pscapis1`) |
| p.googleapis.com 系の DNS | google_dns_managed_zone、google_dns_record_set | `pscapis1.p.googleapis.com` 系の名前をエンドポイント IP に向ける(Service Directory による自動登録を使う場合は不要) |
| 検証用 VM または Pod | google_compute_instance(snet-tyo-general) | 外部 IP なし |

### 詳細要件

- [ ] N6-R1 vpc-host に Google API 向けの PSC エンドポイントを1つ作る。束は `vpc-sc`(N11 と整合)を基本とし、`all-apis` を選ばない理由を docs/network/vip-vs-psc.md に書く。
- [ ] N6-R2 N5 の googleapis.com ゾーン(VIP 向け)と衝突しないよう、PSC 側は `<サービス>-pscapis1.p.googleapis.com` の名前で使う。
- [ ] N6-R3 Shared VPC 内のワークロードの既定経路を、VIP 方式と PSC 方式のどちらにするかを決める。選択肢は次の3つで、09 の設計判断1の ADR に結論を書く。
  - (a) googleapis.com ゾーンを VIP のまま。PSC は特定のクライアントだけがエンドポイント名で使う。
  - (b) googleapis.com ゾーンの向き先を PSC エンドポイント IP に変える。擬似オンプレにも PSC エンドポイント IP を広告する。
  - (c) VPC ごとにゾーンを分ける(擬似オンプレ用の答えは CoreDNS 側で VIP を返す)。
- [ ] N6-R4 検証用 VM から、PSC エンドポイント経由で Pub/Sub に publish し、Cloud Storage に書き込む。クライアントのエンドポイント上書きを使う(例: `gcloud config set api_endpoint_overrides/pubsub https://pubsub-pscapis1.p.googleapis.com/`)。
- [ ] N6-R5 PSC エンドポイント経由の通信が VPC Flow Logs(N12)と接続テスト(N13)でどう見えるかを、VIP 方式と比べて記録する。
- [ ] N6-R6 比較表に最低限次の行を入れる: IP の持ち主と範囲、DNS の設定場所、使える API の範囲、擬似オンプレからの到達方法(何を BGP で広告するか)、VPC Service Controls との関係、費用(エンドポイント自体の課金の有無)、Terraform での作り方。

### 受け入れ基準

- [ ] `gcloud compute forwarding-rules list --global --project=<net-host> --filter="target~vpc-sc"` に PSC エンドポイントが1件出る。
- [ ] 検証用 VM で `dig +short pubsub-pscapis1.p.googleapis.com` → 10.255.255.10。
- [ ] 検証用 VM で、エンドポイント上書きをした `gcloud pubsub topics publish` と `gcloud storage cp` が成功する。
- [ ] 同じ VM で上書きを外すと、N5 のゾーン経由で 199.36.153.x に向かう(curl の remote_ip で確認)。
- [ ] docs/network/vip-vs-psc.md の比較表が N6-R6 の行をすべて持つ。

### 証拠

- docs/evidence/N6-psc-endpoint.txt: forwarding-rules の出力と dig
- docs/evidence/N6-publish-via-psc.txt: エンドポイント上書きでの publish、curl の remote_ip
- docs/evidence/N6-vip-vs-psc.md: 比較表(docs/network/vip-vs-psc.md へのリンクでもよい)

### 関連する設計判断

- docs/adr/0205-google-api-access-vip-vs-psc.md(必須。09 の設計判断1)

### 注意点

- Google API 向け PSC エンドポイントは global のリソースで、Terraform では `google_compute_global_forwarding_rule` を使う(地域の `google_compute_forwarding_rule` ではない)。
- エンドポイント名には長さと文字の制約がある。`apply` で失敗したら名前を疑う。
- PSC エンドポイントの IP は、そのネットワークのどのサブネットとも重ならない値にする必要がある。

---

## N7 PSC(公開サービス)

- 区分: 必須
- 想定工数: 3h
- 関門: 3(2027-01-06)
- 依存: N2、P8

### 目的

境界の中にある配信 API(D23)を、境界の外の利用者に対して、VPC ピアリングを使わずに公開する。合格条件「利用者の経路」の本体である。利用者側には自分の VPC の IP が1つ見えるだけで、相互のアドレス範囲を知る必要がない。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/platform/psc_service_attachment.tf(または k8s/serving-api/service-attachment.yaml) | 配信 API のサービスアタッチメント |
| infra/external/psc_consumer.tf | 利用者 VPC の PSC エンドポイントと利用者 VM |
| docs/network/psc-publish.md | 方式の選択(下記 N7-R2)と、誰がどのプロジェクトに何を作るかの表 |

GCP 上に作るリソース:

| リソース | Terraform リソース名(または GKE の CRD) | プロジェクト |
| --- | --- | --- |
| PSC NAT サブネット(N2 で作成済み) | google_compute_subnetwork(purpose = PRIVATE_SERVICE_CONNECT) | net-host |
| PSC NAT サブネットの利用権限 | google_compute_subnetwork_iam_member | net-host |
| サービスアタッチメント | google_compute_service_attachment、または `networking.gke.io/v1` の ServiceAttachment | platform(転送ルールと同じプロジェクト) |
| 利用者側エンドポイントの内部 IP(172.20.0.100) | google_compute_address(`address_type = "INTERNAL"`、subnetwork = snet-consumer-tyo) | external |
| 利用者側エンドポイント | google_compute_forwarding_rule(`target = サービスアタッチメントの self_link`、`load_balancing_scheme = ""`) | external |
| 利用者 VM(外部 IP なし) | google_compute_instance | external |
| 利用者側の名前(任意) | google_dns_managed_zone(vpc-consumer 向け限定公開)、google_dns_record_set | external |

### 詳細要件

- [ ] N7-R1 サービスアタッチメントは、配信 API の内部アプリケーション LB の転送ルールを対象にし、その転送ルールと同じプロジェクト(platform)に置く。NAT サブネットは net-host の snet-tyo-psc-nat を使う。
- [ ] N7-R2 Gateway API が作る転送ルールは GKE が管理するので、サービスアタッチメントの作り方を次から選び、docs/network/psc-publish.md に理由を書く。
  - (a) GKE の ServiceAttachment カスタムリソースで作る(GitOps(E5)で管理できる)。
  - (b) Terraform のデータソースで転送ルールを引き、`google_compute_service_attachment` を作る(Gateway の作り直しで参照が切れる点に注意)。
  - (c) Gateway に固定の内部 IP(`spec.addresses`)を指定し、転送ルール名を予測可能にしてから Terraform で作る。
- [ ] N7-R3 `connection_preference = "ACCEPT_MANUAL"` にし、`consumer_accept_lists` に external プロジェクトだけを載せる。接続数の上限(`connection_limit`)を決める。
- [ ] N7-R4 `enable_proxy_protocol` を使うかを決める。使わない場合、配信 API から見た送信元が NAT サブネットの IP になることを確かめ、テナント識別をアプリ層(認証)で行う前提を書く。
- [ ] N7-R5 利用者 VPC に PSC エンドポイントを作り、利用者 VM からそのエンドポイント IP で配信 API を呼ぶ。名前で呼ぶ場合は vpc-consumer 向けの限定公開ゾーンを作る。
- [ ] N7-R6 N9 のファイアウォールで、NAT サブネット(10.10.20.0/24)から ILB のプロキシ専用サブネット経由のバックエンドへの通信だけを許可する。利用者側では利用者 VM からエンドポイント IP への 80/443 を許可する。
- [ ] N7-R7 VPC ピアリングを使わない。`gcloud compute networks peerings list` を全プロジェクトで実行し、0件であることを確認する。Cloud SQL を PSC 有効で作り(N8)、Datastream もピアリング型のプライベート接続を使わないので、Google 管理のピアリング(servicenetworking、Datastream)も含めて0件になる。

### 受け入れ基準

- [ ] `gcloud compute service-attachments describe <name> --region=asia-northeast1 --project=<platform> --format="value(connectedEndpoints)"` に external のエンドポイントが `ACCEPTED` で載る。
- [ ] `gcloud compute forwarding-rules describe <consumer-endpoint> --region=asia-northeast1 --project=<external> --format="value(pscConnectionStatus)"` が `ACCEPTED`。
- [ ] 利用者 VM で `curl -sS http://172.20.0.100/healthz`(または名前)が配信 API の応答を返す。
- [ ] 全プロジェクトで `gcloud compute networks peerings list --project=<p>` が0件。
- [ ] external 以外のプロジェクトからエンドポイントを作ると接続が `PENDING` か `REJECTED` になる(受け入れリストが効いている)。

### 証拠

- docs/evidence/N7-service-attachment.txt: describe の出力(connectedEndpoints)
- docs/evidence/N7-consumer-curl.txt: 利用者 VM からの curl
- docs/evidence/N7-no-peering.txt: 全プロジェクトのピアリング一覧(0件)

### 関連する設計判断

- docs/adr/0206-network-connectivity-choice.md(必須。09 の設計判断2)

### 注意点

- PSC のトラフィックは API 呼び出しではないので、VPC Service Controls の境界の対象外である。境界外の利用者に配信 API を見せても持ち出し防止(N11)とは矛盾しないことを ADR で説明できるようにする。
- NAT サブネットはサービスアタッチメントと同じリージョンに必要。大阪の副系(D34)で公開する場合は大阪にも作る。
- 内部アプリケーション LB をサービスアタッチメントの対象にするには、LB の種類(リージョン内部アプリケーション LB)が PSC の公開に対応していることを確認する。
