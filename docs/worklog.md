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

### 7プロジェクトの役割と境界の設計判断(P1, Day 02 の前に整理)

#### 用語: 「境界」は VPC ではない

- ここでいう境界は VPC Service Controls のサービス境界(N11). プロジェクトの集まりを API のレベルで囲い, 境界の外とのデータのやり取りを拒否する.
- VPC(ネットワーク)とは別のもの. 例えば data-lake は VPC を持たないが, 境界の内側にいる. 境界は「どのプロジェクトの API とデータの間でやり取りしてよいか」を決める.
- 境界の作成は N11(Day 10 ごろ), 強制モードは関門3(2027-01-06). P1 では, 境界の内か外かをフォルダとラベル(`boundary`)で表すだけにする.

#### 7プロジェクトの役割

| プロジェクト | フォルダ | 役割 | 主に置くもの | 境界 | VPC |
|---|---|---|---|---|---|
| seed | bootstrap | 土台. 他のプロジェクトを作り, 守り, 見張る | Terraform の状態, CI の ID 連携, KMS, ログ集約, 課金エクスポート | 外 | なし |
| net-host | platform | ネットワークの持ち主. VPC を1か所で管理し, 他に貸す | Shared VPC, Cloud Router, HA VPN, NAT, DNS, ファイアウォールポリシー | 内 | Shared VPC ホスト |
| platform | platform | アプリを動かす | GKE, S2 の生成器, 配信 API, 推論サーバ, Cloud SQL | 内 | サービス(net-host の VPC を借りる) |
| data-proc | data | データを処理する(計算) | Pub/Sub, Kafka, Dataflow, Spark, Airflow, Datastream, 学習 | 内 | サービス(同上) |
| data-lake | data | データを保存する | Cloud Storage, BigQuery, Bigtable, Knowledge Catalog, モデルの成果物 | 内 | なし(マネージドサービスだけ) |
| devtools | devtools | 開発の自動化. エージェントと CI を動かす | エージェント用 GKE, Renovate, CI の実行環境 | 外 | 独自 VPC |
| external | external | 組織の「外」の役. 擬似オンプレと外部の利用者 | 擬似オンプレ VPC, 外部利用者 VPC, 共有データの受け手 | 外 | 独自 VPC(2つ) |

#### 判断1: プロジェクトを役割ごとに分ける

- IAM, 課金, 組織ポリシーはプロジェクト(とフォルダ)単位で効く. 役割ごとに分けると, 権限と費用を役割ごとに切り分けられる.
- 1つのプロジェクトを作り直したり壊したりしても, 他への影響が小さい.

#### 判断2: 処理(data-proc)と保存(data-lake)を分ける

- ジョブを動かす側とデータを持つ側を分けると, 「どの SA がどのデータに触れてよいか」をプロジェクトをまたぐ IAM で明示する必要が出る. 黙っていても届く権限がなくなる(課題書で意図的とされている).
- 費用も「計算」と「保存・走査」に分かれ, X5(費用の配賦)で見やすくなる.
- 処理側を消して作り直しても(毎日の破棄, X10), データは data-lake に残る.

#### 判断3: データを扱う4つ(net-host, platform, data-proc, data-lake)を境界の内側に置く

- IAM が正しくても, 盗まれた認証情報や設定の誤りで, データが境界外のプロジェクトへコピーされる経路は残る. 境界はその経路を API の段階で拒否する(合格条件「持ち出しの拒否」).
- **net-host を内側に入れる理由**: 擬似オンプレから HA VPN 経由で来た API 呼び出しは, VPN トンネルを持つ net-host のネットワークから来たものとして扱われる. net-host が外にあると, 擬似オンプレからの publish(S1)が境界外からの呼び出しとして拒否される. N11 のドライランで実際に確かめる.
- data-lake は VPC を持たないが, データの本体なので内側に入れる(境界は API の囲いであり, ネットワークの囲いではない).

#### 判断4: seed, devtools, external を境界の外に置く

| プロジェクト | 外に置く理由 |
|---|---|
| seed | 境界を含む全体を Terraform で管理する側. 境界の内に入れると, 境界の設定を誤ったときに CI(インターネット上の GitHub Actions)から状態バケットに届かず, 直す手段もなくなる. 管理の道具は管理される対象の外に置く |
| devtools | エージェントは GitHub, モデルの API, パッケージレジストリと通信し, 外部のコードを扱う. 侵害されてもデータ基盤に届かないように外に置く(E14). データ基盤へは S6 を書き込む ID だけを上りルールで通す |
| external | 擬似オンプレと外部の利用者は, 定義上, 組織の信頼の外にいる. 持ち出しの拒否を確かめるときの「持ち出し先」にもなる(境界内のテーブルを external のバケットへ書き出すと拒否される) |

#### 判断5: フォルダを境界の内外にそろえる

- 内側は platform フォルダと data フォルダ, 外側は bootstrap, devtools, external フォルダに分かれる. フォルダの IAM, 組織ポリシー, 階層型ファイアウォールを境界の内外で別々に効かせられる.

#### 判断6: Shared VPC に入れるのは platform と data-proc だけ(N2-R1)

- VM, GKE, Dataflow のワーカーなど, VPC の中で計算するのはこの2つだけ. ネットワークは net-host が1か所で管理し, 2つに貸す.
- data-lake は VPC を使うリソースを持たないので紐づけない.
- devtools と external は独自の VPC にする. external は擬似オンプレとして HA VPN でつなぐ相手なので, 別のネットワークでなければならない. devtools はエージェントがデータ基盤のネットワークに届かないように分ける.

#### 境界を越えてよい経路(これ以外は拒否する, 03-global-rules)

| 向き | 経路 |
|---|---|
| 外 → 内 | 擬似オンプレ → HA VPN → restricted VIP → Pub/Sub, Cloud Storage(N3, N4) |
| 外 → 内 | CI の ID(seed の WIF)→ 各 API(N11) |
| 外 → 内 | S6, S7 を書き込む ID → Pub/Sub(後半) |
| 内 → 外 | BigQuery Sharing で external の購読者にマート (a) を共有(D26) |
| 外 → 内(ネットワーク) | external の利用者 VPC → PSC → 配信 API(N7) |

