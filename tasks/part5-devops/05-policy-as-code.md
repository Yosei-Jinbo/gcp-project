# 第5部 開発基盤の自動化 / 配送の土台(ポリシーをコードで)

> 出典: gcp-project-all.md 第5部「配送の土台」E6

## このセクションのゴール

Terraform の plan をマージ前に機械で検査し、禁止された構成(外部IP、CMEK なしのバケット、ラベルなし)を含む PR はマージできない。あわせて、組織ポリシーのカスタム制約を1つ書き、PR 検査をすり抜けた場合でも API の時点で拒否されるよう二重に守る。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| E6 | ポリシーをコードで | 必須 | 3h | 6(2027-02-15) | E2、P4、P6 |

## 前提

- E2-R3 で plan の JSON(`plan.json`)が成果物として保存されている。
- P4 の組織ポリシー6つが強制されている。

---

## E6 ポリシーをコードで

- 区分: 必須
- 想定工数: 3h
- 関門: 6(2027-02-15)
- 依存: E2、P4、P6

### 目的

組織ポリシー(P4)は「作る瞬間」に止めるが、エラーが apply の段階で出るため手戻りが大きい。PR の時点で同じ規則を検査し、レビュー前に問題を返す。エージェントの PR(E12)が禁止構成を提案した場合も、人のレビューに届く前に落とす。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| policy/terraform/*.rego | Conftest(OPA)のポリシー |
| policy/terraform/*_test.rego | ポリシーの単体テスト(`opa test`) |
| policy/terraform/testdata/ | 合格と不合格の plan.json の見本 |
| .github/workflows/ci.yml の `policy-check` ジョブ | plan.json に対する検査 |
| infra/bootstrap/org_policy_custom.tf | カスタム制約と、それを強制するポリシー |
| docs/adr/0508-policy-engine.md | 検査エンジンの選定 |

GCP 上に作るリソース: `google_org_policy_custom_constraint` 1つ以上、`google_org_policy_policy`(カスタム制約の強制)。

### 詳細要件

- [ ] E6-R1 検査エンジンを Conftest(OPA/Rego)と `gcloud beta terraform vet`(Policy Library の制約テンプレート)のどちらかに決める。観点は、ローカルとCIで同じように動くか、ポリシーの単体テストの書きやすさ、GCP の組織ポリシーとの対応づけ、保守の継続性。決めた理由を ADR 0508 に書く。以下は Conftest を前提に書くが、terraform vet を選ぶ場合は同じ3規則を制約として書く。
- [ ] E6-R2 最低限の3規則を書く。plan.json の `resource_changes[]` のうち `change.actions` に `create` か `update` を含むものを対象にする。
  - 外部IPの禁止: `google_compute_instance` の `network_interface[].access_config` が空でないもの、`google_container_node_pool` の `node_config` に公開ノードの指定があるもの、Dataflow のジョブ/テンプレート起動で `ip_configuration = "WORKER_IP_PUBLIC"` のものを拒否
  - CMEK なしのバケットの禁止: `google_storage_bucket` で `encryption[0].default_kms_key_name` が未設定のものを拒否。BigQuery データセットの `default_encryption_configuration` と Pub/Sub トピックの `kms_key_name` も同じ規則に含める(P6 の範囲)
  - ラベル必須: ラベルを持てるリソースで、`env`、`owner`、`cost-center`(または課題で決めたキー)のいずれかが欠けているものを拒否。キーの一覧は 00-common/03-global-rules.md の命名規約に合わせる
- [ ] E6-R3 例外の書き方を決める。リソースに `policy-exception=<ADR番号>` ラベルを付けた場合だけ例外を認める、などの規則にし、例外の一覧を検査結果に出す。例外なしで進めるならその旨を書く。
- [ ] E6-R4 各規則に `opa test` の単体テストを書く(合格例1つ、不合格例1つ以上)。テストは E2 の CI で毎回動かす。
- [ ] E6-R5 CI のジョブ `policy-check` で、層ごとの plan.json に `conftest test --policy policy/terraform plan.json` を実行する。違反があればリソースのアドレスと規則名を PR にコメントする。E1 の必須チェックに `policy-check` を追加する(または `ci-gate` の `needs` に入れる)。
- [ ] E6-R6 組織ポリシーのカスタム制約を1つ書く。候補(いずれか1つ以上):
  - GKE クラスタで `privateClusterConfig.enablePrivateNodes == true` を必須にする(`container.googleapis.com/Cluster`)
  - GKE ノードプールで Spot VM 以外を禁止する(費用管理)
  - Cloud Storage のバケットで `retentionPolicy` の上限を決める
  - 定義は `resource_types`、`method_types`(CREATE、UPDATE)、`condition`(CEL)、`action_type = "ALLOW"` か `"DENY"` を明記する
- [ ] E6-R7 カスタム制約は最初にドライラン(`dry_run_spec`)で入れ、既存リソースに違反がないことを確かめてから強制する。
- [ ] E6-R8 PR 検査(E6-R2)と組織ポリシー(P4、E6-R6)の対応表を docs/runbook.md に置く。どの規則がどちらで守られているかを一覧にする。

### 受け入れ基準

- [ ] 外部IP付きの VM を足す PR、CMEK なしのバケットを足す PR、ラベルのないリソースを足す PR で、それぞれ `policy-check` が失敗し、違反したリソースのアドレスが表示される。
- [ ] `opa test policy/terraform -v` がすべて成功する。
- [ ] カスタム制約に違反するリソースを `gcloud` で直接作ろうとすると、`customConstraints/custom.xxx` の違反で拒否される。
- [ ] `gcloud org-policies describe custom.xxx --organization=...` で強制状態が確認できる。

### 証拠

- docs/evidence/E6-policy-violation.png: 3規則それぞれで止まった PR(1枚にまとめてもよい)
- docs/evidence/E6-opa-test.txt: 単体テストの出力
- docs/evidence/E6-custom-constraint-denied.txt: カスタム制約による拒否

### 関連する設計判断

- docs/adr/0508-policy-engine.md

### 注意点

- plan.json の `after` には、apply 時まで決まらない値(`after_unknown`)がある。キー名やラベルが既知の値として入っているかを確認し、不明の場合の扱い(拒否するか通すか)を決める。
- モジュール経由のリソースはアドレスが `module.x.google_storage_bucket.y` になる。Rego では `type` で絞り、アドレスには依存しない。
- カスタム制約が対応しているリソース種別とフィールドは限られる。書く前に対応表を確認する。
