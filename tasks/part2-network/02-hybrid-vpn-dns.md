# 第2部 ネットワーク / 擬似オンプレ接続と DNS

> 出典: gcp-project-all.md 第2部「必須要件」N3、N4、N5

## このセクションのゴール

external の擬似オンプレ VPC と net-host の VPC を、可用性 99.99% の HA VPN と BGP でつなぐ。擬似オンプレの VM(外部 IP なし)は、インターネットを通らず restricted VIP 経由で Pub/Sub と Cloud Storage に届き、名前解決は擬似オンプレの DNS サーバと Cloud DNS の間で双方向に成立する。関門2(2026-12-23)で S1 を VPN 経由で流す前提になる。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| N3 | 擬似オンプレ接続 | 必須 | 4h | 2(2026-12-23) | N1、N2 |
| N4 | Google API への閉域到達 | 必須 | 2h | 2(2026-12-23) | N3、N5 |
| N5 | DNS | 必須 | 3h | 2(2026-12-23) | N3 |

## 前提

- N1 の IP 計画書に、BGP リンク範囲(169.254.0.0/30、169.254.0.4/30)、ASN(64512 / 64513)、restricted VIP、DNS 転送元範囲が載っている。
- N2 で vpc-host と vpc-onprem(Private Google Access 無効)ができている。
- HA VPN はトンネル1本ごとに時間課金なので、ネットワークの作業日だけ作り、終わったら破棄する(00-common/04-cost-management.md)。

---

## N3 擬似オンプレ接続

- 区分: 必須
- 想定工数: 4h
- 関門: 2(2026-12-23)
- 依存: N1、N2

### 目的

S1 と S5 の発生源である擬似オンプレから、閉域でデータ基盤に届く唯一の入口を作る。N4、N5、N8 以外の擬似オンプレ発の通信はすべてこのトンネルを通る。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/network/vpn.tf | 両側の HA VPN ゲートウェイ、Cloud Router、トンネル、BGP ピア |
| infra/network/vpn_secrets.tf | 共有鍵の生成(`random_password`)と Secret Manager への保存 |
| infra/modules/ha-vpn-pair/ | GCP 同士の HA VPN を張る自作モジュール(任意。N14 の載せ替えで再利用) |

GCP 上に作るリソース:

| リソース | Terraform リソース名 | 個数 |
| --- | --- | --- |
| HA VPN ゲートウェイ(net-host 側、external 側) | google_compute_ha_vpn_gateway | 2 |
| Cloud Router(ASN 64512 / 64513) | google_compute_router | 2 |
| VPN トンネル(各側 interface 0 / 1) | google_compute_vpn_tunnel | 4(各側2本) |
| Cloud Router インターフェース | google_compute_router_interface | 4 |
| BGP ピア | google_compute_router_peer | 4 |
| 共有鍵の保管 | google_secret_manager_secret、google_secret_manager_secret_version | 2 |

### 詳細要件

- [ ] N3-R1 両側に HA VPN ゲートウェイを置き、トンネルを interface 0 同士、interface 1 同士で張る。GCP 同士の HA VPN の 99.99% 構成の条件(両インターフェースにトンネルがあり、両方 BGP が確立している)を満たす。
- [ ] N3-R2 Cloud Router の ASN は計画書どおりにし、BGP セッションのリンクローカルアドレスも計画書から取る。
- [ ] N3-R3 net-host 側の Cloud Router は `advertise_mode = "CUSTOM"` にし、`advertised_ip_ranges` に次の範囲だけを載せる。
  - restricted VIP 199.36.153.4/30(N4)
  - DNS 受信転送先のあるサブネット snet-tyo-general(N5)
  - 擬似オンプレから到達させるサブネット(Datastream 用プロキシ等が必要な場合のみ)
  - 擬似オンプレに見せない範囲(GKE の Pod / Service、Dataflow、プロキシ専用、PSC NAT)は載せない。
