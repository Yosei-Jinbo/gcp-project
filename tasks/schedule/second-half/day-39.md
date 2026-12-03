# Day 39 — ポリシーをコードで、マネージドのパイプラインで初回実行

- 目安日: 2027-02-06(土) / 後半第3週(区切り2) / 約5h
- 系統: D(第5部)約3h・E(第6部)約2h
- 次の関門: 関門6(2027-02-15)まであと4作業日(今日を含む)
- 配送ルール: Day 38 で配送経路(E1〜E5)が開通済み。main への変更はすべてプルリクエスト経由にする。コンソール操作(調査を除く)と手元からの apply はしない。

## 今日のゴール

Terraform の plan に対するポリシー検査を必須チェックにし、組織ポリシーのカスタム制約を1つ書く。ML 側は Gemini Enterprise Agent Platform のパイプライン機能で、手動起動からモデル登録まで通す。

## 作業

### 系統D: E6 ポリシーをコードで(参照: [05-policy-as-code.md](../../part5-devops/05-policy-as-code.md))

- [ ] plan を JSON にし(terraform show -json)、OPA / Conftest か gcloud beta terraform vet で検査するジョブを書く
- [ ] 最低限のポリシー3つを書く: 外部IPの禁止、CMEK なしのバケットの禁止、ラベル必須
- [ ] 各ポリシーに、違反する .tf の例と通る例のテストを付ける
- [ ] 検査を ci-gate に入れる
- [ ] 組織ポリシーのカスタム制約を1つ書く(例: GKE ノードプールで Spot 以外を禁止、Shielded Nodes 必須など)。Terraform で組織に適用する

### 系統E: M5 パイプライン定義(参照: [02-training-evaluation.md](../../part6-ml/02-training-evaluation.md))

- [ ] 部品をつないだパイプラインをコンパイルし、Gemini Enterprise Agent Platform のパイプライン機能で手動実行する
- [ ] パイプラインの実行サービスアカウントを専用にし、data-lake への権限をデータセット単位で与える(M14 の先取り)
- [ ] データ検証 → 特徴量 → 学習 → 評価 → 関門 → 登録が通ることを確かめ、実行の記録を残す

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| policy/terraform/*.rego と policy/terraform/*_test.rego | plan のポリシーとテスト |
| infra/bootstrap/org_custom_constraints.tf | 組織ポリシーのカスタム制約 |
| ml/pipeline/pipeline.py、.github/workflows/ml-run.yml | パイプライン定義と手動起動 |

## 完了条件

- [ ] 外部IPつきの VM を足すプルリクエストが、ポリシー検査で落ちる
- [ ] カスタム制約に反するリソースを作ろうとすると、組織ポリシーで拒否される
- [ ] 手動起動したパイプラインが、モデルレジストリへの登録まで通る

## 終了時の片付け

- Dataflow のストリーミングジョブをドレインし、GKE の各ノードプールを0台にする([費用の管理](../../00-common/04-cost-management.md))
- パイプラインの実行が終わっていることを確かめる

## 詰まったとき

- カスタム制約の CEL で詰まったら、plan のポリシー3つを先に仕上げて系統E に移る
- パイプライン機能の権限で詰まったら、系統D のポリシーのテストを書く
