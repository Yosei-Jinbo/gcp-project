# Day 12 — Cloud SQL と Datastream の閉域 CDC

- 目安日: 2026-12-20(日) / 第3週 / 約5h
- 系統: B(第2部)・A(第1部)・C(第3部)
- 次の関門: 関門2(2026-12-23)まで今日を含めて3作業日

## 今日のゴール

パブリックIPのない Cloud SQL for PostgreSQL のジョブ台帳とテナント台帳が、Datastream で BigQuery に複製される。初回のバックフィルと継続複製の両方が通り、更新と削除が反映される。

## 作業

### 系統A: Cloud SQL(参照: ../../part3-data/01-ingestion.md の D4、../../part2-network/04-datastream-connectivity.md の N8)
- [ ] platform に Cloud SQL for PostgreSQL(最小マシン、パブリックIPなし、PSC 有効)を作る。限定公開サービスアクセスは VPC ピアリングができて合格条件 ac13 に反するので使わない
- [ ] 論理レプリケーションのフラグ、レプリケーション用ユーザー、パブリケーション、レプリケーションスロットを用意する。パスワードは Secret Manager に置く
- [ ] ジョブ台帳とテナント台帳のテーブルを作り、生成器で初期データを入れる(S3)

### 系統B: N8 Datastream の閉域接続(参照: ../../part2-network/04-datastream-connectivity.md)
- [ ] N8-R* 接続方式の選択肢(VPC ピアリングのプライベート接続、PSC インターフェース、プロキシ VM 経由など)を表にし、1つを選ぶ
- [ ] 選んだ方式で Datastream のプライベート接続を作り、Cloud SQL に到達させる

### 系統C: D4 CDC(参照: ../../part3-data/01-ingestion.md)
- [ ] D4-R* Datastream のストリームを作り、宛先を BigQuery(data-lake の raw)にする。初回バックフィルを実行する
- [ ] Cloud SQL で行の更新と削除をして、BigQuery に反映されるまでの時間を測る。鮮度(staleness)の設定と費用のつり合いをメモする

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| infra/platform/cloudsql.tf | Cloud SQL、ユーザー、Secret |
| infra/data/datastream.tf | 接続プロファイル、プライベート接続、ストリーム |
| generator/ の S3 初期データ | 台帳の投入 |

## 完了条件

- [ ] Cloud SQL にパブリックIPがない(`gcloud sql instances describe` の ipAddresses)
- [ ] バックフィル後の件数が一致し、UPDATE と DELETE が BigQuery に反映される
- [ ] Datastream のストリームが RUNNING である

## 終了時の片付け

- Datastream のストリームを一時停止する
- Cloud SQL を停止する(activation-policy NEVER)

## 詰まったとき

- 接続方式で半日止まったら、系統C の D10 / D11(Day 13 の作業)に移る。N8 は課題書でも最も詰まりやすい項目なので、翌日に戻る