- [ ] N3-R4 external 側の Cloud Router も CUSTOM にし、擬似オンプレの集約範囲 192.168.0.0/20 だけを広告する。
- [ ] N3-R5 Cloud DNS の転送クエリが擬似オンプレに届き、応答が戻るように、net-host 側から 35.199.192.0/19 も広告する(N5-R5 と同じ範囲。ここで広告設定を書く)。
- [ ] N3-R6 共有鍵は Terraform の `random_password` で作り、Secret Manager に保存する。tfvars やリポジトリに平文で置かない。Terraform の状態に残ることを認識し、状態バケットのアクセス制御(P2)で守る。
- [ ] N3-R7 トンネルを1本ずつ落としても通信が続くことを確かめる(トンネルの一時削除か、片側の BGP ピアの `enable = false`)。
- [ ] N3-R8 Cloud Router のログ(BGP の状態変化)を有効にし、P10 の監視に「BGP セッション断」のアラートを1つ足す。

### 受け入れ基準

- [ ] `gcloud compute vpn-tunnels describe <tunnel> --region=asia-northeast1 --project=<net-host> --format="value(status,detailedStatus)"` が4本とも `ESTABLISHED` / `Tunnel is up and running.`
- [ ] `gcloud compute routers get-status rtr-host-tyo --region=asia-northeast1 --project=<net-host> --format=json` で、`bgpPeerStatus[].status` が2つとも `UP`、`bestRoutes` に 192.168.0.0/20 が載っている。
- [ ] `gcloud compute routers get-status rtr-onprem-tyo --project=<external> ...` の `bestRoutes` に、199.36.153.4/30 と snet-tyo-general と 35.199.192.0/19 だけが載り、GKE の Pod 範囲などが載っていない。
- [ ] 擬似オンプレの VM から `ping 10.10.8.x`(snet-tyo-general の検証用 VM)が通る(N9 で ICMP を許可した範囲で)。
- [ ] トンネル1本を落とした状態で上記の疎通が続く。
- [ ] `gcloud compute vpn-gateways get-status` で、可用性の条件を満たしていることを確認する。

### 証拠

- docs/evidence/N3-vpn-tunnels.txt: 4本のトンネルの describe 出力
- docs/evidence/N3-bgp-routes.txt: 両側の `routers get-status` の出力(広告と学習経路)
- docs/evidence/N3-failover.txt: トンネルを1本落としたときの ping とルートの記録

### 関連する設計判断

- docs/adr/0203-ha-vpn-bgp-advertisement.md(任意。広告範囲を絞った理由)

### 注意点

- GCP 同士の HA VPN では、`google_compute_vpn_tunnel` の `peer_gcp_gateway` に相手の HA VPN ゲートウェイを指定する(`peer_external_gateway` ではない)。
- 擬似オンプレ VM の OS 側には特別な設定は要らない。経路は external の VPC が BGP で学習する。
- VPN を毎日破棄すると共有鍵も作り直しになるが、Terraform で一体管理していれば問題ない。破棄の順序で BGP ピアが残らないことを確認する。

---

## N4 Google API への閉域到達

- 区分: 必須
- 想定工数: 2h
- 関門: 2(2026-12-23)
- 依存: N3、N5

### 目的

擬似オンプレの生成器が S1 を Pub/Sub に、S5 の Parquet を Cloud Storage に送るとき、インターネットではなく VPN を通らせる。restricted VIP を使うので、宛先は VPC Service Controls(N11)が守るサービスに限られる。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/network/google_apis.tf | restricted VIP への経路、DNS ゾーン(N5 と共有) |
| infra/network/vpn.tf | VIP の広告(N3-R3 に含める) |

GCP 上に作るリソース:

| リソース | Terraform リソース名 |
| --- | --- |
| vpc-host の 199.36.153.4/30 → default-internet-gateway の静的経路 | google_compute_route |
| net-host 側 Cloud Router の VIP 広告 | google_compute_router(`bgp.advertised_ip_ranges`) |
| 擬似オンプレ VM(外部 IP なし、生成器を常駐) | google_compute_instance |
| 擬似オンプレ VM の専用 SA と Pub/Sub publisher / GCS objectCreator 権限 | google_service_account、google_pubsub_topic_iam_member、google_storage_bucket_iam_member |

### 詳細要件

