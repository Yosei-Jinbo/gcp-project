# 認証と認可(セキュリティの全体像)

Day 05 で外部 IP のない VM に SSH で入るだけでも, Cloud Identity, IAM, IAP, OS Login, ファイアウォール, 組織ポリシーが関わる. それぞれの説明は `docs/GCP.md` と `docs/CICD.md` にある. この文書ではそれらの関係と, 1つの操作がどの順に確かめられるかをまとめる.

## 4つの問い

どの操作も次の4つの問いに順に答えて通る. 1つでも「いいえ」なら止まる.

```
① あなたは誰か                     認証
   Cloud Identity, SA, WIF, 権限の借用
   |
   v
② そもそも届くか                   ネットワーク
   ファイアウォール, 外部 IP, 限定公開の Google アクセス
   |
   v
③ その人がそれをしてよいか         認可
   IAM(と, 入口で IAM を確かめる IAP, OS Login)
   |
   v
④ 誰であっても禁止されていないか   ガードレール
   組織ポリシー
```

- 認証(authentication)は「誰か」を確かめること, 認可(authorization)は「してよいか」を決めることである. 2つは別の仕組みが担当する.
- ②は通信の経路の問題で, 相手が誰かは見ない. ③は誰かは見るが, 通信の経路は見ない. この違いは「ファイアウォールと IAM の違い」に書く.
- ④は IAM より強い. 組織の管理者でも, 組織ポリシーが禁止することはできない(P4 の証拠 `docs/evidence/P4-deny-*.txt`).

## 会社にたとえる

| 仕組み | たとえ | 答える問い |
|---|---|---|
| Cloud Identity | 社員名簿 | 誰がいるか(ユーザー, グループ) |
| サービスアカウント(SA) | 業務用の名札. 人ではなく仕事に付ける | プログラムは誰として動くか |
| WIF | 受付の規則. 取引先の身分証を見て, 来客証に替える | 外から来たプログラムを誰として扱うか |
| 権限の借用 | 名札を一時的に借りる. 貸してよい人は名札ごとに決める | ある ID が, 別の SA として動いてよいか |
| IAM | 部屋ごとの入室許可リスト | 誰が, どの部屋で, 何をしてよいか |
| ファイアウォール | 建物の壁と扉. どの通用口から入れるか | どこからの通信が, どこに届くか |
| IAP | 通用口の守衛. 社員証を見て, 入室許可リストと照らし合わせる | 外部 IP のない VM に, 誰が入ってよいか |
| OS Login | 部屋の中の PC に, 社員証でログインする | VM の Linux に, 誰がどの権限で入るか |
| 組織ポリシー | 会社の規則. 社長でも破れない | 誰であっても禁止すること |
| VPC Service Controls(Day 20, 24) | 金庫室の壁. 許可リストに載っていても, 持ち出しは止める | データを境界の外に出せるか |

## IAM と WIF と Cloud Identity の違い

3つとも「ID」に関わるが, 担当が違う.

```
[Cloud Identity]  誰がいるか(人の名簿)
  ops@gtpyard.com, gcp-data-engineers@gtpyard.com
  admin.google.com で作る. GCP の権限は持たない

[WIF]             外の ID を Google の ID として受け入れる規則
  GitHub Actions の実行 → principalSet://...(リポジトリ@refs/heads/main)
  seed のプールとプロバイダで作る. それ自体は権限を持たない

[SA]              プログラムの ID
  sa-tf-network, sa-generator
  プロジェクトの中に作る. 鍵は作らない
        |
        |  どれも最後は「Google のアクセストークン」を持つ
        v
[IAM]             そのトークンの持ち主がそのリソースで何をしてよいか
  バインディング: 誰(プリンシパル)に, どのロールを, どのリソースで
```

| | Cloud Identity | WIF | IAM |
|---|---|---|---|
| 決めること | 人とグループがいること | 外の ID を信じる条件 | 権限 |
| 作る場所 | 管理コンソール(`admin.google.com`) | seed(`infra/bootstrap/wif.tf`) | 組織, フォルダ, プロジェクト, 個々のリソース |
| これだけで GCP を操作できるか | できない | できない | IAM のロールがあれば, できる |
| 課題での例 | `ops@` を `gcp-data-engineers@` に入れる | GitHub の main からの実行を信じる | `gcp-data-engineers@` に platform の `compute.osLogin` を付ける |

