# Day 58 — 最終検証(1) 全体の破棄と作り直し

- 目安日: 2027-03-25(木) / 後半第10週(区切り5) / 約5h
- 系統: 最終の統合と検証 約5h
- 次の関門: 関門8(2027-03-31)まであと3作業日(今日を含む)
- 配送ルール: Day 38 で配送経路(E1〜E5)が開通済み。main への変更はすべてプルリクエスト経由にする。コンソール操作(調査を除く)と手元からの apply はしない。

## 今日のゴール

全リソースを破棄し、CI からの apply と GitOps だけで全体を作り直す。手作業が残った箇所を記録し、プルリクエストで直す。

## 作業

### 全系統: 破棄([提出物](../../00-common/05-deliverables.md))

- [ ] docs/runbook.md の破棄手順に従い、data、platform、network の順に破棄する。seed(状態、KMS)は残す範囲を runbook に従う
- [ ] 破棄後、Cloud Asset Inventory で残ったリソースを検索し、記録する

### 全系統: 作り直し

- [ ] CI からの apply(承認つき)だけで4層を作り直す
- [ ] GitOps で GKE のワークロード(配信API、生成器、再処理ワーカー、推論サーバ、オペレータ、Renovate)が戻ることを確かめる
- [ ] Dataflow の Flex テンプレート、Dataform、パイプラインの定期実行が戻ることを確かめる
- [ ] 手作業が必要だった箇所を docs/evidence/rebuild-manual-steps.md に書き、プルリクエストで自動化する

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| docs/evidence/rebuild-final.md | 破棄と作り直しの記録 |
| docs/evidence/rebuild-manual-steps.md | 残った手作業と対処 |
| docs/runbook.md | 破棄と再構築の手順の更新 |

## 完了条件

- [ ] コンソール操作と手元からの apply なしで全体が作り直せる
- [ ] 残った手作業が0件か、0件にするプルリクエストが出ている

## 終了時の片付け

- Dataflow のストリーミングジョブをドレインし、platform と devtools の GKE ノードプールを0台にする([費用の管理](../../00-common/04-cost-management.md))
- Bigtable、Kafka、HA VPN、Cloud NAT、ロードバランサ、PSC エンドポイントを破棄し、Cloud SQL を停止する

## 詰まったとき

- 作り直しで依存の順序が崩れたら、層ごとに分けて apply し直し、原因を runbook に書く