- [ ] N4-R1 vpc-host に、宛先 199.36.153.4/30、ネクストホップ default-internet-gateway の静的経路を作る。VPN 経由で届いた VIP 宛てのパケットは、この経路で Google API に渡る。
- [ ] N4-R2 net-host 側 Cloud Router から 199.36.153.4/30 を BGP で広告する(N3-R3)。
- [ ] N4-R3 vpc-onprem のサブネットは Private Google Access を無効のまま、Cloud NAT も付けない。これで VPN 以外の経路で Google API に届かないことを保証する。
- [ ] N4-R4 擬似オンプレ VM は外部 IP なし、OS Login で接続し(P4)、IAP TCP 転送で SSH する。
- [ ] N4-R5 擬似オンプレ VM のサービスアカウントは生成器専用にし、S1 のトピックへの publish と S5 のバケットへの書き込みだけを与える。鍵は作らず、VM のメタデータサーバから認証する。
- [ ] N4-R6 名前解決は N5 で googleapis.com を VIP に向けた結果を使う。VM の hosts ファイルで解決させる方法は使わない。

### 受け入れ基準

- [ ] 擬似オンプレ VM で `dig +short pubsub.googleapis.com` と `dig +short storage.googleapis.com` が 199.36.153.4〜7 のどれかを返す。
- [ ] `curl -sS -o /dev/null -w "%{http_code} %{remote_ip}\n" https://pubsub.googleapis.com/` の `remote_ip` が 199.36.153.x。
- [ ] `gcloud pubsub topics publish s1-flow --message=test --project=<data-proc>` が成功する(N11 強制後も成功する)。
- [ ] `gcloud storage cp sample.parquet gs://<s5-bucket>/` が成功する。
- [ ] `traceroute -T -p 443 199.36.153.4` の経路に VPN の先(169.254.x.x か net-host 側)が現れ、インターネット上のホップが現れない。
- [ ] 制限外サービスへの到達が失敗する: `curl https://www.googleapis.com/...`(restricted VIP で提供されない API)を試すとエラーになることを記録する。

### 証拠

- docs/evidence/N4-dig-vip.txt: dig の出力
- docs/evidence/N4-publish-via-vpn.txt: publish と cp の成功、curl の remote_ip
- docs/evidence/N4-connectivity-test.txt: N13 の接続テスト結果(N13 で作成)

### 関連する設計判断

- docs/adr/0205-google-api-access-vip-vs-psc.md(必須。09 の設計判断1)

### 注意点

- restricted VIP は VPC Service Controls が対応するサービスだけを提供する。生成器が使うライブラリが別の API(認証のための oauth2 など)に触れる場合も restricted VIP で解決されるかを確認する。`oauth2.googleapis.com` は対応しているが、ライブラリが古いエンドポイント名を使うと失敗することがある。
- vpc-onprem 側の VM がメタデータサーバ(169.254.169.254)からトークンを取るのは VPC 外の経路なので問題ない。

---

## N5 DNS

- 区分: 必須
- 想定工数: 3h
- 関門: 2(2026-12-23)
- 依存: N3

### 目的

擬似オンプレから GCP 側の名前(googleapis.com を VIP に向けた答え、配信 API の内部名)を引けるようにし、GCP 側から擬似オンプレのゾーンの名前を引けるようにする。合格条件「名前解決」の本体である。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/network/dns.tf | 限定公開ゾーン、転送ゾーン、受信サーバーポリシー |
| infra/external/dns_server.tf | 擬似オンプレの DNS サーバ VM(CoreDNS か BIND) |
| infra/external/files/Corefile(または named.conf) | 擬似オンプレ DNS の設定 |
| docs/network/dns-flow.md | 双方向の名前解決の流れ図(誰が誰に問い合わせるか) |

GCP 上に作るリソース:

| リソース | Terraform リソース名 | 設定 |
| --- | --- | --- |
| googleapis.com 限定公開ゾーン(vpc-host に公開) | google_dns_managed_zone(visibility = private) | |
| restricted.googleapis.com の A レコード(199.36.153.4〜7) | google_dns_record_set | |
| *.googleapis.com の CNAME → restricted.googleapis.com. | google_dns_record_set | |
| GCP 内部名のゾーン(例 gcp.internal、配信 API の ILB を api.gcp.internal に) | google_dns_managed_zone、google_dns_record_set | |
| 擬似オンプレゾーン(例 onprem.internal)への転送ゾーン | google_dns_managed_zone(`forwarding_config`、`forwarding_path = "private"`、宛先 192.168.1.10) | |
| 受信サーバーポリシー | google_dns_policy(`enable_inbound_forwarding = true`、vpc-host に適用) | |
| 擬似オンプレ DNS サーバ VM(192.168.1.10 固定) | google_compute_address(INTERNAL)、google_compute_instance | |
| vpc-onprem の DNS サーバーポリシー(代替ネームサーバ = 192.168.1.10、任意) | google_dns_policy(`alternative_name_server_config`) | |

