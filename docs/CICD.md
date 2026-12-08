# CI/CD

Terraform の変更を, 手元の端末からではなく GitHub Actions から届ける仕組み(P3). 第5部(E1〜E6)の配送経路の土台になる.

## なぜ要るのか

Day 03 までは, 手元の端末で `ops@` の ADC を使って apply していた.

```
[今まで]
あなたの端末(ops@ の ADC)
   |  terraform apply
   v
GCP
```

| 問題 | 中身 |
|---|---|
| 何を変えたかが残らない | apply した中身は端末の画面にしか出ない. 監査ログで分かるのは「ops@ が何かを変えた」ことだけ |
| 人が強い権限を持ち続ける | ops@ の認証情報が漏れると, 全部を変えられる |
| 確認を挟めない | plan を見ずに apply することも, 未コミットの変更を apply することもできる |
| 端末の状態に左右される | ADC の期限が切れると止まる(2026-12-07 の `invalid_rapt`) |

CI/CD にすると, 変更は次の1本の道だけを通る.

```
[Day 04 のあと]
あなた: ブランチでコードを直す
   |  git push, PR を作る
   v
GitHub: PR の画面に plan の結果が自動で貼られる     ← CI(変更を検証する)
   |  plan を読んでマージする
   v
GitHub: main で apply が自動で走る                   ← CD(変更を届ける)
   |
   v
GCP
```

- CI(Continuous Integration): 変更を取り込む前に, 自動で検証する. ここでは plan.
- CD(Continuous Delivery / Deployment): 取り込んだ変更を, 自動で本番に届ける. ここでは apply.
- 変更の記録(Git の履歴), 確認(PR), 実行(CI の SA)が1本につながる. Day 38 以降は main への変更をすべて PR 経由にする.

## GitHub Actions について

リポジトリにイベントが起きたとき, GitHub が用意した使い捨ての VM(runner)でコマンドを実行する仕組み.

```
[リポジトリ]
.github/workflows/terraform-plan.yml   ← 「いつ, 何をするか」を書いた YAML
   |
   |  イベント(PR が作られた, main に push された)
   v
[GitHub のデータセンター] runner(使い捨ての Ubuntu VM)
   1. リポジトリを checkout する
   2. Terraform を入れる
   3. GCP に認証する       ← 鍵を使わずにやる(後述の WIF)
   4. terraform plan
   5. 結果を PR にコメントする
   |
   v
終わると VM ごと消える
```

### 用語

| 用語 | 意味 |
|---|---|
| workflow | `.github/workflows/*.yml` の1ファイル. 1つの自動化の単位 |
| `on:` | いつ動かすか(`pull_request`, `push` など) |
| job | runner 1台で動く処理のまとまり. `needs:` で順番を決める |
| step | job の中の1手順. `run:` でシェルを実行するか, `uses:` で部品を使う |
| action | 他の人が作った部品(`actions/checkout`, `google-github-actions/auth` など) |
| `permissions:` | workflow が GitHub に対して持つ権限(コードの読み取り, PR へのコメント, OIDC トークンの発行) |

### plan の workflow の骨格

中身は実装するときに詰める.

```yaml
name: terraform-plan
on:
  pull_request:
    paths: ["infra/**"]          # infra を触った PR だけで動く

permissions:
  contents: read                 # コードを読む
  id-token: write                # OIDC トークンを発行してもらう(鍵なし認証に要る)
  pull-requests: write           # plan の結果をコメントする

jobs:
  plan:
    runs-on: ubuntu-latest
    strategy:
      matrix:
        layer: [bootstrap, network, data]   # 実際は変更されたパスから決める(P3-R7)
    steps:
      - uses: actions/checkout@v4
      - uses: hashicorp/setup-terraform@v3
      - uses: google-github-actions/auth@v2  # バージョンは書くときに最新を確かめる
        with:
          workload_identity_provider: projects/<seed番号>/locations/global/workloadIdentityPools/github/providers/github
          service_account: sa-tf-plan@gtp-seed-aoyc.iam.gserviceaccount.com
      - run: terraform -chdir=infra/${{ matrix.layer }} init
      - run: terraform -chdir=infra/${{ matrix.layer }} plan -no-color
      # - 結果を PR にコメントする step
```

