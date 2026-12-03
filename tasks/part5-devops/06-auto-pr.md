# 第5部 開発基盤の自動化 / 自動プルリクエスト

> 出典: gcp-project-all.md 第5部「自動プルリクエスト」E7〜E11

## このセクションのゴール

依存更新、スキーマ変更、新規パイプラインの雛形、ドリフト、最適化の提案という5種類の変更を、機械が PR(または Issue)として出す。どの PR も人の PR と同じ必須チェックと承認を通り、自動マージしてよい範囲だけが自動でマージされる。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| E7 | 依存関係の更新 | 必須 | 3h | 6(2027-02-15) | E1、E2、E12 の GKE(先に devtools クラスタだけ作る) |
| E8 | スキーマ起点の生成 | 必須 | 4h | 6(2027-02-15) | E2、E3、D1、X6 |
| E9 | 雛形からの新規作成 | 必須 | 3h | 6(2027-02-15) | E2、E5 |
| E10 | ドリフト検出 | 必須 | 2h | 7(2027-03-15) | E2、E5-R11 |
| E11 | 最適化の提案 | 必須 | 3h | 7(2027-03-15) | X3、X5、E2 |

## 前提

- E1 のルールセットと E2 の `ci-gate` が動いている。
- 自動 PR を出す主体として、用途別の GitHub App を作れる(組織の管理者権限がある)。

## 自動 PR の共通規約

全 E7〜E11(および E12 のエージェント、M12 の昇格 PR)に適用する。

| 項目 | 規約 |
| --- | --- |
| 作成者 | 用途ごとに別の GitHub App(`renovate-bot`、`codegen-bot`、`drift-bot`、`optimizer-bot`)。`GITHUB_TOKEN` で作った PR は他のワークフローを起動しないので使わない |
| ブランチ名 | `bot/<種別>/<短い説明>`(例: `bot/codegen/s1-schema-v3`) |
| タイトル | Conventional Commits(`chore(deps): ...`、`feat(schema): ...`、`fix(drift): ...`、`perf(bq): ...`) |
| ラベル | `automated` と種別ラベル(`deps`、`codegen`、`scaffold`、`drift`、`optimization`)。自動マージ対象は `automerge` を追加 |
| 本文 | 生成のきっかけ(コミット、スケジュール、ジョブID)、生成コマンド、検証方法、人が見るべき点 |
| 自動マージ | `automerge` ラベルがあり、必須チェックがすべて成功し、CODEOWNERS の対象が `/infra/github/` と `/.github/` を含まない場合だけ。GitHub の auto-merge(マージキュー経由)を使う |
| S7 での識別 | 作成者が App(`[bot]` 接尾辞)であることで機械の PR と判定する(E18-R4) |

---

## E7 依存関係の更新

- 区分: 必須
- 想定工数: 3h
- 関門: 6(2027-02-15)
- 依存: E1、E2、devtools の GKE クラスタ

### 目的

依存の更新を人が追いかけなくてよい状態にする。後半合格条件「依存更新」(Renovate の PR が自動で開き、パッチ更新は CI 通過後に自動でマージされる)を満たす。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| renovate.json5 | リポジトリ側の設定 |
| k8s/devtools/renovate/ | CronJob、ServiceAccount、ConfigMap(自前運用の Renovate) |
| infra/devtools/renovate.tf | GitHub App の秘密鍵を置く Secret Manager、KSA と GSA の連携 |

### 詳細要件

- [ ] E7-R1 Renovate を devtools の GKE で CronJob として動かす(例: 平日の毎朝1回)。イメージは公式の `renovate/renovate` をダイジェストで固定し、E4 の経路で再署名するか、Binary Authorization の許可対象にするかを決める。
- [ ] E7-R2 GitHub への認証は GitHub App。App の秘密鍵は Secret Manager に置き、Secret Manager CSI ドライバか起動時の取得で Pod に渡す。GCP への認証は Workload Identity 連携で行い、サービスアカウント鍵を作らない。
- [ ] E7-R3 対象マネージャを有効にする: `terraform`(プロバイダとモジュール)、`dockerfile`(ベースイメージ。ダイジェストの固定 `pinDigests: true`)、`gomod`、`pip_requirements`/`poetry`/`pep621`、`github-actions`(SHA 固定、E2-R10)、`kustomize`/`helm-values`。
- [ ] E7-R4 `packageRules` で自動マージの範囲を決める。
  - `matchUpdateTypes: ["patch", "digest", "pin"]` → `automerge: true`、`automergeType: "pr"`、`platformAutomerge: true`、ラベル `automerge`
  - `minor` と `major` → `automerge: false`、レビュー必須
  - Terraform プロバイダの `google`/`google-beta` は patch でも自動マージしない(plan の差分が出やすいため)など、例外を決めて理由を書く
  - `minimumReleaseAge`(例: 3日)で公開直後の版を避ける
