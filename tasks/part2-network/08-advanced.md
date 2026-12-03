# 第2部 ネットワーク / 発展

> 出典: gcp-project-all.md 第2部「発展」N14〜N17

## このセクションのゴール

必須要件の上に、接続の集約(NCC)、アドレス重複の解消(Private NAT)、MTU の検証、管理画面だけの外部公開を足す。どれも任意である。必須要件が関門3(2027-01-06)で動いていることを確かめてから、余った時間で取り組む。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| N14 | Network Connectivity Center | 発展 | 4h | なし(任意) | N3、N7 |
| N15 | アドレス重複 | 発展 | 3h | なし(任意) | N14(Private NAT が NCC を前提とするため) |
| N16 | MTU | 発展 | 2h | なし(任意) | N3 |
| N17 | 外部公開 | 発展 | 4h | なし(任意) | P8、N9 |

## 前提

- 必須要件 N1〜N13 が動いている。
- 発展に取り組む時間は、課題書の時間配分(第2部 35h)の外である。取り組んだ場合も、合格条件の判定には使わない。

---

## N14 Network Connectivity Center

- 区分: 発展
- 想定工数: 4h
- 関門: なし(任意)
- 依存: N3、N7

### 目的

拠点や VPC が増えたときに、VPN と VPC の接続を1つのハブで管理する構成を体験する。N3 の HA VPN と vpc-consumer を NCC のスポークに載せ替え、Shared VPC / PSC との使い分け(09 の設計判断2)の材料にする。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/network/ncc.tf | ハブとスポーク |
| docs/network/ncc-migration.md | 載せ替えの手順と、前後の経路表の比較 |

GCP 上に作るリソース:

| リソース | Terraform リソース名 |
| --- | --- |
| NCC ハブ(net-host) | google_network_connectivity_hub |
| VPC スポーク(vpc-host、vpc-consumer) | google_network_connectivity_spoke(`linked_vpc_network`) |
| ハイブリッドスポーク(HA VPN トンネル) | google_network_connectivity_spoke(`linked_vpn_tunnels`、`site_to_site_data_transfer` の要否を判断) |

### 詳細要件

- [ ] N14-R1 ハブを作り、vpc-host と vpc-consumer を VPC スポーク、N3 の HA VPN トンネルをハイブリッドスポークにする。
- [ ] N14-R2 VPC スポークで交換するサブネット範囲を、除外設定(`exclude_export_ranges`)で絞る。GKE の Pod 範囲などを vpc-consumer に見せない。
- [ ] N14-R3 載せ替えの前後で、`gcloud compute routes list` と Cloud Router の学習経路を比べ、どの経路が NCC 経由に変わったかを記録する。
- [ ] N14-R4 vpc-consumer を VPC スポークにすると、N7 の PSC と別の経路で配信 API に届きうる。合格条件(利用者の経路は PSC だけ)と矛盾しないよう、検証後に元に戻すか、除外設定で配信 API の範囲を見せないかを決める。

### 受け入れ基準

- [ ] `gcloud network-connectivity hubs describe <hub>` と `spokes list` で、3つのスポークが `ACTIVE`。
- [ ] 載せ替え後も N13 の ct-n3 が `REACHABLE`。
- [ ] 合格条件「利用者の経路」(PSC 経由だけ)が崩れていないことを再確認する。

### 証拠

- docs/evidence/N14-ncc-spokes.txt
- docs/evidence/N14-routes-before-after.txt

### 関連する設計判断

- docs/adr/0206-network-connectivity-choice.md(09 の設計判断2 に結果を追記)

### 注意点

- NCC のスポークは時間とデータ量で課金される。検証が終わったら破棄する。
- NCC の VPC スポークはピアリングではないが、ac13 の判定に影響しないことを `peerings list` で確認する。

---

## N15 アドレス重複

- 区分: 発展
- 想定工数: 3h
- 関門: なし(任意)
- 依存: N14

### 目的