- `credentials_json`(SA の鍵)は使わない(P3-R6).
- `auth` は ADC(`GOOGLE_APPLICATION_CREDENTIALS`)を用意するので, terraform のコードは手元と同じでよい(`docs/GCP.md` の ADC の「探す順番」の 1).

## 鍵なし認証について

### なぜ鍵を使わないのか

GCP の API は Google が発行したトークンしか受け付けない. runner は GitHub の VM で, Google のアカウントを持っていない.

```
[GitHub の runner]
  「Yosei-Jinbo/gcp-project の main から来ました」
  GitHub が署名した証明書(OIDC トークン)は持っている
     |
     |  そのまま GCP の API に出しても
     v
[GCP]
  「GitHub の証明書は知らない. Google のトークンを出して」 → 拒否
```

昔は SA の鍵(JSON ファイル)を GitHub の Secrets に入れていた.

```
[鍵を使う方式]
SA の鍵(有効期限なし)を GitHub Secrets に保存
   |
   |  漏れたら(ログへの出力, 悪意のある action, 退職者)
   v
誰でも, どこからでも, 鍵を無効にするまでずっと使える
```

WIF と STS を使うと, 保存しておく秘密が1つもなくなる. GitHub がその場で発行する証明書を, 1時間で失効する Google のトークンに交換する. 鍵の作成は組織ポリシーでも禁止している(P4).

### WIF(Workload Identity Federation, Workload Identity 連携)

GCP の外の ID 発行元(IdP)を信頼するための **設定**. 何かを動かすサービスではなく, 「誰の証明書を, どの条件で信じるか」を書いておく場所. GitHub のほかに AWS, Azure, 社内の IdP なども信頼できる.

プールとプロバイダの2段でできている.

```
[seed] WIF プール(github)
   外から来る ID を入れておく入れ物. 「GitHub から来た人たち」のグループ
   |
   |-- プロバイダ(github)
         issuer:     https://token.actions.githubusercontent.com
                     → この発行元の署名なら本物とみなす
         mapping:    assertion.repository → attribute.repository など
                     → 証明書の項目を GCP 側の属性に写す(P3-R2)
         condition:  assertion.repository == 'Yosei-Jinbo/gcp-project'
                     → このリポジトリ以外は門前払い(P3-R3)
```

たとえ:

```
プール       = 「外国の免許証を受け付ける」窓口
プロバイダ   = 「日本の免許証なら, この印影で本物を確かめ, 名前と住所を写し取る」という規則
属性条件     = 「ただし東京都の発行に限る」
```

信頼したあとの GitHub の実行は, GCP の中で次の ID として扱われる. SA の IAM にこの ID を書いて, 借用を許す.

```
1つの実行を指す(subject で決まる)
  principal://iam.googleapis.com/projects/<seed番号>/locations/global/workloadIdentityPools/github/subject/repo:Yosei-Jinbo/gcp-project:ref:refs/heads/main

属性が一致する実行をまとめて指す
  principalSet://iam.googleapis.com/projects/<seed番号>/locations/global/workloadIdentityPools/github/attribute.repository/Yosei-Jinbo/gcp-project
```

### STS(Security Token Service)

`sts.googleapis.com` という Google の API. トークンを **交換する窓口**. 外の証明書を受け取り, WIF の設定に照らして確かめ, Google の短命のトークンに引き換える. 中身は OAuth 2.0 Token Exchange(RFC 8693)という標準の仕組み.

```
WIF  = 規則(どの証明書を, どの条件で信じるか)  ← Terraform で作る
STS  = 窓口(規則に従って, 実際に交換する)      ← Google が動かしている API. 作るものはない
```