- [ ] E7-R5 PR の量を抑える。`prConcurrentLimit`、`prHourlyLimit`、関連するパッケージの `groupName` を設定する。
- [ ] E7-R6 Renovate のダッシュボード Issue(`dependencyDashboard: true`)を有効にする。

### 受け入れ基準

- [ ] 古い版に固定した依存を1つ置くと、次回の実行で PR が開く。
- [ ] patch の PR は CI 通過後に人の承認なしでマージされる(承認を要求するルールセットとの関係を確かめ、必要なら Renovate 用 App にだけ承認を代替させる方法を ADR に書く)。
- [ ] minor/major の PR は承認待ちで止まる。
- [ ] Renovate の Pod にサービスアカウント鍵がマウントされていない。

### 証拠

- docs/evidence/E7-renovate-pr.png: 自動で開いた PR
- docs/evidence/E7-automerged.png: パッチ更新が自動マージされた履歴

### 関連する設計判断

- docs/adr/0509-automerge-boundary.md(10-design-decisions.md の判断2)

### 注意点

- E1-R3 で承認1件を必須にしていると、自動マージは承認待ちで止まる。ルールセットのバイパスに Renovate の App を入れるのではなく、「patch だけは承認不要」の扱いをどう実現するか(別ルールセットの条件、承認用 App)を先に決める。
- 自前運用の Renovate は GitHub API のレート制限に当たりやすい。実行頻度とキャッシュ(Renovate のリポジトリキャッシュを GCS に置く)を設定する。

---

## E8 スキーマ起点の生成

- 区分: 必須
- 想定工数: 4h
- 関門: 6(2027-02-15)
- 依存: E2、E3、D1、X6

### 目的

S1 と S2 のスキーマ定義を唯一の正とし、そこから BigQuery のテーブル定義、Dataform のソース宣言、Beam の型定義を機械で作る。後半合格条件「スキーマ起点の生成」(スキーマを変える PR をマージすると、生成された PR が自動で開き、それをマージすると無停止で mart まで届く)を満たす。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| schemas/s1/flow_record.proto(または .avsc) | S1 のスキーマ(D1 で作ったものをここに集約) |
| schemas/s2/inference_trace.proto | S2 のスキーマ |
| tools/codegen/ | 生成器本体(Go 推奨)。テンプレートとテスト |
| .github/workflows/codegen.yml | `schemas/**` の main への push で動き、PR を開く |
| infra/data/generated/bq_tables_s1.tf.json など | 生成された BigQuery テーブル定義 |
| dataform/definitions/sources/generated_*.sqlx | 生成されたソース宣言 |
| pipelines/beam/generated/ | 生成された型定義(Java のレコード、Python の `NamedTuple`/dataclass) |

### 詳細要件

- [ ] E8-R1 生成対象とその出力先を固定する。生成物のファイル先頭に「生成物であり手で編集しない」旨と、生成元スキーマのハッシュを書く。
- [ ] E8-R2 型の対応表を作る(Protobuf/Avro → BigQuery → Beam)。`int64`→`INT64`、`google.protobuf.Timestamp`→`TIMESTAMP`、`repeated`→`REPEATED`、`optional`/null 許容→`NULLABLE` など。未対応の型は生成を失敗させる。
- [ ] E8-R3 互換性を検査する。スキーマの変更が後方互換(列の追加で既定値あり、削除なし、型変更なし)であることを `buf breaking`(Protobuf)か Avro の互換性チェックで確かめ、互換でない変更は PR の時点で失敗させる。Pub/Sub のスキーマのリビジョン(`gcloud pubsub schemas commit`)とも整合させる。
- [ ] E8-R4 トリガーは `schemas/**` を変えた PR が main にマージされたこと。`codegen.yml` が生成を走らせ、差分があれば `codegen-bot` で PR を開く(共通規約に従う。ラベル `codegen`、自動マージはしない)。
- [ ] E8-R5 生成 PR の本文に、X6 で決めた適用順序(Pub/Sub スキーマ → BigQuery の列追加 → Beam の更新 → Dataform → Iceberg)を書き、E5 のデプロイがその順で動くことを確かめる。順序が1つの PR で守れない場合は、PR を2つに分けて生成する。
- [ ] E8-R6 CI に「生成物が最新か」の検査を足す。生成を再実行して差分が出たら失敗させ、手編集を防ぐ。
- [ ] E8-R7 生成器の単体テストを書く(型の対応、互換性違反の検出)。

