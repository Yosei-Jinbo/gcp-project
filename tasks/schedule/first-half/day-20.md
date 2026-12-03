# Day 20 — VPC Service Controls のドライラン、ログの取り込み、監視

- 目安日: 2026-12-30(水) / 第4週 / 約5h
- 系統: B(第2部)・C(第3部)・A(第1部)
- 次の関門: 関門3(2027-01-06)まで今日を含めて6作業日

## 今日のゴール

4プロジェクトを囲む VPC Service Controls の境界がドライランで動き、違反ログが集まり始めている。VPC Flow Logs と監査ログが S4 として BigQuery に入る。監視のダッシュボードとアラートが Terraform で定義されている。

## 作業

### 系統B: N11 VPC Service Controls(ドライラン)(参照: ../../part2-network/06-vpc-service-controls.md)
- [ ] N11-R* アクセスポリシーを作り、net-host、platform、data-proc、data-lake を1つの境界に入れる。制限するサービスを列挙し、ドライランで有効にする
- [ ] 違反ログ(監査ログの VPC Service Controls の拒否)を BigQuery で集計できるようにする

### 系統B: N12 フローログ(参照: ../../part2-network/07-flowlogs-connectivity-tests.md)
- [ ] N12-R* 全サブネットで VPC Flow Logs を有効にする。サンプリング率と集約間隔を費用から決めてメモする

### 系統C: D5 ログ(参照: ../../part3-data/01-ingestion.md)
- [ ] D5-R* 組織レベルの集約シンクで、フローログと監査ログを data-lake の BigQuery に送る。フィルタで量を絞る

### 系統A: P10 監視(参照: ../../part1-platform/06-monitoring.md)
- [ ] P10-R* Dataflow のデータ鮮度、Pub/Sub の滞留、BigQuery のスロット使用量のダッシュボードとアラートポリシーを Terraform で書く
- [ ] 全プロジェクトのログを seed の集約シンクにも送る

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| infra/network/vpcsc.tf | アクセスポリシー、境界(ドライラン) |
| infra/bootstrap/log-sinks.tf | 組織の集約シンク(S4 と seed) |
| infra/platform/monitoring.tf | ダッシュボード、アラート |

## 完了条件

- [ ] 境界の外のプロジェクトから境界内の BigQuery を読むと、ドライランの違反ログが残る(実際には拒否されない)
- [ ] S4 のテーブルにフローログの行が入る
- [ ] アラートのテスト通知が届く

## 終了時の片付け

- フローログのサンプリング率が決めた値になっていることを確かめる。作業で立てた Dataflow、VPN、NAT を破棄する

## 詰まったとき

- 組織シンクの権限で止まったら、系統A の P10 を先に仕上げる
