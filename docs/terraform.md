# Terraform
GCP(Google Cloud Platform)のリソース(project, VPC, GKE, BigQuery等)をコード(HCL)で宣言して作るツール.
理想の状態を書いて, 実際の状態になるようにTerraformが調整（宣言的）.

## 各概念

| 概念 | 意味 |
|---|---|
| provider | 操作する相手のプラグイン(`google`, `google-beta`). バージョンを固定する(ADR 0003) |
| resource | 作るもの1つ(例: `google_container_cluster`) |
| variable / tfvars | 入力値. `gke_node_count = 0` のようなフラグで, コストを抑える切り替えをする(04-cost-management.md) |
| state | 「Terraformが何を作ったか」の記録. GCSバケットに置き, チームとCIで共有する |
| module | 再利用できるリソースのまとまり |
| plan / apply | `plan` で差分を確認し, `apply` で反映する |
| import | 手作業で作ったものをTerraformの管理下に入れる(PR7の予算や課金エクスポートで使う) |

## コード例

### 基本のワークフロー

```bash
terraform init      # provider のダウンロードと backend(GCS) への接続
terraform fmt       # 整形
terraform validate  # 構文チェック
terraform plan      # 差分を確認(ここを必ず読む)
terraform apply     # 反映(この課題では CI からだけ. 例外は WIF を作る最初の1回. 「CI から動かす」を参照)
terraform destroy   # 全部消す
```

### 設定の骨格

```hcl
terraform {
  required_version = "~> 1.14"            # .terraform-version と合わせる
  required_providers {
    google = { source = "hashicorp/google", version = "~> 7.0" }
  }
  backend "gcs" {
    bucket = "<seedプロジェクトの state バケット>"
    prefix = "platform"                    # 層ごとに state を分ける
  }
}

provider "google" {
  project = var.project_id
  region  = "asia-northeast1"
  # SA鍵は作らず, 権限借用で実行する(PR8-R2)
  impersonate_service_account = "sa-tf-platform@<seed>.iam.gserviceaccount.com"
  default_labels = {                       # R8-R1
    managed-by = "terraform"
    env        = var.env
  }
}
```

### state を層に分ける

- state は bootstrap / network / platform / data の4層に分ける(P2).
- 層を分けると, 1回の `apply` で壊れる範囲が小さくなり, 権限も層ごとに分けられる.
- `apply -target` には頼らない(04-cost-management.md).

## 参照(ほかのリソースの値を読む)

`google_service_account.generator.member` のように, 「種類.名前.属性」でほかのリソースの値を読む.

```hcl
resource "google_service_account" "generator" {   # 宣言: 種類 と 名前 を決める
  project    = local.proc
  account_id = "sa-generator"
}
```

```
google_service_account . generator . member
        |                    |          |
       種類                 名前       属性(このリソースの何を読むか)
  (resource の 1 つ目)  (2 つ目)
```

- 種類: GCP の何を作るか(SA, トピック, テーブルなど). provider が決めた名前.
- 名前: 自分で付けた呼び名. 同じ種類を 2 つ作るときに区別するためのもので, GCP 上の名前とは関係ない(`generator`, `bq_direct`).
- 属性: そのリソースが持つ値.

### 属性には 2 種類ある

```
自分で書いた値                GCP が作ったあとに決まる値
--------------------------   ------------------------------------------------------------
project    = local.proc      email  = "sa-generator@gtp-data-proc-aoyc.iam.gserviceaccount.com"
account_id = "sa-generator"  name   = "projects/gtp-data-proc-aoyc/serviceAccounts/sa-generator@..."
                             member = "serviceAccount:sa-generator@gtp-data-proc-aoyc.iam.gserviceaccount.com"
```

右側の値は apply してリソースができるまで決まらない. 参照で読めば, 自分で書き写さずに済む.

### 例: infra/data/iam.tf の参照

| 書き方 | 実際に入る値 | 使っている所 |
|---|---|---|
| `google_service_account.generator.member` | `serviceAccount:sa-generator@gtp-data-proc-aoyc.iam.gserviceaccount.com` | 誰に publish を許すか |
| `google_service_account.generator.name` | `projects/gtp-data-proc-aoyc/serviceAccounts/sa-generator@...` | どの SA を借りてよいか |
| `google_pubsub_topic.s1.name` | `s1-flow-records` | どのトピックか |
| `google_service_account.bq_direct.email` | `sa-bq-direct@gtp-data-proc-aoyc.iam.gserviceaccount.com` | サブスクリプションが誰の権限で書くか |
| `google_bigquery_table.s1_direct.table_id` | `s1_flow_records_direct` | どのテーブルか |

