# GCP(Google Cloud Platform)
## GCPについて


## GKE(Google Kubernetes Engine)について
Kubernetesのマネージド版. コンテナを動かすクラスターのうち, コントロールプレーンはGoogleが, ノード(VM)とワーカ・ワークロードは利用者が管理.

### 構成要素

```
クラスタ
├── コントロールプレーン(Google管理, kubectl の接続先)
└── ノードプール(同じ設定のVMのグループ, 台数は 0〜N)
      └── Node(VM) → Pod(コンテナ) ← Deployment / Service などで管理
```

### モード

- 選択肢: Standard(ノードを自分で管理) / Autopilot(Pod単位の課金).
- 課題での指針: ノードプールを0台にするフラグ運用(`gke_node_count`)を前提にしているので Standard.

### 配置

- 選択肢: ゾーン / リージョン.
- 課題での指針: クラスタ管理料の無料枠がゾーンクラスタ1つ分であることが, platform をゾーンクラスタにする理由になる(04-cost-management.md).

### ネットワーク

- 選択肢: 限定公開ノード.
- 課題での指針: 必須(R3-R2). ノードに外部IPを付けない. 外に出るときは Cloud NAT を使う.

### 認証

- 選択肢: Workload Identity 連携.
- 課題での指針: Pod が KSA→GSA の紐付けでGCP APIを呼ぶ. SA鍵は使わない(R2-R2).

### コスト

- 選択肢: Spot VM, ノード数0.
- 課題での指針: 使う日だけノードを増やす.

### Terraformで書く

```hcl
resource "google_container_cluster" "platform" {
  name     = "gke-platform"
  location = "asia-northeast1-a"          # ゾーンクラスタ
  network    = var.vpc_id
  subnetwork = var.subnet_gke_id          # sn-gke-an1

  remove_default_node_pool = true          # デフォルトのプールは消して, 自分で定義する
  initial_node_count       = 1
  deletion_protection      = false         # 作っては壊す運用のため

  private_cluster_config {
    enable_private_nodes    = true
    master_ipv4_cidr_block  = "172.16.0.0/28"
  }
  ip_allocation_policy {}                  # VPCネイティブ(Pod と Service にセカンダリ範囲を使う)
  workload_identity_config {
    workload_pool = "${var.project_id}.svc.id.goog"
  }
}

resource "google_container_node_pool" "default" {
  name       = "np-default"
  cluster    = google_container_cluster.platform.id
  node_count = var.gke_node_count          # 0 にするとノード代が止まる

  node_config {
    machine_type    = "e2-standard-4"
    spot            = true
    service_account = google_service_account.gke_node.email
    oauth_scopes    = ["https://www.googleapis.com/auth/cloud-platform"]
    workload_metadata_config { mode = "GKE_METADATA" }
  }
}
```

### クラスタに接続する

```bash
gcloud container clusters get-credentials gke-platform --zone asia-northeast1-a --project <platform>
kubectl get nodes
```

`gke-gcloud-auth-plugin` は, kubectl が gcloud の認証情報でGKEにログインするためのプラグイン. これがないと kubectl はGKEに接続できない.

## VPC(Virtual Private Cloud)について
GCPの中に作る自分専用の仮想ネットワーク. VM, GKEノード, Cloud SQL などはどれかのVPCにつながってIPをもらい, 互いに通信する.

### VPCはグローバル, サブネットはリージョン単位

```
VPC: vpc-host(グローバル. 全リージョンをまたぐ)
├── サブネット sn-gke-an1      10.0.0.0/20   (asia-northeast1)
│     ├── セカンダリ範囲: Pod 用      10.4.0.0/14
│     └── セカンダリ範囲: Service 用  10.8.0.0/20
├── サブネット sn-dataflow-an1 10.0.16.0/20  (asia-northeast1)
└── サブネット sn-xxx-us1      10.1.0.0/20   (us-central1) ← 同じVPCなら別リージョンとも内部IPで通信できる
```

AWSのVPCはリージョン単位なので, この点が大きな違い.

### 構成要素

