# 第5部 開発基盤の自動化 / 開発環境と計測

> 出典: gcp-project-all.md 第5部「開発環境と計測」E17、E18

## このセクションのゴール

人とエージェントが同じイメージ定義の開発環境を使い、人は境界の中の Cloud Workstations で作業する。GitHub のイベントを S7 として取り込み、デプロイ頻度、変更のリードタイム、変更失敗率、復旧時間の4指標を、人の PR と機械の PR に分けてダッシュボードで比べられる。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| E17 | 開発環境 | 必須 | 3h | 7(2027-03-15) | N2、N11、E4、E12 |
| E18 | 計測 | 必須 | 4h | 7(2027-03-15) | E12-R6、E16、D19、D24 |

## 前提

- E12-R6 の受信口が GitHub のイベントを `github-events` トピックに publish している。
- E5 の Cloud Deploy と GitOps が動き、デプロイの記録が GitHub の Deployments か Cloud Deploy のリリースとして残る。

---

## E17 開発環境

- 区分: 必須
- 想定工数: 3h
- 関門: 7(2027-03-15)
- 依存: N2、N11、E4、E12

### 目的

手元の PC から境界内のデータに触れずに開発できるようにする。エージェントの実行イメージと同じ定義から作ることで、「人の環境では通るがエージェントでは通らない」を防ぐ。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| devenv/Dockerfile | 共通のイメージ定義(ツール類: gcloud、terraform、tflint、go、python、java、dataform CLI、kubectl、conftest) |
| devenv/workstation/Dockerfile | Cloud Workstations 用(`us-central1-docker.pkg.dev/cloud-workstations-images/predefined/code-oss` などを基底にし、共通定義を取り込む) |
| agents/sandbox-image/Dockerfile | エージェント用(共通定義を取り込む。E12) |
| infra/platform/workstations.tf | クラスタ、構成、ワークステーション |
| .github/workflows/build-images.yml | 共通イメージの事前ビルド(E4 の経路に載せる) |

GCP 上に作るリソース: `google_workstations_workstation_cluster`(Shared VPC のサブネット、限定公開エンドポイント)、`google_workstations_workstation_config`、`google_workstations_workstation`(Terraform では `google-beta` プロバイダのものがある)。

### 詳細要件

- [ ] E17-R1 イメージ定義を共通部分(devenv/Dockerfile)と用途別の差分に分け、人用とエージェント用がツールの版まで一致するようにする。ツールの版は1つのファイル(例: `devenv/versions.env`)に集め、Renovate(E7)の更新対象にする。
- [ ] E17-R2 イメージは事前にビルドし、E4 の経路で署名と脆弱性スキャンを通して Artifact Registry に置く。ワークステーションの構成はダイジェストで参照する。
- [ ] E17-R3 Cloud Workstations のクラスタを境界の中(platform か専用プロジェクト。境界内のプロジェクトに置く)に作る。`private_cluster_config { enable_private_endpoint = true }` にし、ワークステーションの VM に外部IPを付けない(`disable_public_ip_addresses = true`)。
- [ ] E17-R4 ワークステーションへの到達経路を決める。限定公開エンドポイントへは PSC で入るか、境界外の手元からは IAP 経由のトンネルを使うか。VPC Service Controls の上りルールに人の ID をどう入れるか(アクセスレベルとの組み合わせ)を調べ、課題書の「許可は3つだけ」(N11)とどう両立させるかを ADR に書く。
- [ ] E17-R5 無操作での自動停止(`idle_timeout`、例: 30分)と最長稼働時間(`running_timeout`、例: 8時間)を短く設定する。永続ディスクは最小にし、CMEK(P6)で暗号化する。
- [ ] E17-R6 ワークステーションのサービスアカウントは開発に必要な最小の権限にする(本番データの読み取りは付けない。検証用データセットの作成は E3 の CI に任せる)。

### 受け入れ基準

- [ ] ワークステーションを起動し、ブラウザの IDE から `terraform`、`go`、`dataform` が使える。
- [ ] 人用とエージェント用のイメージで `devenv/versions.env` の版が一致する(各イメージで版を出力して比較するスクリプト)。
- [ ] ワークステーションの VM に外部IPがない(`gcloud compute instances list` か Cloud Asset Inventory で確認)。
- [ ] 一定時間操作しないと停止する。

### 証拠

- docs/evidence/E17-workstation.png: 起動したワークステーション
- docs/evidence/E17-tool-versions.txt: 2つのイメージの版の比較

### 注意点

- Cloud Workstations のカスタムイメージは、基底イメージの起動スクリプトの約束(`/etc/workstation-startup.d/`)を守らないと IDE が起動しない。
- ワークステーションの起動時に Artifact Registry からイメージを取るので、境界の内外の配置(E4-R10)と整合させる。

---

## E18 計測

- 区分: 必須
- 想定工数: 4h
- 関門: 7(2027-03-15)
- 依存: E12-R6、E16、D19、D24

### 目的