同じ SA でも, 使う所によって求められる形が違う. 権限の「誰に」は `serviceAccount:` 付きの `member`, 「どの SA か」はフルパスの `name`. 正しい形の属性を選べば, 文字列を組み立てなくてよい.

### 参照すると順番も決まる

```
google_service_account.generator                     先に作る(member の値が決まる)
        |
        |  .member を読む
        v
google_pubsub_topic_iam_member.generator_publisher   あとで作る
```

Terraform は参照を見て, 「SA ができないと member が分からないので, SA を先に作る」と判断する. だから順番を自分で書かなくてよい. 参照のない関係(権限とそれを使うリソースなど)だけ, `depends_on` で順番を明示する.

### ほかの形の参照

先頭の語で, どこから読むかが変わる.

| 書き方 | 読む先 | 例 |
|---|---|---|
| `種類.名前.属性` | この層で作るリソース | `google_pubsub_topic.s1.id` |
| `local.名前` | locals で付けた名前 | `local.proc` → `gtp-data-proc-aoyc` |
| `data.種類.名前.属性` | 既にあるものを読んだ結果 | `data.terraform_remote_state.bootstrap.outputs.project_ids` |
| `var.名前` | 変数(外から渡す値) | `var.billing_account` |
| `module.名前.出力` | モジュールの出力 | `module.project["data-proc"].project_id` |

文字列の中で使うときは `"${...}"` で囲む.

```hcl
member = "serviceAccount:${local.pubsub_agent}"   # ${ } の中に local.pubsub_agent の値が入る
```

### どの属性があるかを調べる

- Terraform Registry の provider のドキュメントで, リソースのページの「Attributes Reference」を見る.
- apply したあとなら, `terraform state show google_service_account.generator` で実際の値が全部出る.

## CI から動かす(GitHub Actions との関係)

P3 から, plan と apply は GitHub Actions が実行する. Terraform のコード(`.tf`)は手元と同じものを使い, 変わるのは「誰が打つか」「誰として動くか」「変数をどこから渡すか」だけ. 鍵なし認証(WIF, STS)の仕組みは `docs/CICD.md` を参照.

### 手元と CI で変わるもの, 変わらないもの

```
[手元]
terraform plan / apply   ← あなたが打つ
  誰として: ADC = ops@gtpyard.com(gcloud auth application-default login)
  変数:     infra/bootstrap/terraform.tfvars(Git に入れていない)
  承認:     plan を読んでから自分で apply

[CI]
terraform plan / apply   ← workflow の step が打つ
  誰として: ADC = sa-tf-plan / sa-tf-<層>(google-github-actions/auth が用意する)
  変数:     環境変数 TF_VAR_org_id, TF_VAR_billing_account(GitHub の Variables)
  承認:     PR の plan を読んでマージ → Environment「production」で承認

[どちらも同じ]
  .tf のコード, provider の設定, 状態(gs://gtp-seed-aoyc-tfstate/<層>/)
```

### provider は「誰として」動くか

providers.tf には認証の設定を書いていない. google provider は ADC を探して, 見つかった ID で API を呼ぶ(`docs/GCP.md` の ADC の「探す順番」).

```
[CI の runner]
google-github-actions/auth
  |  WIF で sa-tf-network を借りる設定ファイルを作り,
  |  環境変数 GOOGLE_APPLICATION_CREDENTIALS にその場所を入れる
  v
terraform apply(infra/network)
  |  google provider が ADC を探す
  |  → 1番目の GOOGLE_APPLICATION_CREDENTIALS が見つかる
  v
sa-tf-network として GCP の API を呼ぶ
```

- だから providers.tf を CI 用に書き換えなくてよい. 手元では ops@, CI では sa-tf-* になる.
- 上の「設定の骨格」にある `impersonate_service_account` は書かない. SA の借用は auth が済ませているので, provider でも借用すると二重になる. 手元でも, ops@ が sa-tf-* を借りる権限を持っていないので動かなくなる.
- 1つのジョブの中で auth をもう一度実行すると, `GOOGLE_APPLICATION_CREDENTIALS` が新しい SA のものに置き換わる. apply の workflow はこれを使い, 層ごとに SA を借り直している.