合併や外部接続でよく起きる「相手と範囲が重なっている」状況を再現し、Private NAT(ハイブリッド NAT / NCC 間 NAT)で通信を成立させる。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/external/overlap.tf | 擬似オンプレに足す重複サブネット |
| infra/network/private_nat.tf | Private NAT の設定 |
| docs/network/overlap.md | 重なり方、NAT の向き、変換後の範囲 |

GCP 上に作るリソース:

| リソース | Terraform リソース名 | 設定 |
| --- | --- | --- |
| 擬似オンプレの重複サブネット(例 10.20.0.0/24、GKE の Pod 範囲と重なる) | google_compute_subnetwork | |
| Private NAT 用のサブネット(purpose = PRIVATE_NAT) | google_compute_subnetwork | |
| Private NAT | google_compute_router_nat(`type = "PRIVATE"`、`rules` で宛先条件を指定) | |

### 詳細要件

- [ ] N15-R1 N1 の計画書に重複サブネットを「意図的な重複」として追記する。
- [ ] N15-R2 重複サブネットの VM から、vpc-host の検証用 VM(または配信 API)へ通信を成立させる。どちら向きの NAT が要るか(送信元変換をどこで行うか)を図にする。
- [ ] N15-R3 Private NAT が対応する接続形態(NCC スポーク間、ハイブリッド接続)を確認し、N14 の構成で動かす。
- [ ] N15-R4 重複サブネットの VM から本物の Pod 範囲の IP に向けた通信が、Pod ではなく擬似オンプレ内に届く(または届かない)ことを確かめ、NAT なしで何が起きるかを記録する。

### 受け入れ基準

- [ ] 重複サブネットの VM から vpc-host の検証用 VM への通信が成功し、受信側で見える送信元 IP が Private NAT の範囲である。
- [ ] Private NAT のログに変換が記録される。

### 証拠

- docs/evidence/N15-private-nat.txt
- docs/evidence/N15-overlap-diagram.md

### 関連する設計判断

- docs/adr/0201-address-plan.md(重複が起きたときの方針を追記)

### 注意点

- 重複サブネットを足すと N3 の BGP 広告と衝突しうる。擬似オンプレ側の広告範囲(192.168.0.0/20)に重複範囲を含めない。

---

## N16 MTU

- 区分: 発展
- 想定工数: 2h
- 関門: なし(任意)
- 依存: N3

### 目的

VPC 内でジャンボフレーム(MTU 8896)を使ったとき、MTU の小さい VPN を越える経路で何が起きるか(断片化、PMTUD、TCP MSS)を確かめる。データ転送の大きい経路(S5 の Parquet、Dataflow)の設計に反映する。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/network/vpc.tf | `mtu` の設定(検証用の別 VPC でもよい) |
| docs/network/mtu.md | 試験の手順、結果、設計への反映 |

GCP 上に作るリソース:

| リソース | Terraform リソース名 | 設定 |
| --- | --- | --- |
| VPC の MTU | google_compute_network | `mtu = 8896`(検証用)。本番の vpc-host を変える場合は再作成が要るか確認する |

### 詳細要件

- [ ] N16-R1 MTU 8896 の VPC と、MTU 1460(既定)の VPC で、同じ VM 間の `ping -M do -s <サイズ>` と `iperf3` を比べる。
- [ ] N16-R2 VPN を越える経路(擬似オンプレ ⇄ vpc-host)で、HA VPN の MTU(実効 1460 未満)を超えるパケットがどう扱われるかを確かめる(ICMP の「断片化が必要」が返るか、黙って落ちるか)。
- [ ] N16-R3 TCP の MSS が調整されるか、大きな HTTP 応答(配信 API の大きなレスポンス、GCS への大きな書き込み)で詰まらないかを確かめる。
- [ ] N16-R4 結果をもとに、vpc-host の MTU を変えるか、変えない場合の理由を docs/network/mtu.md に書く。

### 受け入れ基準

- [ ] `ping -M do -s 8868` が VPC 内では通り、VPN 越えでは失敗する記録がある。
- [ ] VPN 越えの大きな TCP 転送が成功するか、失敗する場合の原因と対策が記録されている。

