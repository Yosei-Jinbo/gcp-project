# 第2部 ネットワーク / ファイアウォールと送信経路

> 出典: gcp-project-all.md 第2部「必須要件」N9、N10

## このセクションのゴール

全ファイアウォールを「フォルダ階層のポリシー(共通)」と「ネットワークファイアウォールポリシー + セキュアタグ(ワークロード別)」の2段で書き、旧式の VPC ファイアウォールルールを0件にする。インターネットへ出る通信は Cloud NAT を通るものだけにし、NAT を使えるワークロードを明示的に限定する。全ルールと NAT のログは S4 として分析基盤に流れる。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| N9 | ファイアウォール | 必須 | 3h | 2(2026-12-23) | N1、N2、P1 |
| N10 | 送信経路 | 必須 | 1.5h | 2(2026-12-23) | N2、N9 |

## 前提

- P1 でフォルダ(platform、data、devtools、external)ができている。net-host は platform フォルダにある。
- N1 の計画書で、ワークロードごとのサブネットと送信元範囲が決まっている。
- Google が使う既知の送信元範囲を把握しておく: ヘルスチェック 35.191.0.0/16、130.211.0.0/22。IAP TCP 転送 35.235.240.0/20。Cloud DNS の転送 35.199.192.0/19。

---

## N9 ファイアウォール

- 区分: 必須
- 想定工数: 3h
- 関門: 2(2026-12-23)
- 依存: N1、N2、P1

### 目的

ルールの置き場所を責任ごとに分ける。組織やフォルダの管理者が決める「どのワークロードでも守る共通ルール」を階層ポリシーに、各ワークロードの通信を net-host のネットワークポリシーに書く。対象の指定は IP やネットワークタグではなく、IAM で付け外しを管理できるセキュアタグとサービスアカウントで行う。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/bootstrap/firewall_hierarchical.tf(または infra/network/) | フォルダ階層のファイアウォールポリシー |
| infra/network/firewall_network_policy.tf | net-host と external のネットワークファイアウォールポリシー |
| infra/network/secure_tags.tf | セキュアタグのキーと値、利用権限 |
| docs/network/firewall-matrix.md | 送信元 × 宛先 × ポートの通信表(ルールの出典) |

GCP 上に作るリソース:

| リソース | Terraform リソース名 |
| --- | --- |
| 階層ファイアウォールポリシー(platform フォルダ、data フォルダ、external フォルダ用) | google_compute_firewall_policy |
| 階層ポリシーのルール | google_compute_firewall_policy_rule |
| 階層ポリシーとフォルダの関連付け | google_compute_firewall_policy_association |
| ネットワークファイアウォールポリシー(vpc-host 用、vpc-onprem 用、vpc-consumer 用) | google_compute_network_firewall_policy |
| ネットワークポリシーのルール | google_compute_network_firewall_policy_rule |
| ネットワークポリシーと VPC の関連付け | google_compute_network_firewall_policy_association |
| セキュアタグのキー(`purpose = "GCE_FIREWALL"`、`purpose_data = { network = "<net-host>/vpc-host" }`) | google_tags_tag_key |
| セキュアタグの値(例 `gke-node`、`sql-proxy`、`dns-server`、`generator`、`nat-allowed`) | google_tags_tag_value |
| VM へのタグ付け | google_tags_location_tag_binding |
| タグの利用権限(tagUser をワークロードの管理 SA にだけ) | google_tags_tag_value_iam_member |

### ルールの分担

| 置き場所 | ルールの例 | 動作 |
| --- | --- | --- |
| 階層(platform / data フォルダ) | IAP TCP 転送(35.235.240.0/20)から TCP 22 を許可 | allow |
| 階層 | ヘルスチェック(35.191.0.0/16、130.211.0.0/22)を許可 | allow |
| 階層 | 既知の危険ポート(例 TCP 23、3389)をどこからでも拒否 | deny |
| 階層 | 上記以外は下位に委ねる | goto_next |
| ネットワーク(vpc-host) | GKE ノード ⇄ Pod ⇄ コントロールプレーン、Webhook のポート | allow(セキュアタグ `gke-node`) |
| ネットワーク(vpc-host) | Dataflow ワーカー同士の TCP 12345-12346 | allow(対象サービスアカウント = ワーカー SA) |
| ネットワーク(vpc-host) | 擬似オンプレ 192.168.0.0/20 → DNS 受信転送先 UDP/TCP 53 | allow |
| ネットワーク(vpc-host) | プロキシ専用サブネット → 配信 API のバックエンド | allow |
| ネットワーク(vpc-host) | PSC NAT サブネット → ILB のバックエンド | allow |
| ネットワーク(vpc-host) | Datastream の送信元 → プロキシ VM / Cloud SQL の TCP 5432 | allow(セキュアタグ `sql-proxy`) |
| ネットワーク(vpc-host) | 上り: 上記以外を拒否 | deny(最低優先度) |
| ネットワーク(vpc-host) | 下り: restricted VIP、PSC エンドポイント、VPC 内範囲への 443 等を許可。0.0.0.0/0 は `nat-allowed` タグのみ許可、他は拒否 | allow / deny(N10 と連動) |
| ネットワーク(vpc-onprem) | 35.199.192.0/19 → CoreDNS の UDP/TCP 53 | allow(セキュアタグ `dns-server`) |
| ネットワーク(vpc-onprem) | 生成器 VM → 199.36.153.4/30 の 443 | allow |
| ネットワーク(vpc-consumer) | 利用者 VM → PSC エンドポイント 172.20.0.100 の 80/443 | allow |