| 要素 | 役割 |
|---|---|
| サブネット | IPアドレスの範囲(CIDR). リソースはここからIPをもらう. GKEはPodとService用にセカンダリ範囲も使う |
| ファイアウォールルール / ポリシー | 通信の許可と拒否. デフォルトでは, 外から入る通信は拒否, 外へ出る通信は許可 |
| ルート | パケットの行き先(インターネットへ, VPN経由でオンプレへ, など) |
| Cloud Router / Cloud NAT | 外部IPを持たないリソースがインターネットへ出るための出口 |
| Private Google Access | 外部IPなしで, BigQuery などのGoogle APIに届くようにする設定 |
| HA VPN | 別のネットワーク(この課題では擬似オンプレのVPC)と暗号化してつなぐ |
| PSC(Private Service Connect) | 別のVPCにあるサービスやGoogle APIを, 自分のVPC内のIPとして使う |

### Shared VPC(共有VPC)

```
net-host(ホストプロジェクト)  ← VPC本体, NAT, VPN, DNS, ファイアウォールを一元管理
   └── vpc-host
        ├── sn-gke-an1      → platform(サービスプロジェクト)が借りて GKE を置く
        └── sn-dataflow-an1 → data-proc(サービスプロジェクト)が借りて Dataflow を動かす

devtools / external        ← それぞれ独自のVPC(擬似オンプレ, 外部利用者役)
```

- Shared VPC の利点は, ネットワーク担当(net-host)だけがネットワークを管理し, アプリ側のプロジェクトはサブネットを使うだけにできること. IPの重複や, ファイアウォールの設定のばらつきを防げる.
- 課題では part2-network/01-address-plan-shared-vpc.md で, アドレス設計と一緒に作る.

### VPC Service Controls(VPC-SC)との違い

名前は似ているが別物.

| | VPC | VPC Service Controls |
|---|---|---|
| 守るもの | IP通信(VM同士, Pod, VPN) | Google APIへのアクセス(BigQuery, GCS など) |
| 単位 | ネットワーク | プロジェクトを囲む「境界」 |
| 課題での表記 | Shared VPC のホストとサービス | プロジェクト表の「境界: 内 / 外」 |

VPC-SCは, 正しい認証情報を持っていても, 境界の外からはBigQueryのデータを持ち出せないようにする仕組み(part2-network/06-vpc-service-controls.md).

### Terraformで書く

```hcl
resource "google_compute_network" "host" {
  project                 = var.net_host_project_id
  name                    = "vpc-host"
  auto_create_subnetworks = false            # サブネットは自分で設計する(auto モードは使わない)
}

resource "google_compute_subnetwork" "gke_an1" {
  project                  = var.net_host_project_id
  name                     = "sn-gke-an1"
  region                   = "asia-northeast1"
  network                  = google_compute_network.host.id
  ip_cidr_range            = "10.0.0.0/20"
  private_ip_google_access = true            # 外部IPなしで Google API に届く

  secondary_ip_range {
    range_name    = "pods"
    ip_cidr_range = "10.4.0.0/14"
  }
  secondary_ip_range {
    range_name    = "services"
    ip_cidr_range = "10.8.0.0/20"
  }
}
```

GKEのコードにある `network = var.vpc_id` と `subnetwork = var.subnet_gke_id` は, ここで作るVPCとサブネットを指す.

## HA(High Availability)について
高可用性. 一部が壊れても止まらずに動き続けられること. 部品を二重化して, 片方が落ちたらもう片方に切り替える作りが基本.

### HA VPN

```
擬似オンプレ側                            GCP側 (net-host)
┌──────────────┐   トンネル1 (IPsec)   ┌──────────────────┐
│ VPNゲートウェイ │ ═══════════════════ │ HA VPN ゲートウェイ │
│              │   トンネル2 (IPsec)   │  ├ インターフェース0 │
│              │ ═══════════════════ │  └ インターフェース1 │
└──────────────┘                      └────────┬─────────┘
                                        Cloud Router (BGP で経路を交換)
```

- ゲートウェイには外部IPが2つ(インターフェース0と1)あり, トンネルを2本張る.
- 1本が落ちても, Cloud Router が BGP(ルータ同士が経路を自動で教え合う仕組み)でもう1本に自動で切り替える.
- この構成で SLA 99.99% になる. トンネルが1本だけだと, この保証は受けられない.
- 旧来の Classic VPN はトンネル1本の構成が基本で, SLA は 99.9%. 新しく作るなら HA VPN を使う.
- 課題では net-host の `vpc-host` と擬似オンプレ役の `vpc-onprem` を HA VPN でつなぐ(part2-network/02-hybrid-vpn-dns.md). 両方ともGCP上のVPCなので, 両側に HA VPN ゲートウェイを置いて, 合計2本のトンネルを張る.