- Cloud Identity と WIF は「①誰か」の担当, IAM は「③してよいか」の担当である.
- 特権管理者(`admin@`)であっても, IAM のロールがなければ GCP は操作できない. Cloud Identity の権限と IAM は別物である.
- WIF で受け入れた GitHub の実行は, それだけでは何もできない. 課題では SA を借りる許可(`roles/iam.workloadIdentityUser`)だけを IAM で与え, 実際の権限は SA に付ける(`docs/CICD.md`).

## トークンの得かた

GCP の API は Google のアクセストークンだけを受け付ける. 人も, GCP の中と外のプログラムも, 最後はトークンを得て API を呼ぶ.

```
[人]  ops@gtpyard.com
  gcloud auth login / gcloud auth application-default login
  → ops@ のトークン

[GCP の中のプログラム]  VM の上の生成器など
  VM のメタデータサーバに聞く
  → VM に付けた SA のトークン(鍵ファイルは要らない)

[GCP の外のプログラム]  GitHub Actions
  GitHub の OIDC トークン → STS(WIF の規則で確かめる) → SA を借りる
  → sa-tf-<層> のトークン(1時間で失効)
        |
        v
  トークンを付けて API を呼ぶ → IAM が確かめる
```

### 権限の借用(impersonation)

権限の借用は, ある ID が別の SA のトークンを発行してもらうことである. 借りる側には SA ごとの許可が要る.

| 借りる側 | 借りる SA | 要るロール(SA に付ける) | 課題での使い道 |
|---|---|---|---|
| `gcp-data-engineers@`(ops@, 手元) | sa-generator | `roles/iam.serviceAccountTokenCreator` | 手元から publish する(Day 03) |
| GitHub の実行(WIF) | sa-tf-<層> | `roles/iam.workloadIdentityUser` | CI の plan, apply(Day 04) |
| VM の SA(予定) | sa-generator | `roles/iam.serviceAccountTokenCreator` | VM から publish する(Day 05) |
| Pub/Sub のサービスエージェント | sa-bq-direct | `roles/iam.serviceAccountTokenCreator` | BigQuery サブスクリプションの書き込み(Day 03) |

- 「SA を VM に付ける」ことと「SA を借りる」ことは別の権限である. VM に付けるには, VM を作る側にその SA の `roles/iam.serviceAccountUser` が要る.
- 借用すると, 監査ログには「誰が, どの SA を借りて, 何をしたか」が両方残る.

## ファイアウォールと IAM の違い

```
[ファイアウォール]  通信(パケット)を見る
  見るもの:   送信元の IP, 宛先, ポート, VM のタグや SA
  見ないもの: 相手が誰か(ID). トークンは見ない
  効く場所:   VPC の中の VM に届く通信

[IAM]  API の呼び出しを見る
  見るもの:   トークンの持ち主, 操作, リソース
  見ないもの: どこから来たか(VPC Service Controls と条件付き IAM を除く)
  効く場所:   Google の API(compute, pubsub, bigquery など)
```

- ファイアウォールは「VM の 22 番に届くか」を決め, IAM は「VM を作ってよいか」「Pub/Sub に publish してよいか」を決める. 片方だけでは守れない.
- Pub/Sub や BigQuery は VPC の中にないので, ファイアウォールでは守れない. IAM で守る. 閉域にしたいときは VPC Service Controls(N11)を使う.
- IAP は2つをつなぐ. ファイアウォールでは IAP の送信元(`35.235.240.0/20`)だけを開け, IAP が IAM で相手を確かめる. 誰かを見ないファイアウォールに, 誰かを確かめる守衛を付けた形になる.

## IAP(Identity-Aware Proxy)

IAP は Google が動かしているプロキシで, 外部 IP のない VM やアプリへの通信を中継する. 中継する前に, 相手の ID と IAM を確かめる.

```
外部 IP がない VM
  インターネットから直接は届かない. 自分の端末からも SSH できない
     |
     |  IAP を通す
     v
ops@(手元)
  gcloud compute ssh --tunnel-through-iap
     |  ops@ のトークンを付けて, IAP にトンネルを頼む
     v
IAP
  ops@ に iap.tunnelResourceAccessor があるか → なければ拒否
     |  Google の範囲 35.235.240.0/20 から, VM の内部 IP の 22 番へ
     v
VM
```

