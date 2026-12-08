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

## フォルダによる権限の切り分けについて
フォルダに付けた IAM, 組織ポリシー, 階層型ファイアウォールは, 中のプロジェクトすべてに効く. この課題では seed を他のプロジェクトから切り離し, 他への設定や権限が seed に届かないようにする. 何かあったときの影響範囲(爆発半径)を小さくするため.

### 全体の配置

```
組織 gtpyard.com
│  IAM: 組織の管理者は gcp-org-admins@ と admin@ だけ
│  組織ポリシー: 自分のドメイン以外のアカウントに権限を付けさせない
│
├─ bootstrap/ ─── seed          [境界の外]  状態, 課金エクスポート, 予算, KMS, ログ集約
├─ platform/  ─┬─ net-host      [境界の内]
│              └─ platform      [境界の内]
├─ data/      ─┬─ data-proc     [境界の内]
│              └─ data-lake     [境界の内]
├─ devtools/  ─── devtools      [境界の外]
└─ external/  ─── external      [境界の外]
```

### seed を守る理由

seed は基盤全体の土台. ここが壊れたり乗っ取られたりすると全部に響く.

| 置くもの | 書き換えや削除をされたときの影響 |
|---|---|
| Terraform の状態 | 次の apply で意図しないリソースが消えたり作られたりする. 機微な値が入ることもある |
| KMS の鍵(P6) | その鍵で暗号化したデータが読めなくなる |
| ログ集約 | 誰が何をしたか追えなくなる |

### IAM: 共通の親に付けない

権限は上から下へ足し算で継承され, 下で取り消せない. 絞る方法は「共通の親に付けない」だけ.

```
× 組織に付けた場合
組織            ← gcp-data-engineers@ に BigQuery データ編集者
├ bootstrap/
│  └ seed       ← billing_export も編集できてしまう(取り消せない)
└ data/
   └ data-lake  ← 編集できる(意図どおり)

○ フォルダに付けた場合
組織
├ bootstrap/
│  └ seed       ← 何も届かない
└ data/         ← gcp-data-engineers@ に BigQuery データ編集者
   └ data-lake  ← 編集できる(意図どおり)
```

- 組織に付けるのは, 組織全体を管理する人の権限だけにする.
- フォルダを分けておくのは, 権限をフォルダ単位で付けられるようにする準備.

### 組織ポリシー: 例外は必要な範囲だけ

組織ポリシーも上から継承されるが, IAM と違って下で上書きできる. 例外は一番狭い範囲に付ける.

```
組織             外部アカウント禁止      ← 全体はこのまま
├ bootstrap/
│  └ seed        例外: 外部の SA を許す  ← ここだけ上書き
└ data/          (継承して禁止のまま)
   └ data-lake   (継承して禁止のまま)   ← 外部への共有を防ぎたいところ
```

- 例: 予算の Pub/Sub 通知では, Google の SA(`billing-budget-alert@system.gserviceaccount.com`)にトピックの権限が要る. `iam.allowedPolicyMemberDomains` がこれを拒否したので, seed だけ一時的に解除した(2026-12-03).
- 対象が seed だけならプロジェクトに付けるのが最も狭い. 同じ例外が複数のプロジェクトに要るときはフォルダに付ける. 付け方は P4 で見直す.

### VPC Service Controls: seed は境界の外

境界の外からは, 境界の中の BigQuery や GCS の API を呼べない. 正しい権限を持っていても, 外からはデータを持ち出せない.

```
                ┌──────────── 境界(VPC Service Controls) ─────────────┐
                │   net-host    platform    data-proc    data-lake     │
GitHub Actions  │        ↑ 外から BigQuery / GCS の API は呼べない      │
(境界の外)  ──┐ └──────────────────────────────────────────────────────┘
              │
              └──→ seed(境界の外)の状態バケット: 読み書きできる
```

- CI(境界の外)は Terraform の状態を読み書きする. seed を中に入れると, 例外ルールがたくさん要る.
- 境界の設定を間違えたとき, 直すための状態まで読めなくなると自分で直せない. 土台は守る対象と別の場所に置く.
- 境界のメンバーはプロジェクト単位で指定する. フォルダに入れると自動で境界に入るわけではない. フォルダとの対応は設計を分かりやすくするため.

### まとめ

