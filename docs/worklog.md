# 作業ログ

## 2026-12-03

### PR1-R1 ドメイン取得

- `gtpyard.com` を保有(Cloudflare Registrar, 1年, 自動更新 ON).
- DNS は Cloudflare(`leo` / `sureena.ns.cloudflare.com`).
- Email Routing の MX, SPF, DKIM は設定済み. catch-all 転送の動作確認は未実施.

### PR1-R2〜R4 Cloud Identity と組織

- Cloud Identity Free に申し込み, TXT レコードで `gtpyard.com` の所有を確認した.
- 組織 `gtpyard.com` ができた. 組織 ID は `119542581867`, お客様 ID は `C01mflkue`.
- 特権管理者は `admin@gtpyard.com`. IAM で組織の管理者を直接付けた(緊急用として残す).
- 特権管理者の2段階認証(PR1-R3)の状況は, このログには記録していない.

```
$ gcloud organizations list
DISPLAY_NAME  ID            DIRECTORY_CUSTOMER_ID
gtpyard.com   119542581867  C01mflkue
```

### PR1-R5 ユーザーとグループ

権限は人ではなくグループに付ける. 人が入れ替わってもメンバーの変更だけで済む.

#### ユーザー

管理コンソール(`admin.google.com`)で作成.

| アドレス | 用途 |
|---|---|
| `ops@gtpyard.com` | 日常の作業 |
| `tenant-a-tester@gtpyard.com` | テナントAの利用者(D27, D28 の検証用) |
| `tenant-b-tester@gtpyard.com` | テナントBの利用者(同上) |
| `unprivileged-tester@gtpyard.com` | 権限なしの利用者(同上) |

#### グループ

`gcloud identity groups create --group-type=security` でセキュリティグループとして作成.

| グループ | 説明 | メンバー |
|---|---|---|
| `gcp-org-admins@` | 組織管理者 | `ops@` |
| `gcp-billing-admins@` | 課金管理者 | `ops@` |
| `gcp-data-engineers@` | データエンジニア | `ops@` |
| `tenant-a-users@` | テナントAの利用者 | `tenant-a-tester@` |
| `tenant-b-users@` | テナントBの利用者 | `tenant-b-tester@` |
| `gcp-unprivileged@` | 権限なし | `unprivileged-tester@` |

- 作成時に `admin@` が OWNER として自動で入ったので, 全グループから外した. メンバーは上の表のとおり.

```yaml
# gcloud identity groups describe gcp-org-admins@gtpyard.com --format="yaml(displayName,description,labels)"
description: 組織管理者
displayName: gcp-org-admins
labels:
  cloudidentity.googleapis.com/groups.discussion_forum: ''
  cloudidentity.googleapis.com/groups.security: ''
```

```
$ gcloud identity groups memberships list --group-email=tenant-a-users@gtpyard.com \
    --format="table(preferredMemberKey.id,roles[].name.list())"
ID                           NAME
tenant-a-tester@gtpyard.com  MEMBER
```

### PR8 gcloud の構成

| 構成 | アカウント | 用途 | 設定 |
|---|---|---|---|
| `admin` | `admin@gtpyard.com` | 初期設定のときだけ | `billing/quota_project = gtp-seed-aoyc` |
| `daily` | `ops@gtpyard.com` | ふだんの作業 | なし |

- `gcloud config configurations activate <構成>` で切り替える.
- ADC(`gcloud auth application-default login`)は `ops@gtpyard.com` で作成. Terraform は gcloud の構成ではなく ADC を使う. ADC は端末に1つだけ.

```
$ gcloud config configurations list
NAME     IS_ACTIVE  ACCOUNT            PROJECT
admin    True       admin@gtpyard.com
daily    False      ops@gtpyard.com
```

### PR1-R6 組織 IAM の整理

- 組織を作ると, `domain:gtpyard.com`(テスト用ユーザーを含む全員)にプロジェクト作成者と請求先アカウント作成者が付く. 最小権限にするため, これを外した.
- 先に, `gcp-org-admins@` に組織の管理者とプロジェクト作成者を, `gcp-billing-admins@` に請求先アカウント作成者を付けた. そのあと `domain:` から外した. 逆の順にすると, 外した時点で誰も作れなくなる.

| ロール | メンバー |
|---|---|
| 組織の管理者(`roles/resourcemanager.organizationAdmin`) | `group:gcp-org-admins@`, `user:admin@` |
| プロジェクト作成者(`roles/resourcemanager.projectCreator`) | `group:gcp-org-admins@` |
| 請求先アカウント作成者(`roles/billing.creator`) | `group:gcp-billing-admins@` |