#### 未決と後で確かめること

- seed の KMS 鍵を境界内のサービスが使う(P6)と, 境界を越える. 下りルールで通すか, 鍵を境界内に置き直すかを N11 で決める.
- ログ集約(seed)へのログ送信と, 手元の端末からの調査(端末は境界外)の扱いも N11 で決める.
- Artifact Registry を境界の内と外のどちらに置くかは第5部で決める.
- この判断は `docs/adr/0101-project-and-folder-layout.md` に ADR として書く.

### プロジェクト作成モジュールを先に仕上げる(P1, Day 02 の②)

モジュール(`infra/modules/project/`)は7プロジェクト共通の型. 全プロジェクトに必要な決まりは型に入れ, 書き忘れを防ぐ. 6プロジェクトを作る前に型を仕上げる(後から直すと7つ全部に影響する).

```
           infra/modules/project/(型)
                     │
   ┌──────┬──────┬───┴───┬──────┬──────┬──────┐
  seed  net-host platform data-proc data-lake devtools external
```

#### 既定の SA を無効にする(P1-R6)

```
SA を書き忘れる(GKE のノード, Dataflow のジョブ)
      ↓
既定の SA(<番号>-compute@...)で黙って動く
      ↓
・ログで誰がやったか区別できない(全部同じ ID)
・権限を足すと, そのプロジェクトで動く全部に効く

無効にすると → 書き忘れた時点でエラーになり, その場で気づける(P5 を仕組みで守る)
```

- 変数 `default_service_account_action` で, プロジェクトごとに「する / しない」を選ぶ.
  - data-lake: Compute Engine API を使わず, 既定の SA がないので「しない」.
  - seed: 手作業で作って取り込んだものなので, 今は触らない.
  - 残りの5つ: DISABLE.

### IP 計画の決定(N1, Day 02 の系統B)

詳細は `docs/ip-plan.md`. 後続の資料(N3〜N9)が参照する値(10.10.8.50, 192.168.1.10 など)を変えないよう, 課題のたたき台を土台にし, 大きさは計算で決め直した.

#### 全体の地図

```
RFC1918 を役割ごとに丸ごと分ける(VPN でつないでも経路がぶつからない)

10.0.0.0/8  GCP ─────────────────────────────────────────────┐
│ vpc-host(net-host, Shared VPC)                               │
│  東京 10.10.0.0/16                                            │
│   ├ snet-tyo-gke       10.10.0.0/22   GKE ノード ← Day 02    │
│   │   ├ pods           10.20.0.0/18   (64ノード × 110 Pod)    │
│   │   └ services       10.30.0.0/20                           │
│   ├ snet-tyo-dataflow  10.10.4.0/22   Dataflow ワーカー       │
│   ├ snet-tyo-general   10.10.8.0/24   DNS 受信, VM, SQL の PSC │
│   ├ snet-tyo-proxy     10.10.16.0/23  内部 LB                 │
│   ├ snet-tyo-psc-nat   10.10.20.0/24  サービスアタッチメント  │
│   └ (予約)             10.10.21〜31   netattach, GKE CP, 追加 │
│  大阪 10.11.0.0/16  general / dataflow / proxy(D34)          │
│  予約 10.12.0.0/14                                            │
│  PSC エンドポイント 10.255.255.10(どのサブネットにも含めない)│
│ vpc-devtools(devtools, 後半) 10.40〜10.42                     │
└──────────────────────────────────────────────────────────────┘
192.168.0.0/16  擬似オンプレ(external の vpc-onprem)
   └ 192.168.0.0/20 を広告. 中に snet-onprem-tyo 192.168.1.0/24
172.16.0.0/12   外部利用者(external の vpc-consumer)
   └ snet-consumer-tyo 172.20.0.0/24

GCP の外: restricted VIP 199.36.153.4/30, DNS 転送元 35.199.192.0/19,
          BGP 169.254.0.0/30, 169.254.0.4/30, ASN 64512(GCP)/ 64513(擬似オンプレ)
```

#### 決めたこと

| 項目 | 決定 | 理由 |
|---|---|---|
| 大きな分け方 | 10/8 = GCP, 192.168/16 = 擬似オンプレ, 172.16/12 = 外部利用者 | 重ならないので, VPN の経路もログの読み取りも混乱しない |
| 10/8 の中 | 用途ごとに /16 の箱を決め, 中は必要な分だけ使う | 2番目のオクテットで用途が分かる. 足すときは同じ箱の続きを使う |
| GKE の Pod | /18(たたき台は /16) | 64ノード × /24 = /18 で足りる. 足りなくなったら追加の Pod 範囲で 10.20.64.0/18 を足せる |
| GKE の Service | /20 | 必要なのは約 250. 余裕を大きく取り, 作り直しを避ける |
| GKE コントロールプレーン | 10.10.24.0/28 を予約 | たたき台の 172.16.0.0/28 は外部利用者の範囲と重なるので, 10/8 の中に移した |
| devtools | 10.40〜10.42 を予約 | データ基盤とはつながないが, 後から方式を変えても作り直さずに済むよう重ねない |
| 載せないもの | PSA 用, Datastream のピアリング用 | VPC ピアリングを作るので, 合格条件 ac13 に反する |
| サブネット名 | `snet-<リージョン>-<用途>` | 第2部の要件がこの名前で書かれている. R8 の `sn-gke-an1` とは違うが, 第2部に合わせる |

- 重なりの確認: 計画表の行どうしは, 意図した内包(onprem 集約の中の snet-onprem-tyo)以外に重ならない. スクリプトで確認するときは, 「1. 大きな分け方」の要約表(親の範囲)を読み飛ばす.
- Day 02 で実際に作るのは snet-tyo-gke(とセカンダリ2つ)だけ. 残りは後日 `locals.tf` に足す.

### 層の間の値の受け渡し(P2, Day 02 の系統B ③)

network 層は platform や data-proc のプロジェクト ID を使う. ID を直書きせず, bootstrap 層の出力(outputs)を読む.