| | 防ぎたいこと | 使う仕組み |
|---|---|---|
| IAM | 他の人に付けた権限が seed に届く | 権限は足し算だけ. 共通の親(組織)に付けない |
| 組織ポリシー | 例外が他のプロジェクトにも広がる | 例外を seed(またはそのフォルダ)だけに付ける |
| VPC SC | CI が状態を読めなくなる. 設定ミスで自分を締め出す | seed を境界の外に置く |

## ADC(Application Default Credentials)について
Google Cloud のライブラリやツール(Terraform など)が, 「誰として API を呼ぶか」を自動で探して決める仕組み. コードに認証情報を書かずに済み, 動く場所に応じて認証情報が切り替わる.

### gcloud のログインとの違い

| | `gcloud auth login` | `gcloud auth application-default login`(ADC) |
|---|---|---|
| 使うもの | gcloud コマンドだけ | Terraform, クライアントライブラリなど |
| 保存場所 | `~/.config/gcloud/` の構成ごと | `~/.config/gcloud/application_default_credentials.json` の1ファイル |
| 切り替え | `gcloud config configurations activate` で変わる | 端末に1つだけ. 構成を切り替えても変わらない |

### 探す順番

```
1. 環境変数 GOOGLE_APPLICATION_CREDENTIALS が指すファイル
2. ~/.config/gcloud/application_default_credentials.json(手元で login したもの)
3. メタデータサーバ(GCE の VM, GKE の Pod, Cloud Run など)
```

### 課題での使われ方

| 場面 | ADC が見つけるもの |
|---|---|
| 手元で bootstrap 層を apply | 2. `ops@gtpyard.com` のユーザー認証情報 |
| GitHub Actions(P3) | 1. Workload Identity 連携で作られた短命の認証情報 |
| GKE 上のアプリ | 3. Workload Identity 連携で Pod に紐づけた SA |

- どの場面でもコードは同じで, SA 鍵を作らずに済む(R2).

### quota project

- ユーザーの認証情報で API を呼ぶとき, 割り当てと請求を付けるプロジェクト. Billing Budgets API などはこれがないとエラーになる.
- 課題では seed(`gtp-seed-aoyc`)にする. Terraform 側の `billing_project` と `user_project_override = true` も同じ目的.

```bash
gcloud auth application-default login                            # ブラウザで ops@ を選ぶ
gcloud auth application-default set-quota-project gtp-seed-aoyc
gcloud auth application-default print-access-token >/dev/null && echo OK   # 使えるか確認
```

- `application_default_credentials.json` には再発行用のトークンが入っている. 他人に渡さない, Git に入れない.

## API について
GCP の機能はサービスごとに API に分かれている. プロジェクトで API を有効にしないと, その機能は使えない(`google_project_service`).

```
              プロジェクト(例: platform)
 ┌────────────────────────────────────────────────┐
 │  compute.googleapis.com ── VM, ディスク, VPC,     │ ← 有効にすると既定の SA
 │                           サブネット, FW, LB, VPN │    (<番号>-compute@...)が作られる
 │  container.googleapis.com ── GKE                 │
 │  bigquery.googleapis.com  ── BigQuery            │
 │  storage.googleapis.com   ── Cloud Storage       │
 └────────────────────────────────────────────────┘
```

- VPC とサブネットも Compute Engine API の担当. net-host には VPC を作るために必要.
- GKE のノードと Dataflow のワーカーは中身が VM なので, platform と data-proc にも必要.
- data-lake は VM も VPC も持たないので有効にしない.
- 有効化は無料. `disable_on_destroy = false` にして, 作り直しで再有効化を待たないようにする(P1-R4).

## サービスアカウント(SA)について
ユーザーアカウントも SA も「誰が操作したか」を表す ID. 人が使うかプログラムが使うかが違う.

| | ユーザーアカウント | サービスアカウント |
|---|---|---|
| 使う主体 | 人 | プログラム(VM, Dataflow, Terraform, CI) |
| 例 | `ops@gtpyard.com` | `sa-tf-network@gtp-seed-aoyc.iam.gserviceaccount.com` |
| 作る場所 | Cloud Identity(管理コンソール) | プロジェクトの中 |
| 認証 | パスワードと2段階認証 | パスワードなし. GCP が短命のトークンを渡す |
| 所属 | 組織(ドメイン) | 1つのプロジェクト |