```yaml
# gcloud organizations get-iam-policy 119542581867 --format=yaml
bindings:
- members:
  - group:gcp-billing-admins@gtpyard.com
  role: roles/billing.creator
- members:
  - group:gcp-org-admins@gtpyard.com
  - user:admin@gtpyard.com
  role: roles/resourcemanager.organizationAdmin
- members:
  - group:gcp-org-admins@gtpyard.com
  role: roles/resourcemanager.projectCreator
etag: BwZht8eWpCY=
version: 1
```

- `domain:` を含むバインディングは残っていない(`jq` での確認の出力が空).

### PR2 課金アカウント

- `ops@` で無料トライアルを開始し, 有料アカウントに切り替えた. 課金アカウント ID は `013113-E878D8-5A9308`.
- 組織 `119542581867` の配下にある(`parent: organizations/119542581867`).
- 課金アカウント管理者は `ops@`(作成者)と `gcp-billing-admins@`.

```yaml
# gcloud billing accounts get-iam-policy 013113-E878D8-5A9308
bindings:
- members:
  - group:gcp-billing-admins@gtpyard.com
  - user:ops@gtpyard.com
  role: roles/billing.admin
```

### PR7 seed プロジェクトと課金の設定

| 項目 | 値 |
|---|---|
| プロジェクト | `gtp-seed-aoyc`(表示名 `seed`). 組織 `119542581867` の直下. `bootstrap` フォルダができたら移す |
| オーナー | `admin@`(作成者), `gcp-org-admins@` |
| 課金 | `013113-E878D8-5A9308` に紐づけ済み |
| 有効にした API | Cloud Identity, Resource Manager, BigQuery, BigQuery Data Transfer, Pub/Sub, Billing Budgets, Cloud Billing |
| 用途 | Terraform の状態や課金エクスポートなどの置き場所(03-global-rules). gcloud の `admin` 構成の quota project |

- 後で `terraform import` する. BigQuery や Logging などの API は作成時から有効になっていた.

#### 課金データのエクスポート

- データセット `billing_export`(asia-northeast1)に, 標準の使用料金, 詳細な使用料金, 料金の3種を出す.
- 料金のエクスポートは, 転送設定 `Pricing BigQuery Transfer` として作られた.
- テーブルができるまで最大1日かかる. 2026-12-04 に `bq ls gtp-seed-aoyc:billing_export` で確認する.

#### 予算

| 項目 | 値 |
|---|---|
| 名前 | `monthly`(予算 ID `4749153b-ada7-4f7c-b1af-8d5f6d4664a1`) |
| 金額 | 30,000 JPY/月(総額の上限は12月〜3月で 120,000 円) |
| 閾値 | 実績 50%, 80%, 100%. 予測 100% |
| 通知 | 課金アカウント管理者へのメール, Pub/Sub トピック `budget-alerts`(seed) |

- C1-R2 のトピック名は `billing-alerts`. C1 で予算を Terraform に移すときに合わせる.

#### 組織ポリシーの一時的な解除

- 予算に Pub/Sub の通知を付けると, Google のサービスアカウント `billing-budget-alert@system.gserviceaccount.com` にトピックの権限が付く. 組織ポリシー `iam.allowedPolicyMemberDomains`(許可は `C01mflkue` だけ)がこれを拒否した.
- `admin@` に組織ポリシー管理者を付け, seed だけ `allValues: ALLOW` にして予算を作り, そのあと seed の設定を消して組織の設定に戻した.
- 料金のエクスポートの保存エラー(サーバーエラー)も, 同じ組織ポリシーが原因だった可能性がある. 転送設定は最終的に作られている.
- P4 で, Google のサービスアカウントだけを例外にする方法(`iam.managed.allowedPolicyMembers`)を検討する.

#### BigQuery の走査量の上限(seed)

| 割り当て | 値 |
|---|---|
| Query usage per day(プロジェクト) | 204,800 MiB(200 GiB)/日 |
| Query usage per day per user | 102,400 MiB(100 GiB)/日 |

- 初期値はプロジェクトが 200 TiB/日, ユーザーは無制限だった. コンソールの「割り当てを編集」が押せなかったので, `gcloud alpha services quota update` で設定した.

### PR3 プロジェクト数の上限

- 2026-12-03 に, 課金アカウント `013113-E878D8-5A9308` の上限引き上げ(20件)を申請した. 返事は `ops@` 宛てに届く.

### PR5 モデル API

- `docs/adr/0002-coding-agent-model.md` に下書きの枠を作った. 中身は devtools プロジェクト(P1)ができてから埋める.

### PR6 GPU

- M15, M16 に取り組む. P1 で platform プロジェクトを作ったあと, asia-northeast1 の Spot GPU(L4 または T4)の割り当てを申請する.

### 作業前の設定(P1, P2)

- `gcp-org-admins@` に組織のフォルダ管理者(`roles/resourcemanager.folderAdmin`)を付けた. P1 でフォルダを作るため.
- ADC の quota project を `gtp-seed-aoyc` にした. Terraform から API を呼ぶときに使う.