```
bootstrap 層                    state(GCS)                     network 層
┌──────────────┐  apply で書く  ┌─────────────────────┐ 読む  ┌──────────────────────────┐
│ outputs.tf    │──────────────→│ bootstrap/            │─────→│ data "terraform_remote_   │
│ project_ids   │               │  outputs:             │       │   state" "bootstrap"      │
│ project_numbers│              │   project_ids = {...} │       │ local.projects["platform"]│
└──────────────┘               └─────────────────────┘       └──────────────────────────┘
```

- 他の層から読めるのは state の outputs だけ. resources はその層の中の記録.
- 値の出どころが1か所になる. ID を変えても(X10 の再構築など), network 層は新しい値を読む.
- `project_numbers` は Day 04 でサービスエージェント(`service-<番号>@...`)に権限を付けるときに使う.

#### `apply -refresh-only` で出力だけを書く

outputs は apply のときに state へ書かれる. 課金の上限で普通の apply は失敗するので, 今は `-refresh-only` を使う.

| | `apply` | `apply -refresh-only` |
|---|---|---|
| リソースを作る・変える・消す | する | しない |
| 実物を読み直して state を更新する | する | する |
| outputs を書く | する | する |
| 課金の上限に当たるか | 当たる | 当たらない |

- 上限が上がって普通の apply ができるようになれば, outputs もそのとき自動で最新になる.

## 2026-12-06

### Day 02 の完了条件の確認

| 完了条件 | 結果 |
|---|---|
| 7プロジェクトが正しいフォルダにある | 確認済み(seed → bootstrap, net-host と platform → platform, data-proc と data-lake → data, devtools → devtools, external → external) |
| Shared VPC に platform と data-proc | 確認済み(`docs/evidence/N2-shared-vpc-associations.txt`) |
| default ネットワークがない | net-host, platform, data-proc は確認済み. devtools, external は課金がなく Compute API を有効にできないため未確認 |

- 課金が付いているのは seed, net-host, platform, data-proc の4つ. data-lake, devtools, external は課金の紐付けに失敗している(課金アカウントのプロジェクト数の上限).
- 確認の途中で gcloud が Compute API の有効化を尋ねてきた. Terraform の外での変更になるので, 次からは `N` と答える(今回は課金がなく失敗し, 何も変わっていない).

### PR3 上限引き上げの確認依頼と前払い

12/03 の申請に対し, 「Action Required」のメールが届いていた. 申請が本物で支払い能力があることを確かめるため, 次のどちらかを求めている.

- 50 USD 相当を前払いし, 決済が完了してから申請フォームを出し直す
- 50 USD 以上の支払いが済んだ, 別の課金アカウントを返信で伝える

この課金アカウントには取引の実績がまだなく, 別の課金アカウントもないので, 前払いを選んだ.

```
12/06 前払い 10,000 円 → 決済の完了を「取引」で確認 → フォームを出し直す → 2 営業日で審査
                                                           → 承認後に bootstrap 層を apply
```

- 50 USD に為替で届かないとやり直しになるので, 多めに 10,000 円にした. 全額がクレジットとして残り, 今後の料金に充てられる(月の予算 30,000 円の中で使い切る見込み).
- 関門1(12/09)までに上限が上がるかはぎりぎり. 課金と関係のない作業(生成器, スキーマ, data-proc のトピック, CI, 組織ポリシー)を先に進める.

## 2026-12-07

### 課金の枠を data-lake に回す(PR3 の承認待ち)

ADC の期限が切れていた(`invalid_rapt`. 組織の Google Cloud のセッションの長さの設定で, 一定時間ごとにログインし直す). `gcloud auth application-default login` でログインし直した.

bootstrap 層を apply すると, 3プロジェクトのうち devtools だけ課金の紐付けに成功した. 上限は 5 で, 空きが 1 つあった. 同時に実行したので, いちばん後で使う devtools が枠を取った.

```
              いつ使うか        課金
data-lake     Day 03(raw)      付ける ← 枠を devtools から移した
external      Day 06(擬似オンプレ) 承認まで外す
devtools      後半(Day 31〜)   承認まで外す
```

- `projects.tf` に `local.billing_pending = ["devtools", "external"]` を足した. ここに入れたプロジェクトは課金, API, 既定の SA の設定をしない(課金がないと API を有効にできないため).
- 課金を外す処理と付ける処理は同時に走るので, 1回目の apply では data-lake が先に失敗した. 2回目で通った.
- 結果は `docs/evidence/P1-billing-links.txt`. bootstrap 層の plan は `No changes` になり, CI でも apply が通る状態になった.
- 承認されたら `billing_pending` を `[]` にして apply する. そのとき devtools と external で Compute API が初めて有効になるので, `default` ネットワークができていないかを確かめる. `auto_create_network = false` はプロジェクトを作るときにしか効かず, `compute.skipDefaultNetworkCreation`(P4)もまだ入っていないため.

### Day 03 の構成

S1 は GPU クラスタのスイッチが記録する, 通信(flow)ごとの転送量と混雑度のレコード. 実データがないので生成器で作り, 同じシードから正解の集計も出す. パイプラインの集計を正解と比べて, 正しさを示す.

```
[手元の端末]
  ① 生成器(Go)
     seed=42 → S1 のイベント列
             → 正解(10 秒ごとの集計)
     出力先はファイルか Pub/Sub を切り替える
        |
        |  publish(⑤ sa-generator の権限を借用する)
        v
[data-proc]
  ③ トピック s1
     ② のスキーマで検査し, 合わないメッセージは拒否する
        |
        |  BigQuery サブスクリプション
        v
[data-lake]
  ④ raw.s1(テーブル)
```

| # | 作業 | 目的 |
|---|---|---|
| ① | 生成器の最小版(S1 の生成, 正解の出力, 出力先の切り替え, 乱れの設定項目の定義) | 正解と比べられるデータの出どころを作る. 乱れの注入は Day 08 |
| ② | S1 のスキーマ(Protobuf)を書き, Pub/Sub に登録する | 形の違うメッセージを入口で拒否する. 生成器もこのスキーマから作った型を使う |
| ③ | data-proc に S1 のトピック | 受け口. 保持, デッドレター, 再試行は Day 13 |
| ④ | data-lake に raw テーブルと BigQuery サブスクリプション | Dataflow を通さない最短経路(D6) |
| ⑤ | 生成器用の SA(publish 権限だけ) | 鍵を作らず, 権限の借用で送る |