- VM に外部 IP を付けず(組織ポリシーで禁止), 踏み台の VM も置かずに入れる.
- IAP には2つの使い方がある. VM に入る「TCP 転送」(Day 05 で使う)と, Web アプリの前に置く「HTTPS の認証」である. 後者はロードバランサと組み合わせる.
- IAP を通ったあとも, VM の中で OS Login がもう一度確かめる.

## Day 05: VM に SSH で入るまで

ops@ が `gcloud compute ssh <VM> --tunnel-through-iap --project=gtp-platform-aoyc` を打ったとき, 確かめられる順番.

```
[手元] ops@
  ① 認証: gcloud が ops@ のトークンを付ける(Cloud Identity)
   |
   |  ② VM を探す(compute.instances.get)
   |     IAM: platform の roles/compute.viewer
   |  ③ SSH の公開鍵を ops@ の OS Login のプロフィールに登録する
   v
[IAP]
  ④ トンネルを開く
     IAM: platform の roles/iap.tunnelResourceAccessor
   |
   |  35.235.240.0/20 → VM の内部 IP:22
   v
[net-host] vpc-host のファイアウォール
  ⑤ allow-iap-ssh(送信元 35.235.240.0/20, tcp:22, タグ iap-ssh)
     ルールがなければ, 暗黙の拒否で落ちる
   |
   v
[platform] 生成器の VM の sshd
  ⑥ OS Login: 鍵が ops@ のものか, ops@ にログインの権限があるか
     IAM: platform の roles/compute.osLogin(sudo も要るなら osAdminLogin)
     IAM: VM に付けた SA の roles/iam.serviceAccountUser(SA 付きの VM なので)
   |
   v
Linux のユーザー ops_gtpyard_com としてログインできる
```

- ④と⑤は別の仕組みである. ④の権限があってもルールがなければ⑤で落ちる. ルールがあっても権限がなければ④で落ちる.
- ⑥の `serviceAccountUser` が要るのは, VM の中から VM の SA のトークンを使えるからである. ログインできる人は, その SA の権限も使える.
- OS Login は組織ポリシー `compute.requireOsLogin` で必須にしてある(P4). VM のメタデータに SSH の鍵を直接書く方式は使えない.

## Day 05: VM を作るまで

main へのマージで, CI が platform 層を terraform apply して VM を作るとき.

```
[GitHub Actions] main への push
  ① WIF: このリポジトリの main か → sa-tf-platform を借りる
     IAM: sa-tf-platform の roles/iam.workloadIdentityUser
   |
   v
[platform] VM を作る
  ② IAM: platform の roles/compute.instanceAdmin.v1        VM を作る
  ③ IAM: platform の roles/iam.serviceAccountUser          VM に SA を付ける
   |
   v
[net-host] snet-tyo-general
  ④ IAM: サブネットの roles/compute.networkUser            NIC をホストのサブネットにつなぐ
   |
   v
[組織] 組織ポリシー
  ⑤ 外部 IP を付けていないか        compute.vmExternalIpAccess
     OS Login が有効か              compute.requireOsLogin
     東京か大阪か                   gcp.resourceLocations
   |
   v
VM ができる
```

- ②から④までは IAM の問題, ⑤は組織ポリシーの問題である. IAM がすべて通っても, 外部 IP を付けようとすれば⑤で拒否される.
- ④はプロジェクトをまたぐ. sa-tf-platform は seed の SA, VM は platform のもの, サブネットは net-host のものである. 権限はサブネットの単位で付け, ほかのサブネットは使えないようにする(N2-R2).

## Day 05: VM から raw に届くまで

```
[platform] 生成器の VM
  ① 認証: メタデータサーバから, VM の SA のトークンを得る
  ② 借用: VM の SA → sa-generator
     IAM: sa-generator の roles/iam.serviceAccountTokenCreator
   |
   |  ③ 経路: 外部 IP がなくても, 限定公開の Google アクセスで
   |          pubsub.googleapis.com に届く(サブネットの設定, N2-R5)
   |          外向きの通信はファイアウォールの既定で許可されている
   v
[data-proc] トピック s1-flow-records
  ④ IAM: トピックの roles/pubsub.publisher(sa-generator だけ)
   |
   |  ⑤ Pub/Sub のサービスエージェントが sa-bq-direct を借りる
   v
[data-lake] raw.s1_flow_records_direct
  ⑥ IAM: テーブルの roles/bigquery.dataEditor(sa-bq-direct)
```

