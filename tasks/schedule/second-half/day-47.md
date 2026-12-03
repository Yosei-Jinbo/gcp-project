# Day 47 — 自作オペレータ AgentTask と推論のカナリア

- 目安日: 2027-02-25(木) / 後半第6週(区切り3) / 約5h
- 系統: D(第5部)約3.5h・E(第6部)約1.5h
- 次の関門: 関門7(2027-03-15)まであと8作業日(今日を含む)
- 配送ルール: Day 38 で配送経路(E1〜E5)が開通済み。main への変更はすべてプルリクエスト経由にする。コンソール操作(調査を除く)と手元からの apply はしない。

## 今日のゴール

Go でカスタムコントローラを書き、AgentTask というカスタムリソースを隔離 Pod に調停する。ML 側は推論サーバを Gateway API でカナリアリリースにする。

## 作業

### 系統D: E13 自作オペレータ(参照: [07-agent-platform.md](../../part5-devops/07-agent-platform.md))

- [ ] kubebuilder か controller-runtime で agents/operator/ を作る
- [ ] AgentTask の spec(対象リポジトリ、Issue 番号、期限、再試行回数、費用上限)と status(状態、Pod 名、開始と終了の時刻、結果のプルリクエスト)を定義する
- [ ] 調停ループで AgentTask から隔離 Pod(runtimeClassName: gvisor)を作り、Pod の終了を status に反映する
- [ ] 同時実行数の上限を設け、超えた AgentTask は待機状態にする
- [ ] envtest で調停ループの単体テストを書き、E2 の Go のジョブで走らせる
- [ ] Day 45 の暫定の起動処理を、Pub/Sub のメッセージから AgentTask を作る処理に置き換える

### 系統E: M9 オンライン推論(参照: [03-serving.md](../../part6-ml/03-serving.md))

- [ ] 推論サーバの2つの版を Gateway API の HTTPRoute の重みで振り分ける
- [ ] カナリアの段階と、昇格・巻き戻しの条件(エラー率、遅延)を決める

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| agents/operator/api/、agents/operator/internal/controller/ | AgentTask の CRD と調停ループ |
| k8s/devtools/operator/ | オペレータの配備(GitOps) |
| k8s/inference/httproute.yaml | 推論のカナリアの振り分け |

## 完了条件

- [ ] AgentTask を作ると gVisor の Pod が起動し、終了後に status が更新される
- [ ] 同時実行数の上限を超えた AgentTask は待機し、空きができると実行される
- [ ] 推論の新しい版に重みどおりの割合でリクエストが届く

## 終了時の片付け

- Dataflow のストリーミングジョブをドレインし、platform と devtools の GKE ノードプールを0台にする([費用の管理](../../00-common/04-cost-management.md))
- devtools のサンドボックスノードプールを0台にする

## 詰まったとき

- 調停ループの設計で詰まったら、status の遷移図を書いて系統E のカナリアに移る
- Gateway API の重み付けで詰まったら、系統D の envtest を書き進める
