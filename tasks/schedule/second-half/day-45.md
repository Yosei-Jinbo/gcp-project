# Day 45 — エージェントの隔離環境と並列の探索

- 目安日: 2027-02-20(土) / 後半第5週(区切り3) / 約5h
- 系統: D(第5部)約3h・E(第6部)約2h
- 次の関門: 関門7(2027-03-15)まであと10作業日(今日を含む)
- 配送ルール: Day 38 で配送経路(E1〜E5)が開通済み。main への変更はすべてプルリクエスト経由にする。コンソール操作(調査を除く)と手元からの apply はしない。

## 今日のゴール

devtools の GKE に GKE Sandbox(gVisor)のノードプールを足し、Issue にラベルを付けると Pub/Sub 経由で作業が起動する経路を作る。エージェント本体はまだ動かさず、ダミーの作業で経路だけを通す。ML 側はハイパーパラメータ探索を並列に実行し、Kueue で同時実行数を絞る。

## 作業

### 系統D: E12 実行環境(参照: [07-agent-platform.md](../../part5-devops/07-agent-platform.md))

- [ ] devtools の GKE に GKE Sandbox を有効にしたノードプール(Spot、初期0台)を足し、RuntimeClass gvisor を使う
- [ ] GitHub の Webhook(Issue の labeled)を受ける入口を作る。署名(X-Hub-Signature-256)を検証してから Pub/Sub に publish する
- [ ] Pub/Sub を購読して作業 Pod を1件ずつ起動する仕組みの暫定版を作る(Day 47 で自作オペレータに置き換える)
- [ ] ダミーの作業(リポジトリを clone して終了するだけ)で、ラベル付けから Pod の起動、終了、後片付けまで通す
- [ ] エージェント本体は既存のもの(例: Claude Code、Gemini CLI など)から1つ選び、選定理由をメモする。自作はしない

### 系統E: M7 探索と記録(参照: [02-training-evaluation.md](../../part6-ml/02-training-evaluation.md))

- [ ] 探索するハイパーパラメータと範囲を決める
- [ ] 探索の各試行を Kueue のジョブにし、同時実行数を ClusterQueue の割り当てで制限する
- [ ] 全試行のパラメータ、指標、データの版、コンテナのダイジェストが実験管理に残ることを確かめる

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| infra/devtools/gke_sandbox_pool.tf | GKE Sandbox のノードプール |
| agents/webhook/ | Webhook の受け口(署名検証、Pub/Sub への publish) |
| ml/pipeline/components/tune/、k8s/kueue/(割り当て) | 並列探索と同時実行数の制限 |

## 完了条件

- [ ] Issue にラベルを付けると、gVisor のノードでダミー作業の Pod が起動して終わる
- [ ] 署名の不正な Webhook は拒否される
- [ ] 探索の同時実行数が、Kueue の割り当てを超えない

## 終了時の片付け

- Dataflow のストリーミングジョブをドレインし、platform と devtools の GKE ノードプールを0台にする([費用の管理](../../00-common/04-cost-management.md))
- サンドボックスのノードプールを0台にする
- 探索の試行がすべて終わったことを確かめる

## 詰まったとき

- Webhook の受け口の置き場所(境界の外の devtools)で詰まったら、系統E の探索に移る
- Kueue の割り当てで詰まったら、系統D のダミー作業の後片付けを仕上げる