```
$ gcloud organizations get-iam-policy 119542581867 \
    --flatten=bindings --filter="bindings.role:folderAdmin" --format="value(bindings.members)"
group:gcp-org-admins@gtpyard.com
$ grep quota_project_id ~/.config/gcloud/application_default_credentials.json
  "quota_project_id": "gtp-seed-aoyc",
```

### ディレクトリ構成(DL1)

- 提出用のリポジトリは分けず, このリポジトリに `05-deliverables.md` の構成でディレクトリを作った. 中のファイルは明日から書く.
- 空のディレクトリには `.gitkeep` を置いた. `.gitignore` は `*.tfstate`, `.terraform/`, 鍵の `*.json` を除外済み.

```
infra/{bootstrap,network,platform,data,modules}/
generator/ schemas/ pipelines/ dataform/ dags/
k8s/ agents/ ml/ tools/ .github/
docs/{adr,evidence,architecture}/
```

### 決めた名前(P1, P2)

詳細は `docs/runbook.md` の「決めた名前」.

| 項目 | 値 |
|---|---|
| 状態バケット | `gtp-seed-aoyc-tfstate`(asia-northeast1, バージョニング有効) |
| 状態のプレフィックス | `bootstrap` / `network` / `platform` / `data` |
| フォルダ | `bootstrap`, `platform`, `data`, `devtools`, `external` |
| プロジェクト ID | `gtp-<名前>-aoyc`. 接尾辞は固定(作り直さない方式) |
| Terraform 用 SA | `sa-tf-<層>` |

### 次にやること

- 2026-12-04 は Day 01 の残り(P2 bootstrap 層, P1 フォルダ, リポジトリの骨組み)から始める.
- 同日に `bq ls gtp-seed-aoyc:billing_export` で課金エクスポートのテーブルを確認する.
- 未確認: `admin@` の2段階認証, GitHub 組織の2FA必須.

## 2026-12-05

### seed の役割と他のプロジェクトとの関係

seed は, 他のすべてのプロジェクトを作り, 管理するための土台のプロジェクト. seed 自体ではデータ処理やアプリを動かさず, 基盤全体を管理する道具と記録を置く. 7プロジェクトの1つで, フォルダは `bootstrap`, VPC Service Controls の境界の外.

#### seed に置くもの(03-global-rules)

| 置くもの | 用途 | 時期 |
|---|---|---|
| Terraform の状態(`gtp-seed-aoyc-tfstate`) | 4層すべての状態を置く | 2026-12-05 作成 |
| 課金エクスポート(`billing_export`) | 全プロジェクトの費用を BigQuery で分析する | 2026-12-03 |
| 予算(`monthly`), トピック(`budget-alerts`) | 使いすぎの警告 | 2026-12-03. Terraform への取り込みは未 |
| CI の ID 連携(Workload Identity 連携) | GitHub Actions が鍵なしで GCP を操作する入口(P3) | Day 04 |
| Cloud KMS の鍵 | 他のプロジェクトのデータを暗号化する(P6) | Day 06 |
| ログ集約 | 全プロジェクトのログを集める(P10) | Day 20 ごろ |

#### 他のプロジェクトとの関係

```
                      seed(土台)
       ┌─────────────────┼──────────────────┐
  Terraform の状態     暗号鍵(KMS)        ログ集約
  CI の入口                │                  ↑
       │                   ↓ 暗号化に使う       │ ログが集まる
       ↓ 作る・変える
  net-host  platform  data-proc  data-lake  devtools  external
  (ネットワーク)(GKE)  (処理)    (保存)     (開発)    (擬似オンプレ)
```

- 他のプロジェクトは実際の仕事(データを流す, 保存する, アプリを動かす)をする. seed はそれらを作る, 守る, 見張る.
- 管理の道具を管理される対象と同じプロジェクトに置くと, 対象を作り直すときに道具(状態など)まで消える. そのため seed を分けている.

#### seed だけの扱い

- 最初に手作業(gcloud)で作った. 状態の置き場所がないと Terraform を始められないため. 2026-12-05 に `module.seed`(`infra/modules/project`)へ `terraform import` で取り込んだ.
- 2026-12-05 に組織の直下から `bootstrap` フォルダ(`620961664340`)へ移した(Terraform の `folder_id` で移動).
- 削除保護をかける(`deletion_policy = "PREVENT"`, P1-R10). X10 の全体の作り直しでも seed は残す.
- 権限, 組織ポリシーの例外, VPC SC の境界でも他から切り離す. 詳細は `docs/GCP.md` の「フォルダによる権限の切り分けについて」.

```
$ gcloud projects describe gtp-seed-aoyc --format="value(parent)"
id=620961664340;type=folder
```
