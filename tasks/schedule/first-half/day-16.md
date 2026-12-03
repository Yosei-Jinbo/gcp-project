# Day 16 — Iceberg テーブルと過去分の Spark 取り込み

- 目安日: 2026-12-26(土) / 第4週 / 約5h
- 系統: C(第3部)
- 次の関門: 関門3(2027-01-06)まで今日を含めて10作業日

## 今日のゴール

Cloud Storage 上の Iceberg テーブルが Google Cloud Lakehouse のカタログに登録され、S5 の過去90日分の Parquet が Spark のサーバーレスバッチで取り込まれている。

## 作業

### 系統C: S5 の生成(参照: ../../00-common/02-generator.md)
- [ ] 生成器に S5(過去90日分のフロー計測、Parquet)の出力を足し、擬似オンプレから VIP 経由で Cloud Storage の取り込み用バケットに置く

### 系統C: D14 Iceberg テーブル(参照: ../../part3-data/03-lakehouse-batch.md)
- [ ] D14-R* data-lake に Iceberg 用のバケット(CMEK)と Lakehouse カタログ(旧 BigLake metastore / REST カタログ)を作る。Terraform のリソース名に旧名が残る点に注意する
- [ ] S1 の生データ長期保管用の Iceberg テーブルを定義する

### 系統C: D15 過去分の取り込み(参照: ../../part3-data/03-lakehouse-batch.md)
- [ ] D15-R* pipelines/batch/ に PySpark か Scala のジョブを書き、S5 を Iceberg テーブルに書き込む
- [ ] パーティションを日付(必要ならフローのハッシュバケット)で設計し、理由をメモする
- [ ] 小さいファイルの統合(rewrite_data_files)とスナップショットの期限切れ処理を入れる
- [ ] Managed Service for Apache Spark のサーバーレスバッチを、Shared VPC のサブネット、外部IPなし、専用サービスアカウントで実行する

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| generator/ の S5 出力 | Parquet |
| infra/data/lakehouse.tf | バケット、カタログ |
| pipelines/batch/ | S5 取り込みと小さいファイルの統合 |

## 完了条件

- [ ] Spark ジョブが成功し、Iceberg テーブルの件数が S5 の件数と一致する
- [ ] 統合後に、パーティションあたりのファイル数が減っている(メタデータテーブル `files` で確認)

## 終了時の片付け

- サーバーレスバッチは終了で止まる。動いているバッチやセッションがないことを確かめる

## 詰まったとき

- カタログの設定で止まったら、系統C の D17(BigQuery の物理設計、Day 17 の作業)の設計表を先に書く
