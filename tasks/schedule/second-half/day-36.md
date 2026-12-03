# Day 36 — 署名の強制と GitOps、パイプラインの部品

- 目安日: 2027-01-30(土) / 後半第2週(区切り1) / 約5h
- 系統: D(第5部)約3h・E(第6部)約2h
- 次の関門: 関門6(2027-02-15)まであと7作業日(今日を含む)
- 配送ルール: 配送経路(E1〜E5)の開通前。手元からの apply は Day 38 までの暫定とし、変更はできるだけプルリクエストで入れる。

## 今日のゴール

Binary Authorization で署名のないイメージを GKE から拒否し、GKE への配備を GitOps に切り替える。ML 側は Kubeflow Pipelines の部品(データ検証と特徴量)を作る。

## 作業

### 系統D: E4 供給網(参照: [03-supply-chain.md](../../part5-devops/03-supply-chain.md))

- [ ] Binary Authorization のポリシーを Terraform で定義し、GKE クラスタで強制する。システム名前空間の例外を最小限にする
- [ ] 署名のないイメージの Pod を作ろうとして拒否されることを確かめ、出力を docs/evidence/ に残す

### 系統D: E5 継続的デプロイ(参照: [04-continuous-deploy.md](../../part5-devops/04-continuous-deploy.md))

- [ ] Config Sync と Argo CD のどちらを使うかを決める(プル型 GitOps の ADR の材料にする)
- [ ] k8s/ の構成を環境別(prod、preview)に整理し、Kustomize か Helm で差分を表す
- [ ] 選んだ仕組みを Terraform か Fleet の機能で GKE に入れ、k8s/ を同期対象にする
- [ ] 生成器、配信API、再処理ワーカーの Deployment を GitOps の管理下に移す。手で kubectl apply した資源を残さない

### 系統E: M5 パイプライン定義(参照: [02-training-evaluation.md](../../part6-ml/02-training-evaluation.md))

- [ ] Kubeflow Pipelines の SDK で、データ検証の部品(スキーマ、欠損、範囲)と特徴量の部品を書く
- [ ] 各部品をコンテナにし、入力と出力を Artifact として渡す
- [ ] 学習データの版(M4 の識別子)をパイプラインの引数にする

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| infra/platform/binauthz.tf | Binary Authorization のポリシーと証明者 |
| k8s/base/、k8s/overlays/ | GitOps の同期対象 |
| infra/platform/gitops.tf | Config Sync か Argo CD の導入 |
| ml/pipeline/components/ | データ検証と特徴量の部品 |

## 完了条件

- [ ] 署名のないイメージの Pod 作成が拒否される
- [ ] k8s/ のマニフェストを変えたプルリクエストをマージすると、手を触れずに GKE へ反映される
- [ ] データ検証の部品が、不正値を含む入力で失敗する

## 終了時の片付け

- Dataflow のストリーミングジョブをドレインし、GKE の各ノードプールを0台にする([費用の管理](../../00-common/04-cost-management.md))
- GitOps のコントローラは残してよいが、ノードは0台にする

## 詰まったとき

- Binary Authorization でシステム Pod まで止まったら、例外の設定を見直すあいだ系統E の部品作りに移る
- GitOps の同期で詰まったら、系統E のパイプラインの部品を先に進める