### 例: Dataflow が BigQuery に書き込む

```
人(ops@) ──「ジョブを起動して」──→ Dataflow
                                    │ ワーカー(VM)は sa-dataflow-s1 として動く
                                    ↓
                            BigQuery に書き込む
                            (sa-dataflow-s1 に書き込み権限があるかを見る)
```

- 起動した人がログアウトしてもジョブは動き続ける. だから人とは別の ID が要る.

### 課題での方針

- ワークロードごとに専用の SA を作り, 必要な権限だけを付ける(P5).
- SA の鍵ファイルは作らない(PR8-R2). 組織ポリシー `iam.managed.disableServiceAccountKeyCreation` でも禁止されている. 手元からは権限の借用(impersonate), CI からは Workload Identity 連携(P3)を使う.
- 既定の SA(`<番号>-compute@developer.gserviceaccount.com`)は使わない. この組織では `iam.automaticIamGrantsForDefaultServiceAccounts` が有効で, 既定の SA に Editor は付かない. 指定漏れにすぐ気づけるよう無効にする(P1-R6).

## サービスエージェントについて
Google のサービス自身が, 自分のプロジェクトのリソースを操作するときに使う SA. Google が作って管理する. 自分では作らず, 鍵もない. アドレスはプロジェクト番号から決まる.

### 3種類の SA

| | 自分で作る SA | サービスエージェント | 既定の SA |
|---|---|---|---|
| 誰の ID か | 自分のプログラム(生成器, Dataflow のワーカー, CI) | Google のサービス(Pub/Sub, GKE, Dataflow など)の裏側 | Compute Engine が最初に用意する汎用の ID |
| 作る人 | 自分(`google_service_account`) | Google(API を有効にしたときか, 最初に使ったとき) | Google(Compute API を有効にしたとき) |
| アドレスの例 | `sa-generator@gtp-data-proc-aoyc.iam.gserviceaccount.com` | `service-391474355152@gcp-sa-pubsub.iam.gserviceaccount.com` | `<番号>-compute@developer.gserviceaccount.com` |
| 課題での扱い | ワークロードごとに作る(P5) | 必要な権限だけ足す. 消さない | 無効にする(P1-R6) |

### 例: Dataflow のジョブを起動する

```
人(ops@)か CI
   |  「ジョブを起動して」
   v
[Google の裏側] Dataflow サービス
   |  data-proc の Dataflow サービスエージェントとして動く
   |    service-391474355152@dataflow-service-producer-prod.iam.gserviceaccount.com
   |  ワーカーの VM を作り, 監視し, 終わったら消す
   v
[data-proc] ワーカーの VM(置き場所は net-host の snet-tyo-dataflow)
   |  ワーカー SA(自分で作る, Day 08)として動く
   v
BigQuery に書く
```

- 「VM を作る」のはサービスエージェント, 「VM の中のコードが BigQuery に書く」のはワーカー SA. 役割が違うので, 付ける権限も別にする.
- ワーカーの VM を net-host のサブネットに置くには, サービスエージェントがそのサブネットを使えなければならない. エージェントは data-proc の ID, サブネットは net-host のものなので, プロジェクトをまたいで権限を付ける(N2-R2).

### 課題で出てくるサービスエージェント

| サービス | アドレス | 何をするか | 付ける権限 |
|---|---|---|---|
| Pub/Sub(data-proc) | `service-<番号>@gcp-sa-pubsub.iam.gserviceaccount.com` | BigQuery サブスクリプションの書き込み | sa-bq-direct の借用(Day 03, `infra/data/iam.tf`) |
| GKE(platform) | `service-<番号>@container-engine-robot.iam.gserviceaccount.com` | ノードの VM, ロードバランサ, 経路を作る | snet-tyo-gke の `compute.networkUser`, net-host の `container.hostServiceAgentUser`(N2) |
| Google API(platform) | `<番号>@cloudservices.gserviceaccount.com` | GKE のノードのインスタンスグループを作る | snet-tyo-gke の `compute.networkUser`(N2) |
| Dataflow(data-proc) | `service-<番号>@dataflow-service-producer-prod.iam.gserviceaccount.com` | ワーカーの VM を作る | snet-tyo-dataflow の `compute.networkUser`(N2) |
| 予算の通知 | `billing-budget-alert@system.gserviceaccount.com` | 予算の通知をトピックに送る | トピックの publish(2026-12-03. 組織ポリシーに拒否された) |

