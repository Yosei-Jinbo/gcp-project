# Day 24 — VPC Service Controls の強制、PSC(Google API)、データ共有

- 目安日: 2027-01-05(火) / 第5週 / 約5h
- 系統: B(第2部)・C(第3部)
- 次の関門: 関門3(2027-01-06)まで今日を含めて2作業日

## 今日のゴール

ドライランの違反ログから上りと下りのルールを最小限に設計し、境界を強制モードに切り替えている。external から読めるのは BigQuery Sharing の共有だけで、境界外への書き出しは拒否される。Shared VPC の中から PSC エンドポイントで Google API に出る。

## 作業

### 系統C: D26 データ共有(参照: ../../part3-data/05-serving-consumption.md)
- [ ] D26-R* BigQuery Sharing でデータ交換とリスティングを作り、マート (a) を公開する。external のプロジェクトで購読してリンク済みデータセットを作る

### 系統B: N11 VPC Service Controls(強制)(参照: ../../part2-network/06-vpc-service-controls.md)
- [ ] N11-R* Day 20 からの違反ログを集計し、必要な上り / 下りのルールを洗い出す。許可するのは CI の ID、BigQuery Sharing による external への共有、S6 と S7 を書き込む ID(後半用に枠だけ)の3つだけにする
- [ ] ドライランの設定を強制に昇格する
- [ ] 境界内のテーブルを境界外のバケットへ `bq extract` し、拒否と監査ログの違反を確かめる

### 系統B: N6 PSC(Google API 向け)(参照: ../../part2-network/03-private-service-connect.md)
- [ ] N6-R* net-host に Google API 用の PSC エンドポイント(all-apis か vpc-sc バンドル)を作り、DNS で向ける
- [ ] N4 の restricted VIP 方式との違い(到達できる API、境界との関係、DNS)を表にする

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| infra/data/sharing.tf | データ交換、リスティング、購読 |
| infra/network/vpcsc.tf | 上り / 下りのルール、強制モード |
| infra/network/psc-google-apis.tf | PSC エンドポイントと DNS |

## 完了条件

- [ ] `bq extract` で境界外へ書き出すと拒否され、監査ログに VPC_SERVICE_CONTROLS の違反が残る
- [ ] external から共有の mart (a) は読めるが、元のデータセットは読めない
- [ ] CI からの plan と apply が強制後も通る

## 終了時の片付け

- PSC エンドポイントと NAT を破棄する

## 詰まったとき

- 強制で CI が止まったら、ドライランに戻してから、系統C の Day 25 の D13 の準備に移る