### トークン交換の流れ

```
[runner]
 1. GitHub に OIDC トークンを発行してもらう(permissions の id-token: write が要る)
    中身(GitHub の署名つき):
      repository        = Yosei-Jinbo/gcp-project
      repository_owner  = Yosei-Jinbo
      ref               = refs/heads/main      (PR のときは refs/pull/12/merge)
      event_name        = push                 (PR のときは pull_request)
      sub               = repo:Yosei-Jinbo/gcp-project:ref:refs/heads/main
   |
   v
[STS] sts.googleapis.com                    ← 交換の窓口
 2. WIF の設定を読んで確かめる
      署名は GitHub のものか      (プロバイダの issuer)
      項目を属性に写す            (mapping)
      条件に合うか                (condition. フォークや他人のリポジトリはここで落ちる)
 3. 合えば「連携トークン」を返す
      まだ何の権限もない. 「GitHub の, このリポジトリの人」という身分証だけ
   |
   v
[IAM Credentials] iamcredentials.googleapis.com
 4. SA の IAM に, この principalSet の roles/iam.workloadIdentityUser があるかを見る
 5. あれば SA のアクセストークン(1時間で失効)を返す
   |
   v
[runner]
 6. terraform はこのトークンで GCP の API を呼ぶ. 監査ログには SA の名前が残る
```

- 1〜5 は `google-github-actions/auth` が全部やる. こちらで作るのは, 2 の設定(プロバイダ)と 4 の許可(SA の IAM)だけ.
- seed で `iamcredentials.googleapis.com` を有効にしてある(2026-12-08. 手元から sa-generator を借用するために有効にした). CI でも同じ API を使う.
- 4 を省き, principalSet に直接ロールを付ける方式(直接の WIF)もある. SA 借用方式との違い(監査ログの見え方, 付けられるロールの範囲)は ADR-0104 に書く.

### 似た名前: GKE の Workload Identity

`docs/GCP.md` の GKE の項にある `workload_identity_config` は, 同じ仲間の別の機能.

```
WIF(P3)                   GCP の外(GitHub)の ID → Google の ID
GKE の Workload Identity  GKE の中の Pod(K8s の SA)→ Google の ID
```

どちらも「鍵を渡さずに, 外の ID を Google の ID として扱う」仕組み. GKE のほうは Day 10 以降で使う.

## plan 用と apply 用の SA を分ける

PR のブランチのコードは, まだ誰もレビューしていないコード.

```
もし SA が1つ(変更できる権限)だったら:
  誰かがブランチで workflow を書き換えて "terraform destroy" を足す
     |  PR を作るだけで workflow が動く
     v
  レビューもマージもしていないのに本番が壊れる
```

そこで, OIDC トークンの ref で借りられる SA を変える(P3-R4).

```
OIDC トークンの ref
   |
   |-- refs/pull/N/merge(PR)     → sa-tf-plan だけ借りられる
   |                                 閲覧系ロールと状態の読み取り. 壊せない
   |
   |-- refs/heads/main(マージ後) → apply 用の SA も借りられる
                                   main にはレビューを通ったコードしか入らない
```

- PR のブランチから apply 用の SA を借りようとすると `iam.serviceAccounts.getAccessToken` が拒否される. これを確かめて `docs/evidence/P3-denied-from-branch.txt` に残す.
- `principalSet://.../attribute.ref/refs/heads/main` は ref しか見ない. リポジトリはプロバイダの属性条件で絞ってあるが, `attribute.repo_ref = assertion.repository + '@' + assertion.ref` のような属性を作ると, 1つで両方を絞れる.
- 属性条件には, アカウント名の変更や再取得に強い `repository_owner_id` / `repository_id` を使うことも検討する.

### SA を何個にするか(P3-R5, 未決)