### HA が出てくる場所

| 表記 | 何を二重化するか | 課題との関係 |
|---|---|---|
| HA VPN | VPNのトンネル | ハイブリッド接続(N3, N4) |
| Cloud SQL の HA構成 | DBインスタンス(別ゾーンにスタンバイを置く) | 費用は約2倍. 作るかどうかは設計判断 |
| リージョンクラスタ(GKE) | コントロールプレーンとノード(3ゾーン) | 課題ではコストを優先してゾーンクラスタにする |

### 費用とのトレードオフ

HA構成にすると, そのぶん台数と費用が増える. どこを二重化して, どこを諦めるかを ADR に書く.
例: HA VPN は課題の要件なので必須. GKE は無料枠を使うためにゾーンクラスタにする.

## ドメインと組織について
GCPの組織リソースは, 独自ドメインを Cloud Identity に登録すると作られる. 個人の Gmail アカウントだけでは組織を作れず, フォルダ, Shared VPC, VPC Service Controls, 組織ポリシーが使えない.

### DNS と TXT レコード

DNS はドメイン名に情報をひも付ける電話帳のようなもの. TXT レコードはその記録の種類の1つ.

| 種類 | 書く内容 | 例 |
|---|---|---|
| A | IPv4 アドレス | `example.com → 203.0.113.10` |
| CNAME | 別名 | `www.example.com → example.com` |
| MX | メールの受け取り先 | `example.com → route1.mx.cloudflare.net` |
| TXT | 自由な文字列 | `example.com → "google-site-verification=abc123..."` |

### TXT レコードによる所有確認

1. Google が「この文字列を TXT に書いて」とランダムな値を表示する.
2. レジストラ(Cloudflare など)の DNS 画面でその値を追加する.
3. Google は DNS を引き, 文字列が見つかれば「この DNS を操作できる人 = ドメインの持ち主」と判断する.

```bash
dig +short TXT <ドメイン>
# "google-site-verification=abc123..."
```

TXT はほかに, SPF や DKIM(メールのなりすまし対策)にも使う.

### ドメインと組織の関係

ほぼ1対1だが, 同じものではない.

```
ドメイン example.com        ← 名前. ユーザーとグループのメールアドレスの後半になる
   │ 所有確認(TXT)
   ▼
Cloud Identity のアカウント  ← ユーザーとグループの台帳(admin.google.com で管理)
   │ 自動で作られる
   ▼
GCP の組織リソース           ← リソース階層の頂点. 表示名は example.com, 実体は数字の組織 ID
   └── フォルダ → プロジェクト → リソース
```

- Cloud Identity のアカウント1つに対して, GCPの組織は1つ. 組織の表示名がメインのドメイン名になる.
- 1つのドメインは, 同時に1つの Cloud Identity アカウントにしか登録できない. Google Workspace で使用中のドメインは流用できない.
- サブのドメインを追加しても, 増えるのはメールアドレスの種類だけで, 組織は1つのまま.
- Terraform で参照するのは数字の組織 ID(`org_id`). ドメイン名は IAM のメンバー指定(`group:gcp-org-admins@example.com`)などに出てくる.
## ユーザーとグループについて
ユーザーとグループは Cloud Identity にあり, `admin.google.com` で管理する. 権限は人ではなくグループに付ける. 人が入れ替わってもメンバーの変更だけで済む.

### 作り方の比較

| 方法 | ユーザー | グループ | 向いている場面 |
|---|---|---|---|
| 管理コンソール(`admin.google.com`) | ○ | ○ | 数人だけ作るとき |
| gcloud(`gcloud identity groups`) | × | ○ | グループをまとめて作るとき |
| Terraform(`google_cloud_identity_group`) | × | ○ | グループもコードで管理するとき. 請求先プロジェクトの指定が必要 |
| GAM などの外部ツール(Admin SDK) | ○ | ○ | ユーザーも大量に作るとき |

### gcloud でグループをまとめて作る

特権管理者(`admin` 構成)で実行する. メンバーにするユーザーは先に作っておく.

