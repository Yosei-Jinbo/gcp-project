# Day 29 — 関門4: 通信費用、権限の最小化、初回の全体再構築

- 目安日: 2027-01-13(水) / 第6週 / 約5h
- 系統: 第4部(系統B・A・全体)
- 次の関門: 関門4(2027-01-13)当日

## 今日のゴール

リージョン間と VPN 越えの転送量と費用が自分の分析基盤で見え、配置の改善を1つ実施している。使われていない権限を削っている。全リソースを破棄してから作り直し、残った手作業を記録している。X1〜X10 の結果と判断がそろう。

## 作業

### X7 通信費用と配置(参照: ../../part4-optimization/04-network-cost-freshness.md)
- [ ] X7-R* S4 のフローログと課金データから、リージョン間と VPN 越えの転送量と費用を集計するクエリを書き、Data Studio に載せる
- [ ] 配置の改善を1つ選んで実施し(例: 大阪に置いたリソースを東京へ寄せる)、前後の転送量を比べる

### X9 権限の最小化(参照: ../../part4-optimization/05-least-privilege-rebuild.md)
- [ ] X9-R* 監査ログ(データアクセスログ)と IAM の推奨事項(Recommender)から、使われていないロールを洗い出す
- [ ] Terraform で権限を削り、パイプラインと CI が動き続けることを確かめる

### X10 全体の再構築(1回目)(参照: ../../part4-optimization/05-least-privilege-rebuild.md)
- [ ] X10-R* data → platform → network の順に破棄し、bootstrap を残して CI から apply し直す
- [ ] 途中で必要になった手作業(コンソール操作、待ち、順序の問題)を docs/rebuild-log.md に記録する

### 関門4の確認
- [ ] X1〜X10 の結果と判断が docs/adr/ にそろっていることを確かめる。docs/evidence/gate4/ に置く

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| sql/analysis/network_cost.sql | 転送量と費用の集計 |
| infra/ の IAM の削減 | 推奨事項に基づく |
| docs/rebuild-log.md | 再構築で残った手作業 |
| docs/evidence/gate4/ | 関門4の証拠 |

## 完了条件

- [ ] 転送量と費用のダッシュボードがある
- [ ] 削った権限の一覧と、削ったあとも動く証拠がある
- [ ] 再構築後に S1 が mart まで届く

## 終了時の片付け

- 再構築で立ち上がった課金リソースをすべて破棄する(Dataflow、Kafka、Bigtable、VPN、NAT、PSC、LB、GKE ノード、Cloud SQL)

## 詰まったとき

- 再構築が途中で止まったら、止まった箇所を rebuild-log に書いて手で通し、Day 30 で直す