Day 04 のファイルは `sa-tf-plan` と `sa-tf-apply` の2つ, runbook は層ごとの `sa-tf-<層>`(P2-R6)と書いている. 案:

```
sa-tf-plan(1つ)          4層すべてで閲覧だけ. まとめても危なくない
sa-tf-bootstrap           組織レベル(プロジェクト作成, 課金, 組織ポリシー). いちばん強い
sa-tf-network             net-host のネットワーク管理だけ
sa-tf-platform            platform だけ
sa-tf-data                data-proc, data-lake だけ
```

- 変更できる SA を層ごとに分けると, network 層の apply が誤って data のものを消すことは権限の上で起こらない.
- bootstrap 用は組織全体を変えられるので, 承認者を限定する(P3-R10).
- 決めたら ADR-0104 に書く.

## 変更が本番に届くまで

```
① ブランチで infra/network/locals.tf を直す
   |  git push → PR を作る
   v
② terraform-plan.yml が動く(on: pull_request)
   変更されたパスを見る: infra/network/** → network 層だけ plan(P3-R7)
   sa-tf-plan で認証 → plan → 結果を PR にコメントする
   |
   v
③ PR 上で plan を読む(何が作られ, 何が消えるか)
   |  マージ
   v
④ terraform-apply.yml が動く(on: push, branches: main)
   GitHub Environments「production」で止まり, 承認を待つ(P3-R8)
   |  「承認」を押す
   v
⑤ その層の apply 用 SA で認証 → apply
   層は needs: で bootstrap → network → platform → data の順に並べる
   concurrency: 同じ層の apply が2つ同時に走らないようにする
   |
   v
⑥ GCP が変わる. 履歴は「PR #N の, 誰が承認した apply」として残る
```

## 注意点

- **状態のロック**: GCS バックエンドは apply のときにロックファイルを書き, 同時実行を防ぐ. plan のときもロックを書くので, plan 用 SA にも状態バケットへの書き込みが要る. 読み取りだけにするなら `plan -lock=false` にする(未決). ロックが残ったときの解除手順(`terraform force-unlock`)は runbook に書く(P3-R9).
- **quota project**: providers で `billing_project` と `user_project_override = true` を使っているので, CI の SA にも seed, net-host, data-proc で `roles/serviceusage.serviceUsageConsumer` が要る.
- **承認が使えるか**: 非公開リポジトリだと, Environments の必須レビュアーは GitHub のプランによって使えない. リポジトリの設定を先に確かめる.
- **最初の1回は手元から**: WIF と SA を作る apply は CI ではできない(認証の入口がまだない). 最初の1回だけ手元から bootstrap 層を apply する.
- **プールの作り直し**: WIF プールは消してから30日間, 同じ ID で作り直せない. seed に置き, X10 の作り直しの対象から外す.
- **フォーク**: 他のリポジトリから同じ workflow を動かしても, プロバイダの属性条件で `auth` が失敗する(受け入れ基準).

## Terraform で作るもの

| 作るもの | リソース | ファイル |
|---|---|---|
| プール | `google_iam_workload_identity_pool` | `infra/bootstrap/wif.tf` |
| プロバイダ(issuer, mapping, condition) | `google_iam_workload_identity_pool_provider` | 同上 |
| CI 用の SA | `google_service_account` | 同上 |
| SA を借りてよい相手(principalSet) | `google_service_account_iam_member`(`roles/iam.workloadIdentityUser`) | 同上 |
| STS | 作らない(Google の API) | |
| plan の workflow | | `.github/workflows/terraform-plan.yml` |
| apply の workflow | | `.github/workflows/terraform-apply.yml` |

## 関連

- 要件: `tasks/part1-platform/02-terraform-layers-ci.md` の P3
- 設計判断: `docs/adr/0104-keyless-ci-wif.md`(属性条件の設計, plan / apply の SA 分離)
- 作業の記録: `docs/worklog.md` の 2026-12-08「Day 04 の作業内容」