### 証拠

- docs/evidence/N16-mtu-tests.txt

### 関連する設計判断

- docs/adr/0201-address-plan.md または docs/adr/0203-ha-vpn-bgp-advertisement.md に追記

### 注意点

- VPC の MTU を後から変えると、既存の VM は再起動するまで古い MTU のままになる。検証は専用の VPC で行うのが安全。

---

## N17 外部公開

- 区分: 発展
- 想定工数: 4h
- 関門: なし(任意)
- 依存: P8、N9

### 目的

配信 API の管理画面(例 `/admin`)だけを、インターネットから Identity-Aware Proxy の認証つきで公開する。データの API 本体は公開しない。境界(N11)と外部公開の関係を説明できるようにする。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/platform/external_lb.tf または k8s/serving-api/gateway-external.yaml | グローバル外部アプリケーション LB(Gateway API の `gke-l7-global-external-managed` でもよい) |
| infra/platform/cloud_armor.tf | Cloud Armor のセキュリティポリシー |
| infra/platform/iap.tf | IAP の設定とアクセス権 |
| docs/network/external-exposure.md | 公開範囲、経路、境界との関係 |

GCP 上に作るリソース:

| リソース | Terraform リソース名(または GKE の CRD) |
| --- | --- |
| 外部 IP(グローバル) | google_compute_global_address |
| マネージド証明書 | google_compute_managed_ssl_certificate または Certificate Manager(google_certificate_manager_certificate) |
| Cloud Armor ポリシー | google_compute_security_policy |
| IAP の有効化とアクセス権 | GKE の `GCPBackendPolicy`(iap)、google_iap_web_backend_service_iam_member |
| URL マップ / HTTPRoute で `/admin` だけを公開 | Gateway API の HTTPRoute |

### 詳細要件

- [ ] N17-R1 外部公開するのは管理画面のパスだけにする。HTTPRoute のパス一致で `/admin` 以外は外部 LB に載せない。
- [ ] N17-R2 IAP で認証し、アクセスできる人を自分(と特定のグループ)に限る。IAP の OAuth 同意画面の設定も Terraform で行えるかを確かめる。
- [ ] N17-R3 Cloud Armor で、送信元の国制限か IP 許可リスト、レート制限、事前構成の WAF ルール(SQLi / XSS)を1つ以上入れる。
- [ ] N17-R4 外部 LB からバックエンドへのヘルスチェックとプロキシの通信を N9 のポリシーで許可する(グローバル外部 LB の送信元範囲)。
- [ ] N17-R5 外部 IP を持つのは LB だけで、VM / GKE ノードに外部 IP が付かないことを Cloud Asset Inventory で再確認する(合格条件「禁止の強制」との整合)。
- [ ] N17-R6 管理画面がデータ(BigQuery、Bigtable)を返す場合、それが境界の外への持ち出しに当たるか(API ではなくアプリ経由のため境界では止まらない)を docs/network/external-exposure.md に書き、返す内容を制限する。

### 受け入れ基準

- [ ] 未認証で `curl -I https://<domain>/admin` → IAP のログイン画面へのリダイレクト(302)。
- [ ] 認証済みのブラウザで管理画面が表示される。
- [ ] `curl -I https://<domain>/v1/flows` などデータ API のパスは 404。
- [ ] Cloud Armor のログに、拒否ルールに当たったリクエストが記録される。

### 証拠

- docs/evidence/N17-iap-redirect.txt
- docs/evidence/N17-armor-log.txt
- docs/evidence/N17-admin-screen.png

### 関連する設計判断

- docs/adr/0213-external-exposure.md(任意)

### 注意点

- グローバル外部 LB と Cloud Armor は存在するだけで課金される。毎日の破棄対象に入れる。
- 独自ドメインの DNS(公開ゾーン)と証明書の発行には時間がかかる。証明書の検証待ちを見込んで作業日を決める。