### 詳細要件

- [ ] N9-R1 先に docs/network/firewall-matrix.md に通信表(送信元、宛先、プロトコル / ポート、理由、置き場所)を書き、ルールはその表からだけ作る。
- [ ] N9-R2 共通ルールは階層ポリシーに書き、platform、data、external の各フォルダに関連付ける。devtools フォルダの扱い(第5部で使う)も決める。
- [ ] N9-R3 ワークロード別ルールは net-host のネットワークファイアウォールポリシーに書き、vpc-host に関連付ける。external の VPC にもそれぞれネットワークポリシーを作る。
- [ ] N9-R4 対象の指定はセキュアタグか対象サービスアカウントにする。ネットワークタグ(`target_tags` の文字列)は使わない。Dataflow ワーカーのようにセキュアタグを付けにくいものは対象サービスアカウントで指定する。
- [ ] N9-R5 GKE ノードへのセキュアタグは、ノードプールの `resource_manager_tags`(P7)で付ける。
- [ ] N9-R6 セキュアタグの `tagUser` は、そのワークロードを作る Terraform の SA にだけ与える。人には与えない。
- [ ] N9-R7 旧式の VPC ファイアウォールルール(`google_compute_firewall`)を使わない。GKE が自動で作るルールも、N2-R3 の判断で作らせない。
- [ ] N9-R8 全ルールで `enable_logging = true` にする(階層、ネットワークとも)。ログは S4 として D5 の集約シンクに流れる。
- [ ] N9-R9 優先度の採番規則を決める(例: 階層 1000 番台、ネットワーク許可 2000〜8999、ネットワーク拒否 65000 番台)。
- [ ] N9-R10 上りの既定拒否と、下りの 0.0.0.0/0 拒否(`nat-allowed` 以外)を最低優先度で入れる。暗黙の下り許可に頼らない。

### 受け入れ基準

- [ ] 全プロジェクトで `gcloud compute firewall-rules list --project=<p> --format="value(name)"` が0件(GKE の自動作成ルールも含めて0件)。
- [ ] `gcloud compute firewall-policies list --folder=<platform-folder>` と `gcloud compute network-firewall-policies list --project=<net-host> --global` にポリシーが出る。
- [ ] `gcloud compute network-firewall-policies rules list` で、全ルールの `enableLogging` が `true`(jq で false が0件)。
- [ ] 拒否の確認: タグのない検証用 VM から、タグ付きのプロキシ VM の TCP 5432 に接続するとタイムアウトし、ファイアウォールログに `disposition: DENIED` が記録される。
- [ ] 許可の確認: Dataflow ジョブが起動し、ワーカー間通信のエラーが出ない。GKE のヘルスチェックが通る。
- [ ] Network Intelligence Center の「ファイアウォールインサイト」で、使われていないルールと影になっているルールを確認し、結果を記録する。

### 証拠

- docs/evidence/N9-no-vpc-firewall-rules.txt: 全プロジェクトの firewall-rules list(0件)
- docs/evidence/N9-policies.txt: 階層とネットワークのポリシー一覧、ルール一覧(enableLogging 列つき)
- docs/evidence/N9-deny-log.txt: 拒否されたときのファイアウォールログ(BigQuery の S4 から引いたもの)
- docs/evidence/N9-firewall-matrix.md: 通信表(docs/network/firewall-matrix.md へのリンクでもよい)

### 関連する設計判断

- docs/adr/0209-firewall-policy-layering.md(任意。階層とネットワークの分担、セキュアタグを選んだ理由)

### 注意点

- 評価順は「組織の階層ポリシー → フォルダの階層ポリシー → VPC のネットワークポリシー」。階層ポリシーで allow / deny と書くとそこで確定するので、下位に任せたいものは `goto_next` にする。
- セキュアタグは作成した VPC に紐づく(`purpose_data`)。vpc-onprem 用のタグは別のキーとして作る。
- ファイアウォールのログは量が多い。D5 の集約シンクのフィルタで、許可ログを間引くかを費用から決める。

---

## N10 送信経路