- 順番は ② → ① → ③④⑤. 生成器はスキーマから生成した型を使うので, スキーマが先に要る.

## 2026-12-08

### Day 03 ③〜⑤: data 層の apply と直行経路の確認

設計と各ファイルの説明は `docs/data-layer.md`. bootstrap 層で API を 2 つ(seed に iamcredentials, data-proc に iam)有効にし, data 層(`infra/data/`)を初めて apply した.

```
生成器(手元, sa-generator を借用)
   |  publish 445 件(failed=0)
   v
[data-proc] トピック s1-flow-records(スキーマ s1-flow-record, BINARY)
   |  BigQuery サブスクリプション s1-bq-direct-sub(sa-bq-direct で書く)
   v
[data-lake] raw.s1_flow_records_direct: 445 件, event_id の重複なし
```

- 完了条件 2 を満たした. 結果は `docs/evidence/D6-direct-path-count.txt`.
- publish の直後にクエリすると 0 件だった. BigQuery に届くまで数秒〜数十秒かかる. 少し待ってからクエリする.
- proto の int64(マイクロ秒)の event_time は, BigQuery の TIMESTAMP 型の列にそのまま書けた(min_t = 2026-12-01 00:00:01). `docs/data-layer.md` の 13 章の 1 は解決.
- Pub/Sub のサービスエージェントへの権限の付与も通った(13 章の 2 も解決).

### Day 04 の作業内容

ゴールは「CI が鍵なしで plan / apply を回し, 禁止事項が組織ポリシーで作れなくなる」こと.

```
[GitHub Actions]
  PR を作る       → OIDC トークン(repo=Yosei-Jinbo/gcp-project, ref=refs/pull/N/merge)
  main へマージ   → OIDC トークン(ref=refs/heads/main)
        |
        |  属性条件で repo を絞る(P3-R3)
        v
[seed] WIF プール / GitHub プロバイダ
        |
        |-- 任意の ref      → sa-tf-plan を借用(閲覧と状態の読み取り)
        |-- main の push だけ → sa-tf-apply を借用(変更できる)
        v
4 層を bootstrap → network → platform → data の順に plan / apply

[組織] 6 つの制約(P4)
  鍵の作成, 外部 IP, default ネットワーク, ロケーション, 均一なアクセス制御, OS Login

[net-host] サブネット単位の networkUser(N2)
  snet-tyo-gke      → platform の GKE エージェント, cloudservices
  snet-tyo-dataflow → data-proc の Dataflow エージェント(, ワーカー SA)
```

| 要件 | 作るもの |
|---|---|
| P3 鍵なしの CI | `infra/bootstrap/wif.tf`, plan 用と apply 用の SA, ワークフロー |
| P4 組織ポリシー | `infra/bootstrap/org_policies.tf`(と空の `org_policy_exceptions.tf`) |
| N2 Shared VPC の権限 | net-host のサブネット IAM, `roles/container.hostServiceAgentUser`, `docs/network/service-agents.md` |

```
やりたいこと: GitHub Actions が, 鍵なしで, 層ごとの SA を借りて plan / apply する

[GCP 側, infra/bootstrap/]
  1. projects.tf   seed で STS の API を有効にする       → トークン交換の窓口を開ける
  2. wif.tf        プール, プロバイダ, CI 用 SA 4つ      → 「このリポジトリだけ信じる」入口
  3. ci_iam.tf     4つの SA にロールを付ける             → 借りた SA で何ができるか
  4. outputs.tf    プロバイダ名と SA のアドレスを出す    → workflow に書く値を確かめる
        |
        |  手元から1回だけ apply(入口がまだないので CI ではできない)
        v
[GitHub 側]
  5. .gitignore                   auth が作る一時ファイルを除外する
  6. terraform-plan.yml           PR で plan し, 結果をコメントする
  7. terraform-apply.yml          main への push で, 承認を待ってから apply する
  8. wif-deny-test.yml            使い捨てのブランチにだけ置く. 拒否を確かめる
  +  GitHub の画面での設定(Variables, Environment)
        |
        v
[記録]
  9. runbook, worklog, ADR-0104, CICD.md, infra/README.m
```
### P4 組織ポリシーの調査と方針

#### 組織に最初からあった制約

組織を作ったときに Google が自動で付けた制約が 7 つあった(`gcloud resource-manager org-policies list --organization=119542581867`). Terraform の外で作られたもの.

| 制約 | 種別 |
|---|---|
| `iam.managed.disableServiceAccountKeyCreation` | ブール |
| `iam.disableServiceAccountKeyUpload` | ブール |
| `iam.automaticIamGrantsForDefaultServiceAccounts` | ブール |
| `iam.allowedPolicyMemberDomains` | リスト(許可は `C01mflkue` だけ) |
| `storage.uniformBucketLevelAccess` | ブール |
| `compute.managed.restrictProtocolForwardingCreationForTypes` | ブール(パラメータあり) |
| `essentialcontacts.managed.allowedContactDomains` | ブール(パラメータあり) |

- seed で組織ポリシーの API(`orgpolicy.googleapis.com`)が有効になっていなかった. 新しい `gcloud org-policies` と Terraform はこの API を使うので, seed の `activate_apis` に足した(Asset Inventory 用の `cloudasset.googleapis.com` も).
- 鍵の作成禁止は, 要件の `iam.disableServiceAccountKeyCreation`(旧版)ではなく, managed 版で入っていた. 鍵の作成はすでに禁止されている.

#### 要件の6つとの対応

