# Day 40 — Renovate の自前運用と ML の CI

- 目安日: 2027-02-09(火) / 後半第4週(区切り2) / 約5h
- 系統: D(第5部)約3h・E(第6部)約2h
- 次の関門: 関門6(2027-02-15)まであと3作業日(今日を含む)
- 配送ルール: Day 38 で配送経路(E1〜E5)が開通済み。main への変更はすべてプルリクエスト経由にする。コンソール操作(調査を除く)と手元からの apply はしない。

## 今日のゴール

devtools に GKE クラスタを用意して Renovate を自前で動かし、Terraform プロバイダ、ベースイメージ、Go と Python の依存に更新のプルリクエストを出させる。ML 側はパイプライン定義のコンパイルと部品の単体テストをプルリクエストで走らせる。

## 作業

### 系統D: E7 依存関係の更新(参照: [06-auto-pr.md](../../part5-devops/06-auto-pr.md))

- [ ] devtools の GKE クラスタ(ゾーン、Spot、外部IPなし、Workload Identity 連携)を Terraform で作る。後の E12 でサンドボックスのノードプールを足す前提にする
- [ ] Renovate を CronJob として動かす。GitHub への認証は GitHub App のインストールトークンにする(個人のトークンを置かない)
- [ ] renovate.json で、terraform、dockerfile、gomod、pip_requirements(または poetry)を対象にする
- [ ] パッチ更新は CI 通過後に自動マージ、それ以外は人の承認にする規則を書く。マージキューと両立するか確かめる

### 系統E: M13 ML の CI(参照: [04-monitoring-continuous-training.md](../../part6-ml/04-monitoring-continuous-training.md))

- [ ] ml/ の変更でパイプライン定義のコンパイルと部品の単体テストが走るジョブを ci.yml に足す
- [ ] 学習用イメージを E4 の供給網(ビルド、SBOM、署名、スキャン)に通す
- [ ] ML のジョブも ci-gate に集約する

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| infra/devtools/gke.tf | devtools の GKE クラスタ |
| k8s/devtools/renovate/、renovate.json | Renovate の CronJob と設定 |
| .github/workflows/ci.yml(ml ジョブ) | パイプラインのコンパイルと単体テスト |

## 完了条件

- [ ] Renovate の更新プルリクエストが自動で開く
- [ ] パッチ更新のプルリクエストが CI 通過後に自動でマージされる
- [ ] 部品の単体テストを壊すと、ML のジョブが落ちてマージできない

## 終了時の片付け

- Dataflow のストリーミングジョブをドレインし、GKE の各ノードプールを0台にする([費用の管理](../../00-common/04-cost-management.md))
- devtools の GKE ノードプールを0台にする(Renovate の実行時間だけ起こす)

## 詰まったとき

- GitHub App の権限設定で詰まったら、系統E の単体テストを書き進める
- 学習イメージのスキャンで重大な脆弱性が出たら、ベースイメージの選定を系統D の Renovate の作業と合わせて見直す