- 区分: 必須
- 想定工数: 1.5h
- 関門: 2(2026-12-23)
- 依存: N2、N9

### 目的

外部 IP を持たないワークロードのうち、インターネットへの通信が本当に必要なものだけを Cloud NAT で外に出す。それ以外は NAT を通れないことを、NAT の対象サブネット指定とファイアウォールの両方で保証する。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/network/nat.tf | Cloud Router と Cloud NAT |
| docs/network/egress-inventory.md | 外向き通信が必要なワークロードの洗い出し表 |

GCP 上に作るリソース:

| リソース | Terraform リソース名 | 設定 |
| --- | --- | --- |
| NAT 用 Cloud Router(東京、必要なら大阪) | google_compute_router | VPN 用とは分けてもよい |
| Cloud NAT | google_compute_router_nat | `source_subnetwork_ip_ranges_to_nat = "LIST_OF_SUBNETWORKS"`、対象サブネットを列挙、`log_config { enable = true, filter = "ALL" }`(費用で ERRORS_ONLY も検討) |
| NAT の外部 IP(固定にする場合) | google_compute_address(EXTERNAL) | 自動割り当てと比べて決める |

### 洗い出し表の列

| ワークロード | 宛先(ドメイン / IP) | 目的 | 代替手段 | 判定 |
| --- | --- | --- | --- | --- |
| GKE ノード | コンテナイメージのレジストリ | イメージ取得 | Artifact Registry(リモートリポジトリで Docker Hub をミラー)+ Private Google Access | NAT 不要 |
| Dataflow ワーカー | Python の依存パッケージ | pip install | Flex テンプレート / カスタムコンテナに事前に焼く | NAT 不要 |
| Datastream 用プロキシ VM | OS パッケージ | apt | イメージに事前に焼く | NAT 不要 |
| 擬似オンプレ VM | 生成器のバイナリ | 配布 | external 側の問題(境界外)。必要なら vpc-onprem に別の NAT | 対象外 / 判断 |
| (候補を足す) | | | | |

### 詳細要件

- [ ] N10-R1 docs/network/egress-inventory.md に、vpc-host 上の全ワークロードについて外向き通信の要否を洗い出す。「代替手段」で NAT を不要にできるものは不要にする。
- [ ] N10-R2 Cloud NAT は `LIST_OF_SUBNETWORKS` にし、洗い出しで NAT が必要と判定したサブネットだけを対象にする。必要なものがなければ、NAT は作るが対象を最小(検証用サブネット1つ)にし、課題書の「Cloud NAT を置く」を満たす。
- [ ] N10-R3 NAT の対象サブネット内でも、NAT を使ってよいのはセキュアタグ `nat-allowed` を持つワークロードだけにする。N9 の下りルールで、0.0.0.0/0 宛てを `nat-allowed` 以外は拒否する。
- [ ] N10-R4 NAT のログを有効にする(`filter = ALL` か `ERRORS_ONLY` を費用から決める)。ログは S4 として流れる。
- [ ] N10-R5 NAT の外部 IP を自動割り当てにするか固定にするかを決める(宛先側で許可リストが必要なら固定)。
- [ ] N10-R6 GKE の限定公開クラスタがインターネットのレジストリからイメージを取れないことを前提に、P8 のマニフェストのイメージは Artifact Registry に限定する(E4 のバイナリ認証とも整合する)。

### 受け入れ基準

- [ ] `gcloud compute routers nats describe <nat> --router=<router> --region=asia-northeast1 --project=<net-host> --format=json` で、`sourceSubnetworkIpRangesToNat` が `LIST_OF_SUBNETWORKS`、`logConfig.enable` が `true`。
- [ ] `nat-allowed` タグを持つ検証用 VM から `curl -sS https://example.com` が成功し、NAT のログに記録される。
- [ ] タグのない VM(同じサブネット)から同じ curl がタイムアウトし、ファイアウォールの拒否ログが出る。
- [ ] NAT の対象外サブネットの VM から同じ curl がタイムアウトする。
- [ ] GKE と Dataflow は NAT なしで起動し、イメージと依存を取得できる。

### 証拠

- docs/evidence/N10-nat-config.txt: NAT の describe 出力
- docs/evidence/N10-egress-allowed-denied.txt: 許可と拒否の curl 結果、NAT ログと拒否ログの抜粋
- docs/evidence/N10-egress-inventory.md: 洗い出し表(docs/network/egress-inventory.md へのリンクでもよい)

### 関連する設計判断

- docs/adr/0210-egress-nat.md(任意。NAT 対象の決め方、固定 IP にするか)

### 注意点

- Cloud NAT とロードバランサ、PSC エンドポイントは存在する時間で課金される。毎日の破棄対象に入れる(00-common/04-cost-management.md)。
- NAT のログを `ALL` にすると量が多い。動作確認が済んだら `ERRORS_ONLY` に落とす選択肢も検討する。