- 生成器のコードに鍵はない. トークンはメタデータサーバと借用から得る.
- ③は「届くか」, ④と⑥は「してよいか」である. Pub/Sub は VPC の外にあるので, ファイアウォールは関係しない.

## Day 05 の VM の守りの重なり

1つが破られても, 次で止まるように重ねる.

```
外部 IP がない            インターネットから直接は届かない(組織ポリシーで強制)
   v
ファイアウォール          届くのは IAP の範囲から 22 番だけ
   v
IAP                       トンネルを開けるのは tunnelResourceAccessor を持つ人だけ
   v
OS Login                  ログインできるのは osLogin を持つ人だけ. 鍵は Google の ID に結びつく
   v
VM の SA                  VM の中から使える権限は, sa-generator を借りることだけ
   v
sa-generator              できるのは, 1つのトピックへの publish だけ
```

## Day 05 時点の権限の地図

### IAM のバインディング

| 誰が | どこで | ロール | 何のため | 層 | 状態 |
|---|---|---|---|---|---|
| `gcp-data-engineers@`(ops@) | platform | `compute.viewer` | VM を探す | bootstrap | 予定(PR-B) |
| `gcp-data-engineers@`(ops@) | platform | `compute.osLogin` | VM にログインする | bootstrap | 予定(PR-B) |
| `gcp-data-engineers@`(ops@) | platform | `iap.tunnelResourceAccessor` | IAP のトンネル | bootstrap | 予定(PR-B) |
| `gcp-data-engineers@`(ops@) | VM の SA | `iam.serviceAccountUser` | SA 付きの VM へのログイン | platform | 予定(PR-C) |
| `gcp-data-engineers@`(ops@) | sa-generator | `iam.serviceAccountTokenCreator` | 手元から publish | data | 済(Day 03) |
| GitHub の実行(main) | sa-tf-platform | `iam.workloadIdentityUser` | CI で platform 層を apply | bootstrap | 予定(PR-B) |
| sa-tf-network | net-host | `compute.securityAdmin` | ファイアウォールのルールを作る | bootstrap | 予定(PR-B) |
| sa-tf-platform | platform | `compute.instanceAdmin.v1`, `iam.serviceAccountAdmin`, `iam.serviceAccountUser` | VM と VM の SA を作る | bootstrap | 予定(PR-B) |
| sa-tf-platform | snet-tyo-general | `compute.networkUser` | ホストのサブネットに VM を置く | network | 予定(PR-A) |
| VM の SA | sa-generator | `iam.serviceAccountTokenCreator` | VM から publish | data | 予定(PR-C) |
| sa-generator | トピック s1-flow-records | `pubsub.publisher` | publish | data | 済(Day 03) |
| Pub/Sub のエージェント | sa-bq-direct | `iam.serviceAccountTokenCreator` | sa-bq-direct として書く | data | 済(Day 03) |
| sa-bq-direct | raw.s1_flow_records_direct | `bigquery.dataEditor` | raw に書く | data | 済(Day 03) |

### ネットワークと組織ポリシー

| 仕組み | 設定 | 場所 | 状態 |
|---|---|---|---|
| ファイアウォール | `allow-iap-ssh`(35.235.240.0/20 → tcp:22, タグ `iap-ssh`) | vpc-host(network 層) | 予定(PR-A) |
| 限定公開の Google アクセス | 全サブネットで有効 | vpc-host(network 層) | 済(Day 02) |
| 組織ポリシー | 外部 IP の禁止, OS Login 必須, ロケーションの制限など | 組織(bootstrap 層) | 済(Day 04) |

## 関連

- `docs/GCP.md`: IAM, Cloud Identity との違い, SA, サービスエージェント, ADC
- `docs/CICD.md`: WIF と STS, plan 用と apply 用の SA を分ける理由
- `docs/terraform.md`: 層を足すとき(CI の SA と WIF の許可)
- `tasks/part1-platform/03-org-policy-iam.md`: P4 組織ポリシー, P5 最小権限
- `tasks/part2-network/05-firewall-nat.md`: N9 ファイアウォールポリシー(Day 15 で `allow-iap-ssh` を移す)
