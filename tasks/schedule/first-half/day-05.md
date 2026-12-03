# Day 05 — 関門1: 最短経路を端から端まで通す

- 目安日: 2026-12-09(水) / 第1週 / 約5h
- 系統: C(第3部)・A(第1部)・B(第2部)
- 次の関門: 関門1(2026-12-09)当日

## 今日のゴール

外部IPのない VM で動かした生成器のデータが、Pub/Sub と BigQuery サブスクリプションを通って raw テーブルに入る。ここまでが CI からの apply で再現でき、関門1の証拠がそろう。

## 作業

### 系統A: P2 Terraform の構成(層の分割)(参照: ../../part1-platform/02-terraform-layers-ci.md)
- [ ] P2-R* infra/platform/ と infra/data/ の層を作り、Day 03 の Pub/Sub、BigQuery、サービスアカウントを data 層へ移す(`terraform state mv` か import ブロック)
- [ ] 層の間は `terraform_remote_state` か出力値の受け渡しで参照し、ID の直書きをなくす

### 系統C: 生成器を VM で動かす(参照: ../../00-common/02-generator.md、../../part3-data/01-ingestion.md)
- [ ] 生成器をコンテナイメージかバイナリにし、platform の Shared VPC サブネット上の VM(外部IPなし、OS Login、sa-generator)で動かす
- [ ] 限定公開の Google アクセス経由で Pub/Sub に届くことを確かめる(閉域化は第2部で行う)
- [ ] D6-R* raw テーブルの件数と、生成器のログの送信件数を突き合わせるスクリプトを tools/ に置く

### 系統B: N2 の確認(参照: ../../part2-network/01-address-plan-shared-vpc.md)
- [ ] サービスプロジェクトの VM がホストのサブネットを使えていることを確認する

### 関門1の確認
- [ ] 組織、7プロジェクト、Shared VPC、Pub/Sub → BigQuery サブスクリプション → raw が動いていることを確かめ、docs/evidence/gate1/ に `gcloud` と `bq` の出力を保存する
- [ ] docs/runbook.md に、起動と破棄の順番を最初の版として書く

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| infra/platform/、infra/data/ | 層の分割 |
| 生成器用 VM | platform、外部IPなし |
| tools/check_counts | 件数の突き合わせ |
| docs/evidence/gate1/ | 関門1の証拠 |

## 完了条件

- [ ] VM から送った件数と raw テーブルの件数が一致する
- [ ] `gcloud compute instances list --format="value(networkInterfaces[0].accessConfigs)"` が空である
- [ ] main へのマージで4層の apply が順に成功する

## 終了時の片付け

- 生成器用 VM を停止する(または Terraform で破棄する)
- 設計判断のメモ: Terraform の状態を4層に分けた理由を docs/adr/ に下書きする(第1部の設計判断、../../part1-platform/08-design-decisions.md)

## 詰まったとき

- 層の移行で状態が壊れそうなら、移行は Day 06 に回し、関門の確認を先に済ませる