### 変数の渡し方

`terraform.tfvars` は `.gitignore` で除外しているので, CI の runner にはない. 代わりに環境変数で渡す.

```
GitHub の Settings → Variables
  ORG_ID = 119542581867
     |
     |  workflow の env:  TF_VAR_org_id: ${{ vars.ORG_ID }}
     v
環境変数 TF_VAR_org_id
     |
     |  Terraform は TF_VAR_<名前> を var.<名前> として読む
     v
var.org_id(infra/bootstrap/variables.tf)
```

- network 層と data 層には `org_id` の変数がない. 宣言されていない `TF_VAR_*` は無視されるので, 全層に同じ env を渡してよい.
- 秘密の値ではないので Secrets ではなく Variables に入れる.

### workflow が打つ terraform コマンド

| workflow | いつ | 層 | SA | 打つコマンド |
|---|---|---|---|---|
| terraform-plan.yml | PR を作った, PR に push した | 変更された層だけ | sa-tf-plan | `init`, `plan -lock=false` |
| terraform-apply.yml | main に push された(マージ) | 変更された層だけ, bootstrap → network → platform → data の順 | sa-tf-<層> | `init`, `apply -auto-approve` |
| wif-deny-test.yml | test/wif-deny ブランチに push した | なし(terraform は打たない) | sa-tf-network を借りようとする | なし. 拒否されることを確かめるだけ |

コマンドに付けるオプション:

| オプション | 意味 | 付ける理由 |
|---|---|---|
| `-input=false` | 値が足りなくても入力を待たない | CI には答える人がいない. 待たずにエラーにする |
| `-no-color` | 色の制御文字を出さない | PR のコメントに `[32m` のような文字が混ざらないようにする |
| `-lock=false`(plan だけ) | 状態のロックを取らない | plan 用 SA は状態を読むだけにしている. ロックを取るには書き込みが要る |
| `-auto-approve`(apply だけ) | `yes` の入力を待たない | 承認は GitHub の Environment で済ませている |

`hashicorp/setup-terraform` の `terraform_wrapper: false` は, terraform の出力をそのままファイル(`plan.txt`)に書くための設定. wrapper が有効だと, 出力が加工される.

### 変更されたパスと層の対応

```
変更されたファイル                 plan / apply する層
infra/bootstrap/**             →  bootstrap
infra/modules/**               →  bootstrap(モジュールを使っているのは bootstrap 層だけ)
infra/network/**               →  network
infra/platform/**              →  platform
infra/data/**                  →  data
infra/README.md など           →  なし(workflow は動くが, plan / apply はしない)
```

- `dorny/paths-filter` が判定する. 層を足すときの手順は, 次の「層を足すとき」に書く.
- bootstrap 層の出力(プロジェクト ID など)を変えたときは, それを読む network 層と data 層にも影響する. その場合は network 層と data 層も一緒に変更するか, 手動起動(`workflow_dispatch`)で全層を apply する.

### 層を足すとき

ここでは Day 05 で足す platform 層を例にする. CI が新しい層を apply するには, その層の SA が要る. さらに「GitHub の main から, その SA を借りてよい」という許可も要る. この2つは `infra/bootstrap/wif.tf` の `apply_layers` に層の名前を足すと作られる.

WIF のプールとプロバイダは, リポジトリの単位で証明書を信じる設定である. このリポジトリから来た証明書はもう信じているので, 層を足しても変えない. 層ごとに足すのは SA の側である.

```
[seed] WIF プール github, プロバイダ github
   |  変えない. このリポジトリからの証明書はもう信じている
   |
   |  principalSet(attribute.repo_ref = リポジトリ@refs/heads/main)
   v
sa-tf-platform の IAM: roles/iam.workloadIdentityUser
   |  層ごとに足す(wif.tf の apply_wif)
   v
sa-tf-platform のロール: platform で VM を作るなど
   |  層ごとに足す(ci_iam.tf)
   v
terraform apply(infra/platform)
```

