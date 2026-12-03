# Day 01 — 初日の費用ガードと seed の立ち上げ

- 目安日: 2026-12-03(木) / 第1週 / 約5h
- 系統: A(第1部)・C(第3部、リポジトリの骨組み)
- 次の関門: 関門1(2026-12-09)まで今日を含めて5作業日

## 今日のゴール

seed プロジェクトと Terraform の状態置き場ができ、予算アラート、課金データの BigQuery エクスポート、BigQuery の走査上限が有効になっている。提出用リポジトリの骨組みが GitHub にある。

## 作業

### 準備: 前提の確認(参照: ../../00-common/01-prerequisites.md)
- [ ] Cloud Identity Free の組織、課金アカウント、独自ドメインの確認が済んでいることを確かめる。未完了なら今日の最優先にする
- [ ] プロジェクト作成の上限(7プロジェクト)に余裕があるかを確認し、足りなければ引き上げを申請する
- [ ] GitHub の組織を作り、非公開リポジトリでブランチ保護を使えるプランかを確認する
- [ ] 自分の管理者アカウントに組織管理者、フォルダ管理者、課金アカウント管理者のロールがあることを確認する

### 系統A: P2 Terraform の構成(bootstrap 層)(参照: ../../part1-platform/02-terraform-layers-ci.md)
- [ ] P2-R* seed プロジェクトと、状態を置く Cloud Storage バケット(バージョニング有効、均一なアクセス制御、東京リージョン)を作る。最初だけローカル状態で apply し、作ったバケットへ `terraform init -migrate-state` で移す
- [ ] infra/bootstrap/ に backend 設定、プロバイダのバージョン固定、共通ラベル(00-common/03-global-rules.md の命名とラベル)を置く
- [ ] 状態のプレフィックスを bootstrap、network、platform、data の4つに分けると決め、backend の prefix 命名を README に書く

### 系統A: P1 組織とフォルダ(着手)(参照: ../../part1-platform/01-org-folders-projects.md)
- [ ] P1-R* bootstrap、platform、data、devtools、external の5フォルダを bootstrap 層で作る

### 初日にやること(参照: ../../00-common/04-cost-management.md)
- [ ] 月額の上限額を決め、予算アラートを50%、80%、100%で Terraform(`google_billing_budget`)に定義する
- [ ] 課金データの BigQuery エクスポート(詳細な使用量コスト)を有効にする。受け先データセットは seed に作る(コンソール操作が必要な部分は runbook に記録する)。置き場所の見直しは X5 で行う
- [ ] BigQuery の1日あたりの走査量上限(プロジェクト単位のカスタム割り当て)を決めて設定する。data-proc、data-lake は Day 02 でプロジェクトを作ったあとに同じ値を入れる

### 系統C: 提出リポジトリの骨組み(参照: ../../00-common/05-deliverables.md)
- [ ] infra/、generator/、pipelines/、dataform/、dags/、k8s/、agents/、ml/、tools/、.github/、docs/adr/、docs/evidence/ を作り、docs/runbook.md の見出しだけ置く
- [ ] docs/adr/0000-template.md に6項目(背景、選択肢、決定、理由、捨てた案とその理由、見直す条件)の雛形を置く

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| seed プロジェクト | 状態、KMS、ログ集約を置く土台 |
| gs://<seed>-tfstate | Terraform の状態バケット |
| infra/bootstrap/ | フォルダ、seed、予算、バックエンド定義 |
| 予算アラート | 50%、80%、100% |
| 課金エクスポート用データセット | seed 内 |
| docs/runbook.md、docs/adr/0000-template.md | 骨組み |

## 完了条件

- [ ] `terraform -chdir=infra/bootstrap plan` が差分なしで終わり、状態が GCS にある
- [ ] `gcloud resource-manager folders list --organization=<ORG_ID>` で5フォルダが出る
- [ ] `gcloud billing budgets list --billing-account=<ID>` で予算が出る
- [ ] 課金エクスポートの設定画面で有効になっている(翌日以降にテーブルが現れる)

## 終了時の片付け

- 課金リソースはまだない。状態バケットと予算は残す

## 詰まったとき

- 組織の作成やドメイン確認で止まった場合は、系統C の生成器(Day 03 の作業、../../00-common/02-generator.md)を先に手元で書き始める