```bash
DOMAIN=gtpyard.com
while IFS=, read -r name desc member; do
  gcloud identity groups create "${name}@${DOMAIN}" \
    --organization="${DOMAIN}" --group-type=security \
    --display-name="${name}" --description="${desc}"
  gcloud identity groups memberships add \
    --group-email="${name}@${DOMAIN}" --member-email="${member}@${DOMAIN}"
done <<'CSV'
gcp-org-admins,組織管理者,ops
gcp-billing-admins,課金管理者,ops
gcp-data-engineers,データエンジニア,ops
tenant-a-users,テナントAの利用者,tenant-a-tester
tenant-b-users,テナントBの利用者,tenant-b-tester
gcp-unprivileged,権限なし,unprivileged-tester
CSV
```

- `--group-type=security` はセキュリティグループにする指定. IAM に使うグループに向く. この指定で付くラベルは外せない.
- 参加の設定(招待されたユーザーのみ)や組織外メンバーの可否は gcloud では設定できない. 必要なら管理コンソールで確認する.

## IAM(Identity and Access Management)について
「誰が」「どこで」「何をできるか」を決める, GCP の権限の仕組み.

```
誰が(プリンシパル)    何を(ロール)              どこで(リソース)
gcp-org-admins@    に  組織の管理者           を  組織 gtpyard.com で
sa-dataflow-s1@    に  BigQuery データ編集者  を  data-lake プロジェクトで
```

「誰に・どのロールを」の組み合わせをバインディングと呼ぶ. 各リソースはバインディングの一覧(IAM ポリシー)を持つ. `add-iam-policy-binding` はこのポリシーに1行足すコマンド.

### 3つの要素

| 要素 | 意味 | 例 |
|---|---|---|
| プリンシパル(誰が) | 権限を受け取る相手 | `user:ops@gtpyard.com`, `group:gcp-org-admins@gtpyard.com`, `serviceAccount:sa-gke-api@...`, `domain:gtpyard.com`(ドメインの全員) |
| ロール(何を) | 権限(パーミッション)をまとめたもの | `roles/resourcemanager.organizationAdmin`(組織の管理者), `roles/bigquery.dataViewer`(BigQuery データ閲覧者) |
| リソース(どこで) | 権限が効く範囲 | 組織, フォルダ, プロジェクト, バケットやデータセット1つ |

### 権限の継承

```
組織 gtpyard.com           ← ここで付けると, 下のすべてに効く
 └ フォルダ data
    └ プロジェクト data-lake ← ここで付けると, このプロジェクトの中だけに効く
       └ データセット billing_export ← ここで付けると, このデータセットだけに効く
```

上で付けた権限を下で取り消すことはできない(足し算だけ). そのため, 強い権限ほど狭い範囲に付ける.

### ロールの種類

| 種類 | 例 | 使い方 |
|---|---|---|
| 基本ロール | オーナー, 編集者, 閲覧者 | 範囲が広すぎるので, 課題では使わない |
| 事前定義ロール | 組織の管理者, BigQuery データ閲覧者 | 基本はこれを使う |
| カスタムロール | 自分で権限を選んで作る | 事前定義ロールでは広すぎるときに使う |

### Cloud Identity との違い

| | Cloud Identity(`admin.google.com`) | IAM(GCP) |
|---|---|---|
| 決めること | 誰がいるか(ユーザー, グループ) | その人が GCP で何をできるか |
| 例 | `ops@` を作り, `gcp-org-admins@` に入れる | `gcp-org-admins@` に「組織の管理者」を付ける |

特権管理者(`admin@`)であっても, IAM のロールがなければ GCP は操作できない.

### 課題での方針

- 最小権限: 必要な人に, 必要な範囲で, 必要なロールだけを付ける(P5). `domain:gtpyard.com` からプロジェクト作成者などを外すのはこのため.
- 人には付けず, グループに付ける.
- プログラムにはサービスアカウント(SA)を使う. SA 鍵は作らず, 権限借用や Workload Identity 連携で認証する(R2).

### Terraformで書く

```hcl
resource "google_organization_iam_member" "org_admins" {
  org_id = var.org_id
  role   = "roles/resourcemanager.organizationAdmin"
  member = "group:gcp-org-admins@gtpyard.com"
}
```
