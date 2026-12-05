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