```
要件の6つ
  SA 鍵の作成禁止               → 済(managed 版)  取り込む
  VM の外部 IP 禁止             → なし            新しく作る
  default ネットワークのスキップ → なし            新しく作る
  ロケーションの制限            → なし            新しく作る(最初はドライラン)
  バケットの均一なアクセス制御  → 済              取り込む
  OS Login 必須                 → なし            新しく作る

要件の外で, 最初からあったもの
  鍵のアップロード禁止          → 取り込む(P4-R3 は「有効」で決着)
  既定の SA への自動付与の禁止  → 取り込む(P4-R4 は「有効」で決着)
  ドメインの制限                → 取り込む
  パラメータのある2つ           → API を有効にしたあと, 中身(describe)を見てから決める
```

#### 決めたこと

| 項目 | 決定 | 理由 |
|---|---|---|
| 最初からあった制約 | `import` ブロックで取り込む | コードに書いていない制約が効いていると, 拒否の理由をコードから追えない. 画面で外されても plan で気づける |
| 鍵の作成禁止 | managed 版をそのまま使う | 同じ効果の旧版を重ねても意味がない. 拒否メッセージの制約名が要件と違う点は ADR-0105 に書く |
| ロケーション制限 | 最初は `dry_run_spec`, 違反がなければ `spec` へ | global にしか作れないリソースがあると, 関門1の前日に作業が止まる(P4-R5) |
| 付ける場所 | 組織だけ. 例外は `org_policy_exceptions.tf`(今は空) | 下で上書きしない(P4-R1). 例外はいちばん狭い範囲に付ける |
| apply | CI(sa-tf-bootstrap)から | `orgpolicy.policyAdmin` は sa-tf-bootstrap に付けてある. ops@ に新しくロールを付けずに済む |
| 外部 IP の拒否の確認 | net-host でだけ, gcp-org-admins@ に `compute.instanceAdmin.v1` を一時的に付ける | ops@ はどのプロジェクトのオーナーでもない. IAM で先に拒否されると, 組織ポリシーの確認にならない. 確認後に消す |

#### 拒否の確認のしかた

```
ops@ が外部 IP つきの VM を作ろうとする
   |
   |  1. IAM: VM を作ってよいか      ← 一時的な権限で通す
   |  2. 組織ポリシー: 外部 IP は?  ← ここで拒否されるのを見る
   v
Constraint constraints/compute.vmExternalIpAccess violated → 合格
```

| 確認 | 試す場所 | 期待する結果 |
|---|---|---|
| 鍵の作成 | seed の sa-tf-plan(ops@ は seed のオーナー) | `iam.managed.disableServiceAccountKeyCreation` の違反 |
| 外部 IP つき VM | net-host の snet-tyo-general | `compute.vmExternalIpAccess` の違反. 作れてしまったらすぐ消す |
| us-central1 のバケット | seed | ロケーションの違反. 強制(spec)に移してから試す. ドライランのうちに試すと本当にできてしまう |

#### 進め方(PR の分け方)

```
PR-2  bootstrap: API 2つ, サービスエージェント, outputs
  |   API が有効でないと, 組織ポリシーの plan(読み取り)ができない
  v
(コマンド) gcloud org-policies describe で7つの中身を見る
  v
PR-4  bootstrap: org_policies.tf, import, org_policy_exceptions.tf, 一時的な権限
  v
(コマンド) 鍵と外部 IP の拒否を確かめる
  v
PR-5  bootstrap: ロケーションを強制へ, 一時的な権限を消す(Day 05 の朝でもよい)
  v
(コマンド) ロケーションの拒否を確かめる
```

- 組織ポリシーは, 変えてから効くまで最大で15分ほどかかる. 確認は少し待ってから行う.
- 選択肢と理由は ADR-0105(`docs/adr/0105-org-policy-baseline.md`)にまとめる.

## 2026-12-09

### Day 05 のゴール(関門1)

Day 03 では生成器を手元の端末から動かした. 今日は生成器を外部 IP のない VM に移す. 本番に近い置き場所から送っても, 限定公開の Google アクセスを通って raw まで届くことを示す. ここまでを CI の apply で再現できれば, 関門1の証拠がそろう.

```
[platform] 生成器の VM(外部 IP なし, OS Login)
   |  ホストの snet-tyo-general を使う(Shared VPC)
   |  限定公開の Google アクセスで Pub/Sub へ
   v
[data-proc] トピック s1-flow-records   ← Day 03 でできている
   |  BigQuery サブスクリプション
   v
[data-lake] raw.s1_flow_records_direct ← Day 03 でできている
   |
   v
tools/check_counts: 送った件数 = raw の件数
```

完了条件は, `tasks/schedule/first-half/day-05.md` にある次の3つである.

- VM から送った件数と raw の件数が一致する.
- `gcloud compute instances list --format="value(networkInterfaces[0].accessConfigs)"` が空になる.
- main へのマージで, 4 層の apply が順に成功する.

### Day 05 時点の基盤の全体像

Day 01〜05 で作ったものを3つの見方でまとめる. 1つ目は誰がいて, どの権限で何ができるか, 2つ目は何ができるようになったか, 3つ目はどのファイルの設定と権限の受け渡しで CI/CD が動くかである. 「予定」と書いたものは, 2026-12-09 の PR-B(bootstrap 層), PR-A(network 層), PR-C(platform 層)で入れる. 認証と認可の仕組みそのものは `docs/security.md` に書いた.

#### 1. 組織とプロジェクトの配置

```
[組織] gtpyard.com(119542581867)
  組織ポリシー 9つ(infra/bootstrap/org_policies.tf)
  |
  |-- [フォルダ bootstrap]
  |     seed(gtp-seed-aoyc)
  |       状態バケット gtp-seed-aoyc-tfstate(4層の状態)
  |       WIF のプール github とプロバイダ github
  |       CI の SA: sa-tf-plan, sa-tf-bootstrap, sa-tf-network, sa-tf-platform(予定), sa-tf-data
  |       予算の通知トピック budget-alerts, 課金データ billing_export
  |
  |-- [フォルダ platform]
  |     net-host   Shared VPC のホスト. vpc-host とサブネット3つ
  |     platform   サービスプロジェクト. 生成器の VM(予定), GKE(Day 10)
  |
  |-- [フォルダ data]
  |     data-proc  サービスプロジェクト. トピック s1-flow-records, sa-generator, sa-bq-direct
  |     data-lake  データセット raw, テーブル s1_flow_records_direct
  |
  |-- [フォルダ devtools]  devtools(課金の枠の承認待ち)
  |-- [フォルダ external]  external(同じく承認待ち)
```