### 詳細要件

- [ ] N5-R1 googleapis.com の限定公開ゾーンを vpc-host に作り、restricted.googleapis.com の A レコードと *.googleapis.com の CNAME を置く。
- [ ] N5-R2 vpc-host に受信サーバーポリシーを適用し、snet-tyo-general に割り当てられた受信転送先 IP を確認する(`gcloud compute addresses list --filter="purpose=DNS_RESOLVER"`)。
- [ ] N5-R3 擬似オンプレに CoreDNS か BIND を立て、次を設定する。
  - onprem.internal を自分で権威として持つ(擬似オンプレの VM 名を登録)。
  - googleapis.com と gcp.internal を N5-R2 の受信転送先 IP に転送する。
  - それ以外は 169.254.169.254(external VPC のメタデータ DNS)に転送する。
- [ ] N5-R4 擬似オンプレの VM が CoreDNS を使うようにする。方法は (a) vpc-onprem に代替ネームサーバのサーバーポリシーを付ける、(b) VM の resolv.conf(systemd-resolved)を設定する、のどちらかを選び理由を書く。
- [ ] N5-R5 GCP 側に onprem.internal の転送ゾーンを作り、`forwarding_path = "private"` で 192.168.1.10 に転送する。Cloud DNS の転送クエリの送信元 35.199.192.0/19 を擬似オンプレへ広告し(N3-R5)、擬似オンプレ側のファイアウォールで 35.199.192.0/19 から UDP/TCP 53 を許可する。
- [ ] N5-R6 受信転送先への問い合わせが VPN を通るよう、snet-tyo-general を広告範囲に入れる(N3-R3)。net-host 側のファイアウォールで、192.168.0.0/20 から受信転送先への UDP/TCP 53 を許可する(N9)。
- [ ] N5-R7 DNS サーバ VM の設定ファイルは Terraform の `metadata_startup_script` かイメージで配り、手作業で置かない(X10 の再構築に耐える)。
- [ ] N5-R8 全ゾーンのクエリログを有効にするかを費用から判断する(最低限、転送ゾーンのデバッグ期間だけ有効にする)。

### 受け入れ基準

- [ ] 擬似オンプレ VM で `dig +short pubsub.googleapis.com` → 199.36.153.4〜7。
- [ ] 擬似オンプレ VM で `dig +short api.gcp.internal` → 配信 API の ILB の IP。
- [ ] net-host 上の検証用 VM(または GKE の Pod)で `dig +short gen01.onprem.internal` → 192.168.1.x。
- [ ] 擬似オンプレ VM で `dig @<受信転送先IP> pubsub.googleapis.com` が直接答えを返す(受信ポリシー単体の確認)。
- [ ] CoreDNS のログに、GCP 側(35.199.192.0/19)からの onprem.internal の問い合わせが記録される。

### 証拠

- docs/evidence/N5-dig-onprem-to-gcp.txt: 擬似オンプレからの dig 2件
- docs/evidence/N5-dig-gcp-to-onprem.txt: GCP 側からの dig と CoreDNS のログ抜粋
- docs/evidence/N5-dns-flow.md: 名前解決の流れ図(docs/network/dns-flow.md へのリンクでもよい)

### 関連する設計判断

- docs/adr/0204-hybrid-dns.md(任意。CoreDNS / BIND の選択、N5-R4 の方式)

### 注意点

- 35.199.192.0/19 を広告し忘れると、GCP 側からの転送クエリの応答が擬似オンプレから戻らず、タイムアウトするだけで原因が見えにくい。最初に確かめる。
- vpc-onprem に代替ネームサーバのポリシーを付けると、CoreDNS VM 自身の上流解決(169.254.169.254)も影響を受けうる。CoreDNS VM の上流設定を明示する。
- googleapis.com の限定公開ゾーンは vpc-host 全体に効く。N6 で PSC エンドポイントを試すときに、このゾーンと衝突しない名前(`*.p.googleapis.com`)を使う。
