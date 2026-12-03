# 第2部 ネットワーク / Datastream の閉域接続

> 出典: gcp-project-all.md 第2部「必須要件」N8

## このセクションのゴール

Datastream(data-proc)から Cloud SQL for PostgreSQL(platform)へ、パブリック IP も VPC ピアリングも使わずに到達させる。課題書が「第2部で最も詰まりやすい」としている項目なので、構築の前に接続方式の選択肢を比べ、選んだ方式を ADR に残してから作る。関門2(2026-12-23)で S3 の CDC が閉域で流れていることが条件になる。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| N8 | Datastream の閉域接続 | 必須 | 4h(うち調査 1.5h) | 2(2026-12-23) | N1、N2、N9、P5 |

## 前提

- **方針**: Cloud SQL はプライベートサービスアクセス(PSA)ではなく **PSC 有効**(`ip_configuration.psc_config.psc_enabled = true`、`ipv4_enabled = false`)で作る。PSA は servicenetworking との VPC ピアリングを1本作るので、合格条件 ac13「VPC ピアリングは1本も存在しない」に反する。同じ理由で、Datastream もピアリング型のプライベート接続を使わない。
- platform に Cloud SQL for PostgreSQL のインスタンスがあり、パブリック IP が無効である(組織ポリシー `sql.restrictPublicIp` を使う場合はそれも)。
- Cloud SQL に論理レプリケーション用の設定(`cloudsql.logical_decoding = on`)、レプリケーション用ユーザー、パブリケーション、レプリケーションスロットを作る手順は D4 にある。
- N1 の計画書に、Cloud SQL の PSC エンドポイント IP(例 10.10.8.50)と、ネットワークアタッチメント用サブネット(例 snet-tyo-netattach 10.10.21.0/28)が載っている。

---

## N8 Datastream の閉域接続

- 区分: 必須
- 想定工数: 4h
- 関門: 2(2026-12-23)
- 依存: N1、N2、N9、P5

### 目的

S3(ジョブ台帳とテナント台帳)の CDC 経路を閉域にする。D4(CDC)と D11(台帳との結合)の前提であり、合格条件「CDC」と ac13(ピアリング0本)の両方がこの経路の作り方で決まる。

### 調査: 接続方式の比較

構築の前に、次の表を docs/network/datastream-options.md に埋める。「確かめる」の欄は公式ドキュメントと実際の試行で埋める。主軸は A と B で、C〜E は不採用理由を ADR に書くために載せる。

| 方式 | 経路 | VPC ピアリング | 必要な追加リソース | 扱い |
| --- | --- | --- | --- | --- |
| A. Datastream プライベート接続(PSC インターフェース型)+ Cloud SQL の PSC エンドポイントに直結 | Datastream → ネットワークアタッチメント(vpc-host の snet-tyo-netattach)→ vpc-host 内の Cloud SQL 用 PSC エンドポイント(10.10.8.50)→ Cloud SQL | なし | ネットワークアタッチメント、Cloud SQL の PSC 有効化、利用者側 PSC エンドポイント | **主案**。PSC インターフェースから入った通信が同じ VPC 内の PSC エンドポイントに届くかを最初に確かめる |
| B. Datastream プライベート接続(PSC インターフェース型)+ プロキシ VM → Cloud SQL の PSC エンドポイント | Datastream → ネットワークアタッチメント → プロキシ VM(Cloud SQL Auth Proxy か TCP リバースプロキシ)→ PSC エンドポイント → Cloud SQL | なし | A のリソース + プロキシ VM | **A が成立しない場合の代替** |
| C. Datastream プライベート接続(VPC ピアリング型)+ プロキシ VM | Datastream の VPC ⇄(ピアリング)vpc-host → プロキシ VM → Cloud SQL | **Datastream とのピアリングが1本生じる** | ピアリング用 /29、プロキシ VM | **不採用**。ac13 に反する |
| D. Cloud SQL をプライベートサービスアクセス(PSA)で接続 | vpc-host ⇄(servicenetworking のピアリング)Cloud SQL のプロデューサ VPC | **servicenetworking とのピアリングが1本生じる** | PSA 範囲、`google_service_networking_connection` | **不採用**。ピアリングが生じるので ac13 に反する |
| E. IP 許可リスト / 転送 SSH トンネル | パブリック IP 経由 | なし | — | **不採用**。パブリック IP を使う |

確かめる事実と方法:

- [ ] N8-Q1 Datastream のプライベート接続が PSC インターフェース型に対応しているか、asia-northeast1 での提供状況(GA / プレビュー)、Terraform の `google_datastream_private_connection` で `psc_interface_config` を指定できるプロバイダのバージョンを公式ドキュメントとプロバイダの変更履歴で確認する。
- [ ] N8-Q2 ネットワークアタッチメントを Shared VPC のホスト VPC に作れるか、作るプロジェクト(net-host か data-proc か)と、Datastream 側(data-proc)を受け入れリストに入れる方法を確認する。
- [ ] N8-Q3 方式 A が成立するか: PSC インターフェース経由で vpc-host に入った通信が、同じ VPC 内の Cloud SQL 用 PSC エンドポイントに届くかを、ドキュメントの制約一覧と実際の接続(`connection-profiles discover`)で確かめる。成立しなければ B に切り替える。
- [ ] N8-Q4 Cloud SQL の PSC 有効化で必要な設定(`allowed_consumer_projects` に net-host を入れる、利用者側エンドポイントの作り方、DNS 名の扱い)を確認する。
- [ ] N8-Q5 Datastream の接続が VPC Service Controls の境界の中で成立するか(data-proc と platform と net-host が同じ境界にあること)、ドライランの違反ログに何が出るか(N11)。
- [ ] N8-Q6 B を選ぶ場合、プロキシ VM の可用性(停止したときの CDC の再開挙動、レプリケーションスロットへの WAL 蓄積)を確認する。
- [ ] N8-Q7 C と D を選んだ場合に作られるピアリングが `gcloud compute networks peerings list` にどう見えるかを、ドキュメントで確認する(実際には作らない)。不採用理由の根拠として ADR に引用する。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| docs/network/datastream-options.md | 上記の比較表と試行結果 |
| infra/platform/cloudsql.tf | Cloud SQL(PSC 有効、パブリック IP 無効) |
| infra/network/cloudsql_psc_endpoint.tf | vpc-host 内の Cloud SQL 用 PSC エンドポイント、DNS |
| infra/network/datastream_network.tf | ネットワークアタッチメント、ファイアウォール |
| infra/data/datastream_connectivity.tf | Datastream のプライベート接続、接続プロファイル |
| infra/platform/sql_proxy.tf | プロキシ VM(方式 B の場合のみ) |

GCP 上に作るリソース:

| リソース | Terraform リソース名 | 方式 |
| --- | --- | --- |
| Cloud SQL インスタンス(PSC 有効) | google_sql_database_instance(`ip_configuration { ipv4_enabled = false, psc_config { psc_enabled = true, allowed_consumer_projects = [<net-host>] } }`) | A、B |
| Cloud SQL 用 PSC エンドポイントの内部 IP(10.10.8.50) | google_compute_address(`address_type = "INTERNAL"`、subnetwork = snet-tyo-general) | A、B |
| Cloud SQL 用 PSC エンドポイント | google_compute_forwarding_rule(`target = Cloud SQL の psc_service_attachment_link`、`load_balancing_scheme = ""`) | A、B |
| Cloud SQL の内部名(任意) | google_dns_record_set(gcp.internal ゾーンに sql.gcp.internal) | A、B |
| ネットワークアタッチメント | google_compute_network_attachment(subnetwork = snet-tyo-netattach、`connection_preference = "ACCEPT_MANUAL"`、`producer_accept_lists` に Datastream 側) | A、B |
| Datastream プライベート接続 | google_datastream_private_connection(`psc_interface_config { network_attachment = ... }`) | A、B |
| Datastream 接続プロファイル(PostgreSQL) | google_datastream_connection_profile(`private_connectivity { private_connection = ... }`、ホストは PSC エンドポイント IP かプロキシ VM) | A、B |
| プロキシ VM(外部 IP なし、専用 SA、OS Login、Spot にしない) | google_compute_instance、google_service_account | B |
| レプリケーション用パスワード | google_secret_manager_secret、google_secret_manager_secret_version | A、B |
| (作らないもの)PSA 範囲とサービスネットワーキング接続 | google_compute_global_address(purpose = VPC_PEERING)、google_service_networking_connection | 作らない |

### 詳細要件

