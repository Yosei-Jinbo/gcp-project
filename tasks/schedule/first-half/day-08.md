# Day 08 — 生成器の注入機能と Dataflow パイプラインの骨組み

- 目安日: 2026-12-13(日) / 第2週 / 約5h
- 系統: C(第3部)・A(第1部)
- 次の関門: 関門2(2026-12-23)まで今日を含めて7作業日

## 今日のゴール

生成器が重複、順序入れ替え、遅延、キーの偏り、不正レコード、マイクロバーストを設定どおり注入できる。Beam のパイプラインが Shared VPC 上の Dataflow で、10秒の固定ウィンドウの集計を BigQuery に書く。

## 作業

### 系統C: 生成器の完成(参照: ../../00-common/02-generator.md)
- [ ] G* 6種類の注入を実装する。遅延は最大10分の分布を設定で指定する
- [ ] 注入後のストリームに対する正解(固定ウィンドウ、滑りウィンドウ、セッション、マイクロバースト区間)を出力する
- [ ] スキーマのバージョンを切り替える引数を用意する(X6 で使う)

### 系統C: D7 パイプライン本体(参照: ../../part3-data/02-stream-processing.md)
- [ ] D7-R* pipelines/stream/ に Java か Python で Beam のパイプラインを書く。S1 を Pub/Sub から読む
- [ ] D8-R* 10秒の固定ウィンドウでフロー別転送量を集計し、BigQuery の staging 用テーブルに書く(書き込み方式は Day 11 で exactly-once にする)
- [ ] Dataflow で、Shared VPC の data-proc 用サブネット、外部IPなし(`--no_use_public_ips`)、専用サービスアカウント、Streaming Engine、CMEK を指定して起動する

### 系統A: P5 IAM(データ基盤)(参照: ../../part1-platform/03-org-policy-iam.md)
- [ ] P5-R* Dataflow ワーカー用のサービスアカウントを作り、data-lake には対象データセットとバケットの単位でだけ権限を与える
- [ ] Dataflow のサービスエージェントにサブネットの利用権限と KMS の権限があるかを確かめる

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| generator/ の注入機能 | 6種類の注入と正解出力 |
| pipelines/stream/ | Beam パイプラインの骨組み |
| sa-dataflow-stream | ワーカー用サービスアカウント |
| infra/data/dataflow.tf | 一時バケット、権限 |

## 完了条件

- [ ] 重複率10%を設定すると、出力イベント数が約1.1倍になり、正解は重複なしの値で出る
- [ ] Dataflow ジョブが Running になり、ワーカーに外部IPがない(`gcloud compute instances list` で確認)
- [ ] 注入なしのデータで、固定ウィンドウの集計が正解と一致する

## 終了時の片付け

- Dataflow のストリーミングジョブをドレインする

## 詰まったとき

- Dataflow のネットワーク権限で止まったら、系統B の N3 / N5 の Terraform を整理し、VPN の作成と破棄を変数1つで切り替えられるようにする
