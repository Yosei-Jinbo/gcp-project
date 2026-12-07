# Runbook

## 1. 前提

### 道具とバージョン(PR8-R3、2026-12-03 時点)

| 道具 | バージョン | 入れ方 |
| --- | --- | --- |
| gcloud CLI | 594.0.1 | apt(packages.cloud.google.com) |
| gke-gcloud-auth-plugin | v37.0.0 | apt(google-cloud-cli-gke-gcloud-auth-plugin) |
| Terraform | 1.17.3 | tfenv(`.terraform-version` で固定) |
| kubectl | v1.35.11 | snap |
| Go | 1.27.4 | snap |
| Python | 3.10.12 | OS 標準 |
| Java | OpenJDK 11.0.33 | apt |
| Docker | 29.1.3 | apt |
| jq | 1.6 | apt |
| gh | 2.106.0 | apt |

### 値の置き場所

| 値 | 置き場所 | 秘密か |
| --- | --- | --- |
| 組織 ID(`org_id`) | `119542581867` | 秘密ではない |
| お客様 ID(Cloud Identity) | `C01mflkue` | 秘密ではない |
| 課金アカウント ID(`billing_account`) | `013113-E878D8-5A9308` | 秘密ではない |
| seed プロジェクト ID | `gtp-seed-aoyc` | 秘密ではない |
| 予算 ID | `4749153b-ada7-4f7c-b1af-8d5f6d4664a1` | 秘密ではない |

### 決めた名前(P1, P2, 2026-12-03)

| 項目 | 値 | 根拠 |
| --- | --- | --- |
| 状態バケット | `gtp-seed-aoyc-tfstate`(asia-northeast1, バージョニング有効, 均一なアクセス制御) | Day 01, R8 のバケット命名 |
| 状態のプレフィックス | `bootstrap` / `network` / `platform` / `data` | P2 |
| フォルダ | `bootstrap`, `platform`, `data`, `devtools`, `external` | P1 |
| プロジェクト ID | `gtp-<名前>-aoyc`. 接尾辞は固定(作り直さない方式) | 03-global-rules のプロジェクト ID |
| Terraform 用 SA | `sa-tf-<層>`(例: `sa-tf-network`) | R8 の SA 命名 |
| リポジトリ | このリポジトリ(`~/gcp-project`)に `infra/` などを置く. 提出用リポジトリは分けない | |

### 作業前の設定(P1 の前に1回だけ)

```bash
# 1. gcp-org-admins@ にフォルダ管理者を付ける(フォルダ作成に必要)
gcloud config configurations activate admin
gcloud organizations add-iam-policy-binding 119542581867 \
  --member=group:gcp-org-admins@gtpyard.com \
  --role=roles/resourcemanager.folderAdmin --condition=None

# 2. Terraform が使う ADC の quota project を seed にする
gcloud config configurations activate daily
gcloud auth application-default set-quota-project gtp-seed-aoyc

# 確認
gcloud organizations get-iam-policy 119542581867 \
  --flatten=bindings --filter="bindings.role:folderAdmin" --format="value(bindings.members)"
grep quota_project_id ~/.config/gcloud/application_default_credentials.json
```

## 2. 初回だけの手作業

手作業で行った操作を、行った順にすべて記録する。Terraform に取り込んだら「取り込み」列に記入する。

