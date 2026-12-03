# 第5部 開発基盤の自動化 / 配送の土台(プルリクエストごとの検証環境)

> 出典: gcp-project-all.md 第5部「配送の土台」E3

## このセクションのゴール

PR を開くと、その PR 専用の BigQuery データセットと GKE の名前空間が作られ、変更したパイプラインが小さなデータで実行される。結果が検査として PR に返り、PR を閉じると環境は跡形もなく消える。人の PR、Renovate の PR、エージェントの PR がすべて同じ検証を受ける。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| E3 | プルリクエストごとの検証環境 | 必須 | 6h | 6(2027-02-15) | E1、E2、P7、D7、D19、N11 |

## 前提

- E2 の `changes` ジョブで変更パスが判定できる。
- platform の GKE クラスタ(P7)と Dataform のリリース構成(D19)がある。
- VPC Service Controls(N11)の上りルールで CI の ID が境界内の API を呼べる。

---

## E3 プルリクエストごとの検証環境

- 区分: 必須
- 想定工数: 6h
- 関門: 6(2027-02-15)
- 依存: E1、E2、P7、D7、D19、N11

### 目的

マージ前に「本番と同じ形のデータ経路で動く」ことを確かめる。課題書の後半合格条件「変更の一周」で、PR が検証環境での実行を通ることが求められている。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| .github/workflows/preview.yml | PR の opened/synchronize/reopened で作成・実行、closed で破棄 |
| .github/workflows/preview-janitor.yml | 毎日動き、閉じた PR の取り残しを消す |
| infra/preview/ | 検証環境の Terraform(PR 番号を変数にとるルートモジュール。状態は `preview/pr-<番号>/` の接頭辞) |
| k8s/overlays/preview/ | Kustomize のオーバーレイ(名前空間、縮小したレプリカ数、検証用の設定) |
| dataform/workflow_settings.yaml | `vars` と `datasetSuffix` で PR ごとのデータセットに出力する設定 |
| tools/preview/run_smoke.sh | 生成器 → パイプライン → 正解比較を1回流す検証スクリプト |
| docs/adr/0503-preview-environment-scope.md | 本番とどこまで同じにするかの判断 |

GCP 上に作るもの(PR ごと):

| リソース | 命名 | Terraform リソース |
| --- | --- | --- |
| BigQuery データセット(raw/staging/mart をまとめた1つ、または3つ) | `pr_<番号>_raw`、`pr_<番号>_staging`、`pr_<番号>_mart` | `google_bigquery_dataset` |
| Pub/Sub トピックとサブスクリプション | `s1-flow-pr-<番号>` | `google_pubsub_topic`、`google_pubsub_subscription` |
| GKE 名前空間 | `pr-<番号>` | Kustomize で作る(Terraform では作らない) |
| Kubernetes サービスアカウント | `pr-<番号>/preview-runner` | Kustomize |
| Dataflow ジョブ(任意) | `s1-agg-pr-<番号>` | Flex テンプレートの起動(E5-R6) |

### 詳細要件

- [ ] E3-R1 命名規約を決め、docs/runbook.md に書く。PR 番号を必ず含め、ラベル `env=preview`、`pr=<番号>`、`owner=ci` を全リソースに付ける(E6 のラベル必須ポリシーと整合させる)。
- [ ] E3-R2 作成のトリガーは `pull_request` の opened、synchronize、reopened。対象は E2 の判定で `beam`、`dataform`、`k8s`、`terraform`(data 層)のいずれかが変わった PR に限る。ドキュメントだけの PR では作らない。
- [ ] E3-R3 破棄のトリガーは `pull_request` の closed(マージ、クローズの両方)。`terraform destroy`、`kubectl delete namespace pr-<番号>`、Dataflow ジョブのキャンセルを行う。
- [ ] E3-R4 破棄漏れの対策として、janitor ワークフローを毎日動かす。`env=preview` ラベルのデータセットとトピック、`pr-` で始まる名前空間を列挙し、対応する PR が閉じていれば消す。BigQuery データセットには既定のテーブル有効期限(例: 1日)も付けて二重に守る。
- [ ] E3-R5 検証の中身を決める。
  - 生成器を固定シード・毎秒数十件・数分間で動かし、PR 用トピックに送る
  - 変更した Beam パイプラインを Flex テンプレート(E5-R6)か DirectRunner で PR 用トピックから読ませ、PR 用データセットに書く
  - Dataform を `datasetSuffix = pr_<番号>` で実行し、アサーションを通す
  - mart の集計を生成器の正解と比べ、一致したら成功
  - 結果を PR にコメントし、チェック名 `preview-verify` で報告する。後で E1 の必須チェックに追加する
- [ ] E3-R6 境界と IAM の扱いを決める。
  - 検証環境は本番と同じ境界(data-proc、data-lake、platform)の中に作る。境界の外に作ると N11 の下りルールを緩める必要が出るため
  - CI の ID には、`pr_` で始まるデータセットだけに効く権限を与える。データセット作成権限はプロジェクト単位でしか与えられないので、IAM Conditions(`resource.name.startsWith(...)`)で絞れる範囲を調べ、絞れない部分を ADR 0503 に書く
  - GKE の名前空間には NetworkPolicy の既定拒否(P8)を同じく適用し、本番の名前空間へ通信できないようにする
  - 本番のデータセットは読み取りも許さない。検証データは生成器だけで作る
- [ ] E3-R7 費用の上限を決める。PR 用 Dataflow ジョブのワーカー数上限を1〜2、実行時間の上限(例: 15分でキャンセル)、同時に存在できる検証環境の数(例: 3)を決め、超えたら待たせる。
- [ ] E3-R8 Terraform の状態は PR ごとに分ける。同じ PR に連続 push があっても状態がぶつからないよう、`concurrency` を PR 番号で直列にする。

### 受け入れ基準

- [ ] PR を開くと `bq ls --filter labels.pr:<番号>` で PR 用データセットが見え、`kubectl get ns pr-<番号>` が存在する。
- [ ] `preview-verify` のチェックが PR に付き、正解との一致・不一致が表示される。
- [ ] 集計を壊す変更を入れた PR で `preview-verify` が失敗する。
- [ ] PR を閉じると数分以内に、データセット、トピック、名前空間がすべて消える(`bq ls`、`gcloud pubsub topics list --filter=labels.pr=<番号>`、`kubectl get ns` で0件)。
- [ ] CI の ID で本番の mart を読もうとすると拒否される。

### 証拠

- docs/evidence/E3-preview-created.txt: 作成直後のリソース一覧
- docs/evidence/E3-preview-verify.png: PR 上の検証結果
- docs/evidence/E3-preview-destroyed.txt: 破棄後に0件であることの出力

### 関連する設計判断

- docs/adr/0503-preview-environment-scope.md(課題書「プルリクエストごとの検証環境を、どこまで本番と同じにするか」。10-design-decisions.md を参照)

### 注意点

- Dataflow のストリーミングジョブは起動に数分かかる。PR ごとに起動すると CI が長くなるので、DirectRunner で済ませる範囲と Dataflow で動かす範囲を分ける判断が必要。
- Dataform の `datasetSuffix` は宣言(`declarations`)のソースには効かない。raw を PR 用に向けるには変数でソースのデータセット名を切り替える。
- フォークからの PR では Workload Identity の認証が通らない。単一組織で進めるので、フォークは対象外と明記する。