#### 2. 誰がいて何ができるか

ID ごとに, どこで何ができるかを木と図で書く. ロール名の正確な一覧はコード(`infra/bootstrap/ci_iam.tf` など)にある. Day 05 で使うものは `docs/security.md` の「権限の地図」にもまとめた.

##### 人

```
[人] ops@(Cloud Identity のユーザー). 権限は3つのグループから来る
  |
  |-- gcp-org-admins@
  |     組織: IAM を変える, フォルダとプロジェクトを作る
  |     seed: 中をすべて操作する(オーナー)
  |     使う場面: 手元から bootstrap 層を apply する(最初の1回と, CI が壊れたとき)
  |     定義: 手作業(PR1-R6, runbook 2章)
  |
  |-- gcp-billing-admins@
  |     課金アカウント: 課金と予算を管理する
  |     定義: 手作業(PR2)
  |
  |-- gcp-data-engineers@
        sa-generator: 借りて, 手元から publish する
        platform: VM を探し, IAP で入り, OS Login でログインする(予定)
        定義: infra/data/iam.tf, infra/bootstrap/human_iam.tf

[人] admin@(特権管理者). 組織の IAM をすべて変えられる. 緊急用でふだんは使わない
```

テナントの検証用のユーザーとグループ(`tenant-a-users@` など)もあるが, まだ権限はない(D27, D28 で使う).

##### CI

```
[GitHub Actions] このリポジトリの実行. WIF で受け入れる(infra/bootstrap/wif.tf)
  |
  |-- PR のとき → sa-tf-plan を借りる
  |     全層を読む(組織の閲覧者など). 状態は読むだけで, ロックは取れない
  |
  |-- main の push のとき → 層ごとの SA を借りる
        sa-tf-bootstrap
          組織: フォルダ, プロジェクト, 組織ポリシー, API, SA, IAM を変える
          seed: WIF, 状態バケット, 予算のトピック
          課金アカウント: プロジェクトに課金を付ける, 予算を変える
        sa-tf-network
          組織: Shared VPC のホストとサービスを関連付ける
          net-host: VPC, サブネット, サブネットの IAM, ファイアウォール(予定)
        sa-tf-platform(予定)
          platform: VM と VM 用の SA を作る
          snet-tyo-general: VM をつなぐ
        sa-tf-data
          data-proc: Pub/Sub, ワークロードの SA
          data-lake: BigQuery のデータセットとテーブル

  ロールの定義はすべて infra/bootstrap/ci_iam.tf にある
  CI の SA はどれも, 状態バケットと quota project を使える
```

##### データの経路

```
[data-proc] sa-generator(手元からは gcp-data-engineers@ が借りる)
   |  publish できるのは, トピック s1-flow-records だけ
   v
[data-proc] トピック s1-flow-records
   |  Pub/Sub のサービスエージェントが sa-bq-direct を借りる
   v
[data-proc] sa-bq-direct
   |  書けるのは, テーブル s1_flow_records_direct だけ
   v
[data-lake] raw.s1_flow_records_direct

  定義: infra/data/iam.tf
```

##### サブネット

```
[net-host] サブネットを使えるのは誰か(infra/network/shared_vpc.tf)
  snet-tyo-gke       GKE のエージェント, cloudservices(platform)
  snet-tyo-dataflow  Dataflow のエージェント
  snet-tyo-general   sa-tf-platform(予定, PR-A)
```

- GKE のエージェントには, net-host の `container.hostServiceAgentUser` も付けてある. ホスト側のファイアウォールや経路を読むためである.
- GKE と Dataflow のエージェントは, `infra/bootstrap/service_agents.tf` で明示して作る.

#### 3. できるようになったこと