| # | ファイル | 足すもの | 足さないとどうなるか |
|---|---|---|---|
| 1 | `infra/bootstrap/wif.tf` | `apply_layers` に層の名前 | SA ができず, 借用の許可もない. auth のステップで `iam.serviceAccounts.getAccessToken` が拒否される |
| 2 | `infra/bootstrap/ci_iam.tf` | `ci_project_roles`(層が作るものの権限), `ci_state_roles`(状態の読み書き), `ci_quota_projects`(その層の provider の `billing_project`) | apply が 403 になる. 状態を書けない. quota project で `serviceusage.services.use` が拒否される |
| 3 | 下の層(例: network 層) | 新しい SA がほかの層のものを使う権限(例: サブネットの `compute.networkUser`) | VM などを作るときに, ほかのプロジェクトのものを使えない |
| 4 | `.github/workflows/terraform-plan.yml`, `terraform-apply.yml` | `filters` に層のパス, apply のステップ(auth, init, apply) | plan も apply も動かない |
| 5 | 状態バケットの `<層>/` | 空の状態. 書き込める ID で, 手元から `terraform init` を1回だけ打つ | PR の plan の init が `storage.objects.create` の 403 で失敗する. 状態がないと init が空の状態を作ろうとするが, sa-tf-plan は読むだけだから(2026-12-09, PR #9) |

- 1 と 2 は bootstrap 層で apply してから, 3 と 4 に進む. 5 は, 4 の PR を出す前に済ませる. SA ができる前に 3 の PR を出すと, plan が bootstrap 層の出力(`ci_service_accounts`)を読めずに失敗する.
- `ci_sas = concat(["plan"], local.apply_layers)` なので, 1 を足すと `ci_quota_bindings`(CI の SA すべて × `ci_quota_projects`)も自動で広がる.
- 1 と 2 は CI で bootstrap 層を apply して反映する. 手元から apply しなくてよい. bootstrap 層の SA(sa-tf-bootstrap)は, 組織で `iam.serviceAccountAdmin` と `iam.securityAdmin` を持っているからである.

### 状態とロック

```
gs://gtp-seed-aoyc-tfstate/network/
  default.tfstate   状態
  default.tflock    apply の間だけ置かれるロック

terraform-apply(sa-tf-network, objectUser)
  |  ロックを置く → 状態を読む → 変更する → 状態を書く → ロックを消す
  v
terraform-plan(sa-tf-plan, objectViewer)
     ロックは見ない(-lock=false). 状態を読むだけ
```

- 同時に2つの apply が走らないよう, apply の workflow の `concurrency` で順番待ちにする. Terraform のロックはその保険.
- `cancel-in-progress: false` にしている. apply を途中で止めると, ロックが残り, 状態と実物がずれることがある.
- plan はロックを取らないので, apply の最中に plan すると, 変更の途中の状態を読むことがある. その plan は捨てて, apply が終わってからやり直す.
- ロックが残ったときの解除は `terraform force-unlock <ロック ID>`(ロック ID はエラー文に出る). 手順は `docs/runbook.md` に書く(P3-R9).

### PR からマージまでの流れ

```
① ブランチで infra/network/locals.tf を直して PR を作る
   |
   v
② terraform-plan.yml
   変更されたパス → network 層
   sa-tf-plan で認証
   terraform init      backend(GCS)に接続し, provider を入れる
   terraform plan      状態と実物とコードを比べて, 差分を plan.txt に書く
   plan.txt を PR にコメントする
   |
   v
③ PR のコメントで plan を読む. 消えるもの(destroy), 作り直すもの(replace)がないか
   |  マージ(main に push される)
   v
④ terraform-apply.yml
   changes ジョブ: 変更されたパス → network 層
   apply ジョブ: Environment「production」で止まる → 承認する
   sa-tf-network で認証
   terraform init
   terraform apply -auto-approve
   |
   v
⑤ GCP が変わり, 状態(network/default.tfstate)が更新される
```

- ③で読んだ plan と④の apply は別の実行. 間に誰かが手で変更すると, apply の結果が plan とずれる. 1人で作業している間は許容し, E5 で「apply の直前の plan を承認する」形に直すかを決める.

### 手元から apply する場面

| 場面 | 理由 |
|---|---|
| WIF と CI 用の SA を作る最初の1回(bootstrap 層) | CI が GCP に入る入口がまだないため |
| CI が壊れて直せないとき | 例: WIF の設定を誤って, CI が認証できなくなった. 直したら CI に戻す |

それ以外は PR と CI を通す. 第5部の配送経路(Day 38)以降は, main への変更をすべて PR 経由にする.