### 受け入れ基準

- [ ] S1 に列を1つ足す PR をマージすると、数分以内に生成 PR が自動で開く。
- [ ] 生成 PR をマージすると、Dataflow のジョブを止めずに新しい列が mart まで届く(X6 と同じ確認)。
- [ ] 列を削除するスキーマ変更の PR は互換性検査で失敗する。
- [ ] 生成物を手で書き換えた PR は「生成物が最新か」の検査で失敗する。

### 証拠

- docs/evidence/E8-codegen-pr.png: 自動で開いた生成 PR
- docs/evidence/E8-schema-to-mart.txt: 新しい列が mart に現れたことのクエリ結果

### 関連する設計判断

- X6 の ADR(第4部)を後半の仕組みで更新する

### 注意点

- マージ後のワークフローが PR を作るには `GITHUB_TOKEN` ではなく App のトークンが必要(共通規約)。
- BigQuery のテーブルを Terraform で管理していると、列の追加は in-place で済むが、列の型変更や順序変更は再作成になる。`deletion_protection` を必ず付ける。

---

## E9 雛形からの新規作成

- 区分: 必須
- 想定工数: 3h
- 関門: 6(2027-02-15)
- 依存: E2、E5

### 目的

新しいデータ経路を足すときの定型作業を1コマンドにする。E12 のエージェントにも同じコマンドを使わせ、生成物の形をそろえる。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| tools/scaffold/ | 雛形の生成コマンド(Go の CLI。`text/template` か cookiecutter 相当) |
| tools/scaffold/templates/ | Beam、Terraform、Dataform、CI の雛形 |
| .github/workflows/scaffold.yml | `workflow_dispatch`(入力: パイプライン名、ソース種別)で動き PR を開く |

### 詳細要件

- [ ] E9-R1 コマンドの形を決める。例: `go run ./tools/scaffold new-pipeline --name s8-foo --source pubsub --sink bigquery`。名前の書式(英小文字とハイフン)を検証し、既存と重なれば失敗させる。
- [ ] E9-R2 1回の実行で次をまとめて作る。
  - `pipelines/beam/<name>/`: パイプラインの骨組み、TestStream を使った単体テスト1つ
  - `infra/data/pipelines/<name>.tf`: トピック、サブスクリプション、デッドレター、BigQuery の raw テーブル、専用サービスアカウントと IAM(データセット単位)
  - `dataform/definitions/staging/<name>.sqlx` とソース宣言
  - `.github/filters.yml` への追記と、E5 の Flex テンプレートのビルド対象への追記
- [ ] E9-R3 実行の入口を2つ用意する。手元のコマンドと、GitHub Actions の `workflow_dispatch`。後者は `scaffold-bot`(または `codegen-bot`)で PR を開く(ラベル `scaffold`、自動マージしない)。
- [ ] E9-R4 生成直後の PR が E2、E3、E6 をすべて通ることを確かめる。通らない雛形は雛形のバグとして直す。
- [ ] E9-R5 雛形自体のテストを書く(一時ディレクトリに生成し、`terraform validate`、`go build`、`dataform compile` が通る)。

### 受け入れ基準

- [ ] `workflow_dispatch` を1回実行すると、4種類のファイルを含む PR が開く。
- [ ] その PR が必須チェックをすべて通る。
- [ ] 不正な名前や既存と重なる名前では失敗する。

### 証拠

- docs/evidence/E9-scaffold-pr.png: 生成された PR とファイル一覧

### 注意点

- 雛形のラベル、CMEK、外部IPなしの設定が E6 のポリシーに合っていないと、生成した PR がすべて落ちる。雛形を E6 と同じ PR で更新する。

---

## E10 ドリフト検出

- 区分: 必須
- 想定工数: 2h
- 関門: 7(2027-03-15)
- 依存: E2、E5-R11

### 目的

コードと実環境の差を毎晩見つける。後半合格条件「ドリフト検出」(コンソールで手作業の変更を1つ入れると、次の検出で PR か Issue が作られる)を満たす。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| .github/workflows/drift.yml | `schedule`(毎晩、例: JST 03:00 = `0 18 * * *`)と `workflow_dispatch` |
| tools/drift/summarize.py | plan の JSON からドリフトの要約を作る |

