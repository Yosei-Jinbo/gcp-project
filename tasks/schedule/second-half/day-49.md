# Day 49 — エージェントの封じ込めとストリーム推論

- 目安日: 2027-03-02(火) / 後半第7週(区切り4) / 約5h
- 系統: D(第5部)約3h・E(第6部)約2h
- 次の関門: 関門7(2027-03-15)まであと6作業日(今日を含む)
- 配送ルール: Day 38 で配送経路(E1〜E5)が開通済み。main への変更はすべてプルリクエスト経由にする。コンソール操作(調査を除く)と手元からの apply はしない。

## 今日のゴール

エージェントの通信先を GitHub、モデルの API、パッケージレジストリの許可リストだけにし、データ基盤の境界の中と他のリポジトリには届かないことを示す。ML 側は Dataflow の RunInference でストリーム推論を動かす。

## 作業

### 系統D: E14 権限の封じ込め(参照: [07-agent-platform.md](../../part5-devops/07-agent-platform.md))

- [ ] 作業 Pod の外向き通信を許可リストで絞る(FQDN の NetworkPolicy、Secure Web Proxy、または egress プロキシから選ぶ)
- [ ] devtools は VPC Service Controls の境界の外に置いたまま、作業 Pod の ID に境界内 API の権限を一切与えない
- [ ] エージェントのプルリクエストにも、人と同じ必須チェックと CODEOWNERS の承認がかかることを確かめる
- [ ] 到達できないことのテストを書く: データ基盤の API(BigQuery など)、他のリポジトリの clone、許可リスト外の宛先、main への直接 push
- [ ] テストの出力を docs/evidence/agent-containment.md に残す(合格条件「封じ込め」)

### 系統E: M10 バッチ推論とストリーム推論(参照: [03-serving.md](../../part6-ml/03-serving.md))

- [ ] S1 のストリームから特徴量を作り、Dataflow の RunInference で同じモデルの版を使って推論する
- [ ] 推論結果を予測テーブルに書く。バッチと同じ列構成にする

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| k8s/devtools/egress/ | 外向き通信の許可リスト |
| agents/tests/containment/ | 到達できないことのテスト |
| pipelines/inference/ | RunInference のストリーム推論 |

## 完了条件

- [ ] 作業 Pod から許可リスト外の宛先、データ基盤の API、他のリポジトリにつながらない
- [ ] 作業 Pod のトークンで main へ直接 push すると拒否される
- [ ] ストリーム推論の結果が予測テーブルに入る

## 終了時の片付け

- Dataflow のストリーミングジョブをドレインし、platform と devtools の GKE ノードプールを0台にする([費用の管理](../../00-common/04-cost-management.md))
- ストリーム推論の Dataflow ジョブをドレインする
- テストで作った Pod を消す

## 詰まったとき

- FQDN 単位の制御が組めなければ、egress プロキシ案に切り替える判断をメモして系統E に移る
- RunInference のモデル読み込みで詰まったら、系統D の到達テストを書き進める