- `<番号>` はプロジェクト番号. bootstrap 層の出力 `project_numbers` で読める.
- 自分のプロジェクトの中の権限(`roles/<サービス>.serviceAgent`)は, Google が自動で付ける. 消すとそのサービスが動かなくなるので, 触らない.

### いつ作られるか

```
API を有効にする
   |
   |-- すぐ作られるエージェントもある
   |-- 最初にそのサービスを使ったときに作られるエージェントもある
   v
まだ存在しないエージェントに IAM を付けようとすると, apply が失敗する
```

- 順番の問題を避けるため, `google_project_service_identity`(google-beta)でエージェントを明示して作る. 作ったリソースの `email` 属性でアドレスを読める.
- エージェントを作るのはそのプロジェクト(platform, data-proc)への操作なので, bootstrap 層で作る. network 層は bootstrap 層の出力 `service_agents` を読んで, net-host 側の権限を付ける(`infra/bootstrap/service_agents.tf`).

```
[bootstrap 層] google_project_service_identity でエージェントを作る
   |  output "service_agents"(状態に書く)
   v
[network 層] terraform_remote_state で読む
   |  net-host のサブネットに compute.networkUser を付ける
   v
GKE と Dataflow が, 外部 IP なしで net-host のサブネットに VM を置ける
```

### 組織ポリシーとの関係

- `iam.allowedPolicyMemberDomains`(許可は `C01mflkue` だけ)の下でも, 組織のプロジェクトのサービスエージェントには権限を付けられた(Pub/Sub のエージェント, 2026-12-08).
- プロジェクトに属さない Google の SA(`billing-budget-alert@system.gserviceaccount.com` など)は拒否された(2026-12-03). 例外が要るときは, 範囲をいちばん狭くする(「フォルダによる権限の切り分けについて」).

## Pub/Sub について

メッセージを預かって, 受け取りたい相手に配るサービス. 郵便局のようなもの.

- 送る側(publisher)は, 宛先の「トピック」に投函するだけでよい.
- 受け取る側(subscriber)は, そのトピックの「サブスクリプション」から受け取る. 1つのトピックに複数のサブスクリプションを付けられる.

### 誰のためのものか

送る側と受け取る側の両方のため. 間に挟むと, 両者がお互いを知らずに済む.

```
Pub/Sub がない場合
  生成器 --直接書く--> BigQuery
  生成器 --直接書く--> Dataflow
     - 生成器が, 送り先をすべて知っている必要がある
     - 送り先が止まっていると, データが失われる
     - 送り先を足すたびに, 生成器を書き換える

Pub/Sub がある場合
  生成器 --publish--> トピック --> サブスクリプション A --> BigQuery(D6)
                              --> サブスクリプション B --> Dataflow(D7)
     - 生成器は「トピックに投函する」ことだけを知っていればよい
     - 受け取る側が止まっていても, Pub/Sub が預かっておく(S1 では最大 1 日)
     - 受け取る側を足しても, 生成器は変えなくてよい
```

- 課題の S1 は「擬似オンプレのサーバーが大量に送ってくる計測データ」. 送る側と受け取る側を独立して止めたり入れ替えたりできる. D13 の「パイプラインを止めずに入れ替える」もこの性質を使う.

### 保存場所ではない

Pub/Sub はデータが通る管で, 一時的に預かるだけ. 長く保存するのは data-lake の BigQuery や Cloud Storage.

```
生成器
   |  publish
   v
[data-proc] トピック s1-flow-records    受け取られるか, 保持期間(1 日)が過ぎれば消える
   |  BigQuery サブスクリプション
   v
[data-lake] テーブル raw.s1             ここでずっと保存される
```

- だから Pub/Sub は処理の箱(data-proc)に, テーブルは保存の箱(data-lake)に置く(worklog 2026-12-05 の判断2).

### スキーマ

トピックにスキーマ(`schemas/s1/flow_record_v1.proto` を登録したもの)を付けると, 形の合わないメッセージは publish の時点で `INVALID_ARGUMENT` として拒否される. 壊れたデータが下流(BigQuery, Dataflow)に入る前に止められる(D1).