開発活動を自分の分析基盤で測る。後半合格条件「開発活動の記録」(S6 と S7 が BigQuery に入る。PR ごとの費用と、人と機械を分けた4指標がダッシュボードに出る)を満たす。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| schemas/s7/github_event.json(または .avsc) | S7 の格納形式(Webhook の本文は JSON のまま保持し、主要列を抜き出す) |
| infra/devtools/s7.tf | `github-events` トピック、BigQuery サブスクリプション(data-lake の raw へ) |
| dataform/definitions/staging/stg_github_*.sqlx | pull_request、check_suite、deployment、deployment_status、workflow_run の整形 |
| dataform/definitions/mart/mart_dora_daily.sqlx | 4指標の日次集計 |
| dataform/definitions/mart/mart_pr_lifecycle.sqlx | PR 単位の作成〜マージ〜デプロイの時刻 |
| docs/metrics/dora.md | 指標の定義(Knowledge Catalog の用語集にも登録、D29) |
| Data Studio のレポート | 4指標と PR ごとの費用(定義は docs/evidence に保存) |

### S7 の取り込み

- [ ] E18-R1 GitHub App の Webhook で次のイベントを購読する: `pull_request`、`pull_request_review`、`check_suite`、`check_run`、`workflow_run`、`deployment`、`deployment_status`、`push`(main のみ)、`issues`(ラベル)。
- [ ] E18-R2 受信口(E12-R4)で署名を検証したあと、`X-GitHub-Delivery`(重複排除キー)、`X-GitHub-Event`(イベント種別)、受信時刻、本文(JSON)をメッセージにして `github-events` に publish する。BigQuery サブスクリプションで `raw.s7_github_events` に書く(本文は JSON 型の列)。
- [ ] E18-R3 境界の上りルールは E16-R3 と同じく「S7 を書き込む ID」1つに限る(N11 の許可3つのうちの1つ)。
- [ ] E18-R4 人と機械の区別を決める。
  - PR の作成者 `pull_request.user.type == "Bot"` または `login` が `[bot]` で終わる → 機械
  - さらに作成者の App ごとに種別(`renovate`、`codegen`、`scaffold`、`drift`、`optimizer`、`agent`、`ml-promotion`)を付ける対応表を Dataform の参照テーブルに置く
  - エージェントの PR は S6 の `pr_number` とも突き合わせる

### 4指標の定義と計算

| 指標 | 定義(この課題での決め方) | S7 からの計算 |
| --- | --- | --- |
| デプロイ頻度 | 本番環境への成功したデプロイの回数(日次・週次) | `deployment_status.state = 'success'` かつ `deployment.environment` が本番(`prod`、`prod-infra`、`prod-dataflow`)の件数。Cloud Deploy のリリースは、完了時に GitHub の Deployment を作る(または Cloud Deploy の通知を S7 と同じ形で取り込む) |
| 変更のリードタイム | PR の最初のコミットから、その変更を含むデプロイが本番で成功するまでの時間 | `mart_pr_lifecycle` で PR の最初のコミット時刻(`pull_request` の commits、または PR 作成時刻で近似。どちらにしたか明記)と、マージコミットの SHA を含む最初の本番 `deployment_status.success` の時刻の差。中央値と p90 |
| 変更失敗率 | 本番デプロイのうち、障害対応(ロールバック、ホットフィックス、カナリアの自動ロールバック)が必要になった割合 | 失敗とみなす条件を決める: `deployment_status.state in ('failure','error')`、Cloud Deploy のロールバック、`revert` で始まる PR、`hotfix` ラベル。失敗件数 ÷ 本番デプロイ件数 |
| 復旧時間 | 失敗したデプロイから、次に成功したデプロイ(または revert のデプロイ)までの時間 | 失敗デプロイの時刻と、同じ環境で次に `success` になった時刻の差。中央値 |

- [ ] E18-R5 上の定義を docs/metrics/dora.md に書き、判断した点(リードタイムの起点、失敗の条件)を明記する。
- [ ] E18-R6 Dataform で `mart_pr_lifecycle`(PR 1行: 作成者種別、作成、最初の承認、マージ、本番デプロイの各時刻、CI の成否、費用は S6 から)と `mart_dora_daily`(日 × 作成者区分(人/機械)× 指標)を作る。増分テーブルにし、アサーションで重複のないことを確かめる。
- [ ] E18-R7 Data Studio でダッシュボードを作る。4指標を人と機械で並べ、PR ごとの費用(E16)と、機械の PR の種別ごとのマージ率を載せる。
- [ ] E18-R8 データ量が少ないので、指標の値には件数を併記する。比べる期間を決める(例: 関門6以降)。

### 受け入れ基準

- [ ] PR を1本出してマージし本番に届けると、`raw.s7_github_events` に pull_request、check_suite、deployment_status の行が入る。
- [ ] `mart_pr_lifecycle` にその PR が1行で現れ、リードタイムが計算されている。
- [ ] ダッシュボードで4指標が人と機械に分かれて表示される。
- [ ] 同じ配信 ID の Webhook を2回送っても、mart では1件として数えられる。

### 証拠

- docs/evidence/E18-s7-rows.txt: raw のクエリ結果
- docs/evidence/E18-dora-dashboard.png: ダッシュボード

### 注意点

- Webhook は再送されることがある。`X-GitHub-Delivery` で重複を除く。
- マージキュー経由のマージでは、main に入るコミットの SHA が PR の head と異なる。デプロイとの突き合わせはマージコミットの SHA(`pull_request.merge_commit_sha`)で行う。
- Cloud Deploy と GitOps のデプロイは GitHub の Deployments に自動では出ない。どちらの経路も同じ形で記録する仕組みを先に決める。