- [ ] N8-R1 比較表(N8-Q1〜Q7)を埋め、選んだ方式を ADR(docs/adr/0208-datastream-connectivity.md)に書いてから構築する。C と D の不採用理由には「ピアリングが生じ、合格条件 ac13 に反する」を明記する。
- [ ] N8-R2 Cloud SQL は PSC 有効、`ipv4_enabled = false` で作り、承認済みネットワークを空にする。プライベートサービスアクセスは使わない。接続方式は作成後に変えにくいので、最初の作成時からこの設定にする。
- [ ] N8-R3 Cloud SQL の `allowed_consumer_projects` に net-host だけを入れ、vpc-host の snet-tyo-general に利用者側 PSC エンドポイント(10.10.8.50)を作る。
- [ ] N8-R4 ネットワークアタッチメントを vpc-host の専用サブネット(snet-tyo-netattach)に作り、Datastream 側の接続だけを受け入れる。
- [ ] N8-R5 Datastream のプライベート接続は PSC インターフェース型で作る。接続プロファイルは必ずプライベート接続を指定する。IP 許可リスト方式、転送 SSH トンネル方式、ピアリング型は使わない。
- [ ] N8-R6 方式 A で接続できなければ方式 B に切り替える。B のプロキシ VM は、外部 IP なし、OS Login 必須、専用 SA(`roles/cloudsql.client` だけ)とし、起動スクリプトかイメージでプロキシを自動起動する。Cloud SQL Auth Proxy(`--psc` で PSC 経由の接続、IAM 認証と TLS を代行)と、iptables / HAProxy の TCP リバースプロキシ(単純な中継)のどちらにするかを決めて ADR に書く。
- [ ] N8-R7 ファイアウォール(N9)で、ネットワークアタッチメントのサブネット(10.10.21.0/28)から、Cloud SQL 用 PSC エンドポイント(方式 A)またはプロキシ VM(方式 B)の TCP 5432 だけを許可する。
- [ ] N8-R8 レプリケーション用ユーザーのパスワードは Secret Manager に置き、Terraform から接続プロファイルに渡す。Datastream が Secret Manager 参照に対応していればそれを使う。
- [ ] N8-R9 全プロジェクトで `gcloud compute networks peerings list` が0件であることを確認する(Google 管理のピアリングを含む)。
- [ ] N8-R10 N13 の接続テストで、ネットワークアタッチメントのサブネット側から Cloud SQL 用 PSC エンドポイント(またはプロキシ VM)への経路を確認する。
- [ ] N8-R11 方式 B の場合、プロキシ VM が停止したときの挙動(Datastream のストリームが失敗状態になり、再開すると続きから複製されるか)を1回確かめて記録する。

### 受け入れ基準

- [ ] `gcloud sql instances describe <instance> --project=<platform> --format="value(settings.ipConfiguration.pscConfig.pscEnabled,settings.ipConfiguration.ipv4Enabled)"` が `True False`。
- [ ] `gcloud sql instances describe <instance> --project=<platform> --format="value(ipAddresses)"` にパブリック(PRIMARY)型のアドレスがない。
- [ ] `gcloud compute forwarding-rules describe <cloudsql-endpoint> --region=asia-northeast1 --project=<net-host> --format="value(pscConnectionStatus)"` が `ACCEPTED`。
- [ ] `gcloud datastream private-connections describe <name> --location=asia-northeast1 --project=<data-proc> --format="value(state)"` が `CREATED`。
- [ ] `gcloud datastream connection-profiles discover <profile> --location=asia-northeast1 --project=<data-proc> ...` で、Cloud SQL のスキーマ一覧が返る(接続が成立している)。
- [ ] D4 のストリームが `RUNNING` になり、Cloud SQL で `UPDATE` / `DELETE` した行が BigQuery に反映される(D4 と共通の確認)。
- [ ] 全プロジェクトで `gcloud compute networks peerings list --project=<p>` が0件、`gcloud services vpc-peerings list --network=vpc-host --project=<net-host>` も0件。
- [ ] N13 の接続テストが `REACHABLE`。

### 証拠

- docs/evidence/N8-datastream-options.md: 比較表と試行結果(docs/network/datastream-options.md へのリンクでもよい)
- docs/evidence/N8-cloudsql-psc.txt: Cloud SQL の PSC 設定と ipAddresses、PSC エンドポイントの接続状態
- docs/evidence/N8-private-connection.txt: private-connections と connection-profiles の describe / discover 出力
- docs/evidence/N8-no-peering.txt: 全プロジェクトのピアリング一覧(0件)
- docs/evidence/N8-connectivity-test.txt: 接続テストの結果(N13 で作成)

### 関連する設計判断

- docs/adr/0208-datastream-connectivity.md(必須。09 の設計判断4)

### 注意点

- 従来よく紹介される構成(Cloud SQL を PSA でつなぎ、Datastream をピアリング型で接続し、間にプロキシ VM を置く)は、ピアリングが推移しないためにプロキシが必要になる構成である。この課題では ac13 によりピアリング自体を作らないので、この構成は比較表で不採用理由を書くだけにする。
- Cloud SQL を PSC 有効にすると、Cloud SQL Auth Proxy や各言語のコネクタも PSC 経由の接続オプションが必要になる(D4、P8 の再処理ワーカーなど Cloud SQL に触る全クライアント)。
- PSC インターフェース型のプライベート接続が使えない状況(リージョン未提供など)が判明した場合は、すぐに ADR の「見直す条件」に記録し、方式を変える前に ac13 との関係を整理する。
- プロキシ VM は Spot にしない(停止すると WAL がスロットに溜まり続け、Cloud SQL のディスクを圧迫する)。使わない日は Cloud SQL ごと停止する方針(00-common/04-cost-management.md)と整合させ、停止前に Datastream のストリームを一時停止する。