### 詳細要件

- [ ] E10-R1 全層(bootstrap、network、platform、data、github)で `terraform plan -detailed-exitcode -refresh-only` と通常の plan を実行する。終了コード2をドリフトとみなす。
- [ ] E10-R2 認証は plan 用の読み取り専用 ID(E2-R3)を使う。
- [ ] E10-R3 ドリフトの種類で出し方を分ける。
  - 実環境側の変更をコードに取り込むべきもの(例: 手で付けたラベル)→ コードを書き換えた PR を `drift-bot` で開く(ラベル `drift`)。自動で書き換えられない場合は Issue にする
  - コード側に戻すべきもの(例: 手で消したファイアウォールルール)→ Issue を開き、次の apply で戻ることを書く
  - どちらかの判断基準(例: IAM とネットワークは常にコードに戻す)を runbook に書く
- [ ] E10-R4 同じドリフトで Issue を重複して作らない。タイトルに層とリソースアドレスのハッシュを入れ、既存の Issue があれば更新する。
- [ ] E10-R5 Config Sync / Argo CD 側のドリフト(GKE)は E5-R3 の自動修復で戻る。その記録も E10 の要約に含める。

### 受け入れ基準

- [ ] コンソールでバケットのラベルを1つ変えると、次の実行で PR か Issue ができる。
- [ ] ドリフトがない夜は何も作られない。
- [ ] 同じドリフトが2晩続いても Issue は1つだけ。

### 証拠

- docs/evidence/E10-drift-issue.png: 作られた Issue か PR

### 注意点

- Pub/Sub のサブスクリプションや Dataflow が自動で変える値(例: 期限)、GKE の自動アップグレードで変わる値がドリフトとして毎晩出ることがある。`lifecycle.ignore_changes` で除外する対象を記録する。

---

## E11 最適化の提案

- 区分: 必須
- 想定工数: 3h
- 関門: 7(2027-03-15)
- 依存: X3、X5、E2

### 目的

X3 と X5 で手でやった分析を毎週自動で回し、BigQuery の物理設計の改善を PR として出す。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| tools/optimizer/ | 提案ジョブ(Python か Go) |
| tools/optimizer/queries/ | `INFORMATION_SCHEMA.JOBS`、`INFORMATION_SCHEMA.TABLE_STORAGE` を読むクエリ |
| .github/workflows/optimizer.yml | `schedule`(週1回、例: 月曜 JST 06:00) |

### 詳細要件

- [ ] E11-R1 入力を決める。
  - 直近7日の `region-asia-northeast1.INFORMATION_SCHEMA.JOBS_BY_PROJECT`(テーブル別の走査バイト数、スロット時間、WHERE 句の列)
  - BigQuery の推奨事項(Recommender の `google.bigquery.table.PartitionClusterRecommender`)
  - テーブルの現在のパーティション列とクラスタ列(Terraform のコード)
- [ ] E11-R2 提案の規則を決める。例: よく絞り込まれる列がクラスタ列に入っていない、パーティション列で絞られていないクエリが多い、推奨事項が出ている。提案ごとに推定削減量(走査バイト数)を出す。
- [ ] E11-R3 提案を Terraform(または Dataform の `bigquery { partitionBy, clusterBy }`)の変更として PR にする(`optimizer-bot`、ラベル `optimization`、自動マージしない)。本文に根拠のクエリ結果と推定削減量を載せる。
- [ ] E11-R4 パーティション列の変更はテーブルの再作成になる。PR 本文で再作成の要否と手順を明記し、再作成が必要な提案はドラフト PR にする。
- [ ] E11-R5 提案がない週は PR を作らない。前週と同じ提案は既存の PR を更新する。
- [ ] E11-R6 実行する ID には `bigquery.resourceViewer` と `recommender.bigqueryPartitionClusterRecommendationsViewer` 相当の読み取り権限だけを与える。

### 受け入れ基準

- [ ] クラスタ列のないテーブルに、特定の列で絞るクエリを繰り返し流すと、次の実行でクラスタ列を足す PR が開く。
- [ ] PR に推定削減量と根拠が載っている。

### 証拠

- docs/evidence/E11-optimizer-pr.png: 提案 PR

### 注意点

- 推奨事項は十分なクエリ履歴がたまらないと出ない。生成器でクエリ負荷を作るスクリプトを用意しておく。
- `INFORMATION_SCHEMA.JOBS` の参照はリージョン修飾が必要。境界の内側から実行する。