| 日付 | 要件 | 操作 | 方法(コンソール / gcloud) | 取り込み |
| --- | --- | --- | --- | --- |
| 2026-12-03 | PR8 | 作業端末に道具を入れた | apt / snap / tfenv | 対象外 |
| 2026-12-03 | PR4 | GitHub 組織 `test-0107`(Free)を作成 | GitHub 画面 | 対象外| 2026-12-03 | PR1 | ドメイン `gtpyard.com` を取得(1年、自動更新 ON)、Email Routing の catch-all を設定 | Cloudflare 画面 | 対象外 |
| 2026-12-03 | PR1 | Cloud Identity Free 申込、TXT で所有確認、特権管理者 `admin@` を作成 | コンソール | 対象外 |
| | PR1 | 特権管理者の 2段階認証 | 管理コンソール | 対象外 |
| 2026-12-03 | PR1 | `admin@` に組織の管理者を直接付与(緊急用) | コンソール | |
| 2026-12-03 | PR1 | ユーザー4人(`ops@`、テスト用3人)の作成 | 管理コンソール | 対象外 |
| 2026-12-03 | PR8 | gcloud の構成 `admin` / `daily` と ADC(`ops@`)を作成 | gcloud | 対象外 |
| 2026-12-03 | PR7 | seed `gtp-seed-aoyc` を組織直下に作成、Cloud Identity API を有効化 | gcloud | `terraform import` 予定 |
| 2026-12-03 | PR1 | グループ6つの作成(セキュリティグループ) | gcloud | |
| 2026-12-03 | PR1 | 組織 IAM の整理(domain の Project Creator / Billing Account Creator 削除) | gcloud | |
| 2026-12-03 | PR7 | seed のオーナーに `gcp-org-admins@` を付与 | gcloud | |
| 2026-12-03 | PR2 | 課金アカウント作成(`ops@`、無料トライアル)、有料化、組織配下の確認、`gcp-billing-admins@` に課金管理者を付与 | コンソール / gcloud | 対象外 |
| 2026-12-03 | PR7 | seed に課金を紐づけ、API(BigQuery、Data Transfer、Pub/Sub、Budgets、Billing)を有効化 | gcloud | `terraform import` 予定 |
| 2026-12-03 | PR7 | データセット `billing_export`(asia-northeast1)を作成 | bq | C2 で取り込み予定 |
| 2026-12-03 | PR7 | 課金データの BigQuery エクスポート(標準、詳細、料金) | コンソール | 対象外(API なし) |
| 2026-12-03 | PR7 | `admin@` に組織ポリシー管理者を付与 | gcloud | |
| 2026-12-03 | PR7 | seed の `iam.allowedPolicyMemberDomains` を一時的に解除し、予算の作成後に戻した | gcloud | 対象外 |
| 2026-12-03 | PR7 | 予算 `monthly`(30,000 JPY、実績 50/80/100%、予測 100%)と Pub/Sub トピック `budget-alerts` | gcloud | C1 で取り込み予定 |
| 2026-12-03 | PR7 | BigQuery 走査量の上限(seed: 200 GiB/日、ユーザーあたり 100 GiB/日) | gcloud | C3 で取り込み予定 |
| 2026-12-03 | PR3 | プロジェクト数の上限引き上げ申請(20件) | 申請フォーム | 対象外 |
| 2026-12-03 | P1 | `gcp-org-admins@` にフォルダ管理者を付与 | gcloud | P4 で取り込み予定 |
| 2026-12-03 | P2 | ADC の quota project を `gtp-seed-aoyc` に設定 | gcloud | 対象外 |
| 2026-12-05 | N2 | `gcp-org-admins@` に共有 VPC 管理者(`roles/compute.xpnAdmin`)を組織で付与 | gcloud | P4 で取り込み予定 |
| 2026-12-06 | PR3 | 上限引き上げの確認依頼に応じて 10,000 円を前払い(クレジットとして今後の料金に充当) | コンソール | 対象外 |
| | PR6 | GPU 割り当て申請(取り組むと決定。P1 のあと platform で申請) | コンソール | 対象外 |PR7 | 予算と予算アラート(50/80/100%) | gcloud | C1 で取り込み予定 |
| | PR7 | BigQuery 走査量の上限(seed) | コンソール | C で取り込み予定 |
| | PR3 | プロジェクト数の上限引き上げ申請 | 申請フォーム | 対象外 |

## 3. ゼロからの構築

### 3.1 bootstrap 層(状態バケットの作成と状態の移行)

**手元からの apply はこの1回だけ**(P2-R2)。状態バケットがまだないため、最初だけローカル状態で apply し、そのあと状態を GCS に移す。以降の apply は CI(P3)から行う。

前提: gcloud の構成 `daily` と ADC(`ops@`、quota project `gtp-seed-aoyc`)があること(1. 前提)。

```bash
gcloud config configurations activate daily

# 1. infra/bootstrap/versions.tf の backend "gcs" ブロックをコメントアウトした状態で、ローカル状態で作る
terraform -chdir=infra/bootstrap init
terraform -chdir=infra/bootstrap plan      # + create が状態バケットだけであることを確認
terraform -chdir=infra/bootstrap apply

# 2. backend "gcs" ブロックのコメントを外し、状態を GCS に移す
terraform -chdir=infra/bootstrap init -migrate-state   # 「コピーするか」に yes

# 3. 確認
gcloud storage ls gs://gtp-seed-aoyc-tfstate/bootstrap/   # default.tfstate がある
terraform -chdir=infra/bootstrap plan                     # No changes(+ create が出たら apply しない)

# 4. 手元に残った古い状態を消す
rm infra/bootstrap/terraform.tfstate infra/bootstrap/terraform.tfstate.backup
```

- 状態バケットがない状態で backend を有効にして `init` すると 404 で失敗する(手順 1 を飛ばした場合)。

## 4. 毎日の起動

## 5. 毎日の破棄

## 6. 全体の破棄と再構築

## 7. 生成器の実行と正解との比較

## 8. 障害時の最低限の対応

## 9. 後半の運用

## 10. 変更履歴

| 日付 | 内容 |
| --- | --- |
| 2026-12-03 | 初版。前提と初回だけの手作業の表を作成 |
| 2026-12-05 | 3.1 bootstrap 層の構築手順(手元からの apply と状態の移行)を追加 |