| できること | 支えている設定 | 証拠 |
|---|---|---|
| PR を作ると, 変えた層だけ plan され, 結果が PR にコメントされる | `terraform-plan.yml`, sa-tf-plan | GitHub Actions の履歴(PR #1〜#6) |
| main にマージすると, 承認のあとで層の順に apply される | `terraform-apply.yml`, Environment production, apply 用の SA | GitHub Actions の履歴(PR #1〜#6 のマージ後) |
| 鍵ファイルなしで CI が GCP を操作する. PR のブランチからは apply 用の SA を借りられない | `wif.tf` | `docs/evidence/P3-*.txt` |
| 鍵の作成, 外部 IP, 東京と大阪以外の場所が, 誰であっても拒否される | `org_policies.tf` | `docs/evidence/P4-*.txt` |
| platform と data-proc が, 決まったサブネットだけを使える | `infra/network/shared_vpc.tf` | `docs/evidence/N2-*.txt` |
| 生成器のデータが, Pub/Sub から raw に Dataflow なしで届く(今は手元から) | `infra/data/` | `docs/evidence/D6-direct-path-count.txt` |
| 使いすぎると, 予算の通知がメールとトピックに届く | `budget.tf` | worklog 2026-12-03 |

#### 4. 権限の受け渡し

権限は上から下へ, 段ごとに狭くして渡す. 下の段は上の段がくれた範囲の外では権限を付けられない.

```
[Cloud Identity] admin@(特権管理者)
   |  手作業: gcp-org-admins@ に組織の管理者を付ける(PR1-R6)
   v
gcp-org-admins@(ops@)
   |  手元の terraform apply(ADC = ops@)で, bootstrap 層を初めて作る
   |    infra/bootstrap/wif.tf     プール, プロバイダ, CI の SA
   |    infra/bootstrap/ci_iam.tf  CI の SA のロール
   v
sa-tf-bootstrap(組織の iam.securityAdmin など)
   |  CI の bootstrap 層の apply で, ほかの SA と人にロールを付ける
   |    ci_iam.tf     sa-tf-plan, sa-tf-network, sa-tf-platform, sa-tf-data のロール
   |    human_iam.tf  gcp-data-engineers@ の SSH の権限(予定)
   v
sa-tf-network, sa-tf-platform(予定), sa-tf-data
   |  各層の apply で, ワークロードの SA とサービスエージェントにロールを付ける
   |    network/shared_vpc.tf  サブネットの networkUser(net-host の中だけ)
   |    data/iam.tf            トピック, テーブル, SA の IAM(data-proc と data-lake の中だけ)
   v
sa-generator, sa-bq-direct, サービスエージェント
     決まった1つのリソースだけを操作する
```

- 組織の単位で IAM を変えられるのは sa-tf-bootstrap だけである. sa-tf-network の `projectIamAdmin` は net-host の中だけ, sa-tf-data が SA の IAM を変えられるのは data-proc の中だけに効く.
- 人の権限(human_iam.tf)も bootstrap 層に置く. platform 層に置くと, sa-tf-platform にプロジェクトの IAM を変える権限が要り, 自分の権限を自分で広げられる SA ができるからである.
- 手元から apply できるのは, 組織の管理者を持つ gcp-org-admins@ である. 最初の1回と, CI が壊れたときだけ使う(`docs/terraform.md` の「手元から apply する場面」).

#### 5. PR から apply まで

```
[開発者] ブランチで infra/<層>/ を直して PR を作る
   |
   v
.github/workflows/terraform-plan.yml
   changes   dorny/paths-filter で, 変えた層を決める
   auth      GitHub の OIDC トークン(ref = refs/pull/N/merge)
             → STS が wif.tf のプロバイダの条件(リポジトリの ID)で確かめる
             → sa-tf-plan を借りる(wif.tf の plan_wif. このリポジトリなら ref を問わない)
   init      状態バケットの <層>/ を読む(objectViewer)
   plan      組織の viewer で実物を読み, 差分を PR にコメントする(-lock=false)
   |
   |  [開発者] plan を読んでマージする
   v
.github/workflows/terraform-apply.yml
   changes   変えた層を決める(手動起動なら全層)
   承認      Environment production で, 承認を待つ
   bootstrap auth → sa-tf-bootstrap(wif.tf の apply_wif. main の push だけ) → apply
   network   auth → sa-tf-network → apply
   platform  PR-C で足す
   data      auth → sa-tf-data → apply
   |
   v
状態 gs://gtp-seed-aoyc-tfstate/<層>/default.tfstate が更新される
```

- 1つのジョブの中で auth をやり直し, 層ごとに借りる SA を切り替える. 層の順番(bootstrap → network → platform → data)は, 後の層が前の層の出力を読むからである.
- GitHub の Variables(`ORG_ID`, `BILLING_ACCOUNT`)を `TF_VAR_*` で bootstrap 層に渡す. tfvars は Git に入れていない.

#### 6. 層の間の値の受け渡し

```
infra/bootstrap/outputs.tf
  project_ids, project_numbers, ci_service_accounts, service_agents, wif_provider
   |  bootstrap/default.tfstate に書く
   v
infra/network/data.tf  terraform_remote_state "bootstrap"
  project_ids         → net-host を見つける
  service_agents      → サブネットの networkUser を付ける相手
  ci_service_accounts → sa-tf-platform にサブネットの networkUser を付ける(PR-A)
   |
infra/data/data.tf     terraform_remote_state "bootstrap"
  project_ids, project_numbers → data-proc と data-lake, Pub/Sub のエージェントの名前
   |
infra/network/outputs.tf
  network_self_link, subnets → platform 層が VM のサブネットとして読む(PR-C)
```

- 状態バケットの権限はバケットの単位で付けている. どの層の SA もほかの層の状態を読める.
- bootstrap 層の出力を変えたら, それを読む層も plan し直す. 出力が増える前に読む側の PR を出すと, plan が失敗する(PR-B と PR-A の順番はこのため).

#### 7. 組織ポリシー

IAM で許されていても, 次の操作は組織ポリシーが止める(`infra/bootstrap/org_policies.tf`).

| 制約 | 止めること | 作ったか取り込んだか |
|---|---|---|
| `compute.vmExternalIpAccess` | VM に外部 IP を付ける | 作った |
| `compute.skipDefaultNetworkCreation` | default ネットワークを作る | 作った |
| `compute.requireOsLogin` | OS Login なしで VM に入る | 作った |
| `gcp.resourceLocations` | 東京と大阪以外に作る | 作った |
| `iam.managed.disableServiceAccountKeyCreation` | SA の鍵を作る | 取り込んだ |
| `iam.disableServiceAccountKeyUpload` | SA の鍵をアップロードする | 取り込んだ |
| `iam.automaticIamGrantsForDefaultServiceAccounts` | 既定の SA に編集者が自動で付く | 取り込んだ |
| `iam.allowedPolicyMemberDomains` | この組織の外の ID に権限を付ける | 取り込んだ |
| `storage.uniformBucketLevelAccess` | バケットでオブジェクト単位の ACL を使う | 取り込んだ |

#### 8. ファイルと中身の一覧

| ファイル | 中身 | apply する SA |
|---|---|---|
| `infra/bootstrap/folders.tf`, `projects.tf` | フォルダ5つ, プロジェクト7つ, API, 課金の紐付け | sa-tf-bootstrap |
| `infra/bootstrap/wif.tf` | WIF のプールとプロバイダ, CI の SA, 借用の許可 | sa-tf-bootstrap |
| `infra/bootstrap/ci_iam.tf` | CI の SA のロール | sa-tf-bootstrap |
| `infra/bootstrap/human_iam.tf` | 人(グループ)のロール(予定) | sa-tf-bootstrap |
| `infra/bootstrap/service_agents.tf` | GKE と Dataflow のサービスエージェント | sa-tf-bootstrap |
| `infra/bootstrap/org_policies.tf`, `org_policy_exceptions.tf`, `imports.tf` | 組織ポリシー9つと取り込み. 例外は今はない | sa-tf-bootstrap |
| `infra/bootstrap/storage.tf`, `budget.tf`, `quotas.tf` | 状態バケット, 予算, BigQuery の走査量の上限 | sa-tf-bootstrap |
| `infra/network/vpc.tf`, `shared_vpc.tf`, `firewall.tf`(予定) | VPC, サブネット3つ, Shared VPC, サブネットの IAM, IAP の SSH | sa-tf-network |
| `infra/platform/`(予定) | 生成器の VM, VM 用の SA | sa-tf-platform |
| `infra/data/pubsub_schemas.tf`, `pubsub.tf`, `bigquery_raw.tf`, `iam.tf` | スキーマ, トピック, サブスクリプション, raw, ワークロードの SA | sa-tf-data |
| `.github/workflows/terraform-plan.yml`, `terraform-apply.yml` | PR の plan, main の apply | sa-tf-plan, 層ごとの SA |

### PR-C: 生成器の VM

PR-A(#8)までで, VM を作る側(sa-tf-platform)と入る側(ops@)の権限, 通り道(allow-iap-ssh)がそろった. PR-C で生成器の VM を作り, VM から raw まで届くことを確かめる.

#### 決めたこと

| 項目 | 決定 | 理由 |
|---|---|---|
| VM の SA が publish する方式 | B. VM の SA に, トピックの `pubsub.publisher` を直接付ける | 単純で, bootstrap 層の PR が増えない. VM は Day 07 で external の onprem-vm に置き換えるつなぎである. 許すのは1つのトピックへの publish だけなので, 最小権限も保てる |
| 選ばなかった方式 | A. VM の SA が sa-generator を借りる | platform で `iamcredentials.googleapis.com` を有効にする PR が先に要る(未検証の見立て). publish する ID が sa-generator 1つにまとまる長所はある |
| PR の分け方 | PR-C1(platform 層とワークフロー)と PR-C2(data 層)に分ける | data 層は platform 層の出力(`generator_vm_sa`)を読む. platform 層を一度も apply していないと, data 層の plan が失敗する. PR-B と PR-A を分けたのと同じ理由 |
| VM を作るかどうか | フラグ `enable_generator_vm`(`infra/platform/ephemeral.auto.tfvars`)で作り分ける | 使う日だけ作る(C4). SA と権限は常設にし, VM だけを消す |

- 方式 B では publish する ID が2つになる. 手元からは sa-generator を借り, VM からは sa-generator-vm で送る.
- `.gitignore` は `*.tfvars` を除外しているので, `!ephemeral.auto.tfvars` を足して Git に入れる. 秘密の値はなく, CI の apply も読む.

#### 全体の流れ

```
[PR-C1] platform 層を新しく作り, ワークフローに platform の段を足す
  infra/platform/
    sa-generator-vm         VM 用の SA(常設)
    vm-generator            VM(フラグ enable_generator_vm で作り分ける)
    gcp-data-engineers@ に sa-generator-vm の serviceAccountUser
    output generator_vm_sa
  .github/workflows/        bootstrap → network → platform → data
  .gitignore                ephemeral.auto.tfvars だけは Git に入れる
   |
   |  apply 後, platform の状態に generator_vm_sa が出る
   v
[PR-C2] data 層
  infra/data/data.tf        platform の状態を読む
  infra/data/iam.tf         sa-generator-vm に s1-flow-records の publisher を付ける
   |
   v
(手元) バイナリを VM に送る → VM から publish → 件数を突き合わせる
   |
   v
(片付け) フラグを false にする PR → VM だけ消える. SA と権限は残す
```

#### 作るときに誰がどの権限を使うか

```
[GitHub Actions] main への push
   |  WIF: main からなので sa-tf-platform を借りられる(PR-B)
   v
sa-tf-platform
   |-- SA を作る, SA の IAM を設定する   platform の iam.serviceAccountAdmin(PR-B)
   |-- VM を作る                        platform の compute.instanceAdmin.v1(PR-B)
   |-- VM に SA を付ける                platform の iam.serviceAccountUser(PR-B)
   |-- NIC をホストのサブネットにつなぐ  snet-tyo-general の compute.networkUser(PR-A)
   v
[組織ポリシー] 外部 IP なし, OS Login 必須, 東京 → 通る
   v
sa-tf-data(PR-C2)
   |-- トピックの IAM を変える           data-proc の pubsub.admin(既存)
```

#### 動かすときの流れ

```
[手元] ops@
   |  go build(Linux 向けの静的バイナリ)
   |  gcloud compute scp --tunnel-through-iap
   |    IAP: iap.tunnelResourceAccessor(PR-B)
   |    ファイアウォール: allow-iap-ssh(PR-A)
   |    OS Login: compute.osLogin(PR-B)と sa-generator-vm の serviceAccountUser(PR-C1)
   v
[platform] vm-generator(外部 IP なし, タグ iap-ssh)
   |  ./gen run --sink pubsub --impersonate ""
   |  トークンはメタデータサーバから得る. 中身は sa-generator-vm のもの
   |  限定公開の Google アクセスで pubsub.googleapis.com へ
   |  (vpc-host にはインターネットゲートウェイへの既定の経路がある. 限定公開の Google アクセスにはこれが要る)
   v
[data-proc] トピック s1-flow-records
   |  IAM: sa-generator-vm の pubsub.publisher(PR-C2)
   v
[data-lake] raw.s1_flow_records_direct
```

- `--impersonate` の既定値は sa-generator なので, VM では空を渡す. 空にすると ADC のまま送り, VM では VM に付けた SA になる(`generator/internal/sink/pubsub.go`).
- Day 03 の 445 件と混ざらないよう, VM から送るときは `--start` を別の日(2026-12-09)にする.

#### PR-C1 の最初の plan が失敗した

PR #9 の最初の plan は, `terraform init` で `storage.objects.create` の 403 になった. 状態バケットに `platform/` の状態がまだなく, init が空の状態とロックを作ろうとしたためである. sa-tf-plan は状態を読むだけ(objectViewer)なので書けない.

- 手元から ops@ で `terraform -chdir=infra/platform init` を1回打ち, 空の状態 `platform/default.tfstate` を作った. そのあとの plan は `3 to add` で通った.
- 新しい層を足すときの手順として, `docs/terraform.md` の「層を足すとき」に5つ目を書き足した.
