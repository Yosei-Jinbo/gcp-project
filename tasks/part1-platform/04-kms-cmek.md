# 第1部 プラットフォーム基盤 / 暗号鍵(CMEK)

> 出典: gcp-project-all.md 第1部「必須要件」P6

## このセクションのゴール

Cloud KMS の鍵を seed に置き、BigQuery、Cloud Storage、Pub/Sub、Dataflow、Bigtable を顧客管理の暗号鍵で暗号化する。ローテーション周期を決め、鍵を無効化したときに各サービスで何が起きるかを確かめる。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| P6 | 暗号鍵 | 必須 | 2h | 2(2026-12-23) | P1、P2、P5 |

## 前提

- seed プロジェクトで `cloudkms.googleapis.com` が有効。
- データ系のリソースを作る前に鍵を用意する(BigQuery のテーブルや Pub/Sub のトピックは作成後に CMEK へ切り替えられないものがあるため)。関門1までに作った raw テーブルなどは、関門2までに作り直す前提で進める。

## P6 暗号鍵

- 区分: 必須
- 想定工数: 2h
- 関門: 2(2026-12-23)
- 依存: P1、P2、P5

### 目的

データの暗号鍵を自分で管理し、鍵の無効化で読めなくする手段を持つ。鍵を別プロジェクト(seed)に置くことで、データを持つ人と鍵を持つ人を分ける。後半の M14(モデル成果物の CMEK)と E6(CMEK なしのバケットを禁止するポリシー)が前提にする。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/bootstrap/kms.tf | キーリングと鍵、ローテーション周期、サービスエージェントへの暗号化・復号権限 |
| infra/bootstrap/outputs.tf | 鍵の ID(サービスごと)を出力し、data / platform 層が参照する |
| infra/data/*.tf | 各リソースの `kms_key_name` / `encryption_configuration` に鍵を指定 |

GCP 上に作るリソース:

| リソース | Terraform リソース名 | 備考 |
| --- | --- | --- |
| キーリング(東京) | `google_kms_key_ring` | location = asia-northeast1 |
| キーリング(大阪、D34 用) | `google_kms_key_ring` | location = asia-northeast2。D34 に取り組む場合のみ必須 |
| 鍵 | `google_kms_crypto_key` | rotation_period を指定。`lifecycle { prevent_destroy = true }` の扱いを決める |
| 鍵の利用権限 | `google_kms_crypto_key_iam_member` | role = `roles/cloudkms.cryptoKeyEncrypterDecrypter` |
| サービスエージェントの作成 | `google_project_service_identity`(google-beta) | Pub/Sub、Dataflow などのエージェントを先に作って権限を付ける |

鍵の切り方(例。1鍵にまとめるか、サービスごとに分けるかを決める):

| 鍵 | 使うサービス | 権限を付けるエージェント |
| --- | --- | --- |
| bq | BigQuery(data-lake の全データセット) | `bq-<data-lake番号>@bigquery-encryption.iam.gserviceaccount.com` |
| gcs | Cloud Storage(data-lake、data-proc の一時バケット、seed の状態バケット) | `service-<番号>@gs-project-accounts.iam.gserviceaccount.com`(プロジェクトごと) |
| pubsub | Pub/Sub(data-proc) | `service-<data-proc番号>@gcp-sa-pubsub.iam.gserviceaccount.com` |
| dataflow | Dataflow の状態・一時データ(data-proc) | Dataflow サービスエージェントと Compute Engine サービスエージェント |
| bigtable | Bigtable(data-lake) | `service-<data-lake番号>@gcp-sa-bigtable.iam.gserviceaccount.com` |

### 詳細要件

- [ ] P6-R1 キーリングと鍵を seed の asia-northeast1 に作る。データのリージョンと鍵のロケーションを一致させる(BigQuery の asia-northeast1 データセットには asia-northeast1 の鍵が必要)。
- [ ] P6-R2 鍵を1つにまとめるか、サービスごとに分けるかを決める。分ける場合は、無効化の影響範囲を限定できる利点と、管理の手間を比べて ADR-0107 に書く。
- [ ] P6-R3 ローテーション周期を決める(例: 90日)。ローテーションで既存データが再暗号化されない(旧バージョンで復号できる)ことを確認し、旧バージョンをいつ破棄できるかを書く。
- [ ] P6-R4 BigQuery はデータセットの `default_encryption_configuration` に鍵を指定する。既存テーブルには遡及しないので、作成順を確認する。
- [ ] P6-R5 Cloud Storage はバケットの `encryption.default_kms_key_name` に指定する。状態バケットも CMEK にする(循環依存に注意: 状態バケットは bootstrap 層で作り、鍵も同じ層で作る)。
- [ ] P6-R6 Pub/Sub はトピックの `kms_key_name` に指定する。
- [ ] P6-R7 Dataflow はパイプラインオプション `--dataflowKmsKey`(Java)/ `--dataflow_kms_key`(Python)で指定する。Streaming Engine 利用時に CMEK で暗号化される範囲(状態、シャッフル)を調べて書く。
- [ ] P6-R8 Bigtable はクラスタの `kms_key_name` に指定する。
- [ ] P6-R9 Kafka、Cloud SQL、Datastream、Artifact Registry、Dataform、Composer も CMEK に対応しているかを調べ、対応しているものは指定するか、しない理由を書く。
- [ ] P6-R10 鍵の破棄は24時間以上の予定期間(既定30日)を置く。誤破棄の防止として `prevent_destroy` を付けるか、X10 の全破棄との兼ね合いを決める(鍵は破棄されると同名で作り直せないため、seed の鍵は再構築の対象外にするのが一般的)。
- [ ] P6-R11 鍵の無効化試験を1回行う。検証用の鍵とデータセット・バケット・トピックを別に作り、鍵バージョンを無効化したときの各サービスの挙動を記録する(本番の鍵では行わない)。

### 受け入れ基準

- [ ] `bq show --format=prettyjson <data-lake>:raw | jq .defaultEncryptionConfiguration` に鍵が出る。
- [ ] `bq show --format=prettyjson <data-lake>:raw.<table> | jq .encryptionConfiguration` に鍵が出る。
- [ ] `gcloud storage buckets describe gs://<bucket> --format="value(default_kms_key)"` に鍵が出る。
- [ ] `gcloud pubsub topics describe <topic> --format="value(kmsKeyName)"` に鍵が出る。
- [ ] `gcloud bigtable clusters describe <cluster> --instance=<instance> --format="value(encryptionConfig.kmsKeyName)"` に鍵が出る。
- [ ] `gcloud dataflow jobs describe <job> --region=asia-northeast1 --format="value(environment.serviceKmsKeyName)"` に鍵が出る。
- [ ] `gcloud kms keys describe <key> --keyring=<ring> --location=asia-northeast1 --format="value(rotationPeriod,nextRotationTime)"` でローテーションが設定されている。
- [ ] 検証用の鍵を無効化すると、検証用のテーブルへのクエリと GCS オブジェクトの読み取りが失敗し、再有効化で戻る。

### 証拠

- docs/evidence/P6-cmek-settings.txt: 上記の describe 出力をまとめたもの
- docs/evidence/P6-key-disable-test.md: 無効化試験の手順、各サービスのエラー文、復旧までの時間

### 関連する設計判断

- docs/adr/0107-cmek-key-design.md: 鍵の切り方、ローテーション周期、鍵の置き場所
- docs/adr/0108-cmek-key-disable-impact.md(08-design-decisions.md の「鍵を無効化したときに各サービスで何が起きるか」)

### 注意点

- 鍵の利用ごとに KMS の操作料金がかかる。BigQuery は呼び出しをキャッシュするが、Pub/Sub や GCS は量に応じて増える。データ量が少ないので問題にならないが、X5 の費用分析に KMS の行が出ることを覚えておく。
- 鍵の権限付与より先にリソースを作ると、作成が失敗する(サービスエージェントに権限がない)。`depends_on` で順序を固定する。
- Cloud KMS Autokey を使う方式もある。使う場合は自動作成される鍵プロジェクトと、ここでの seed 集約方針の違いを ADR に書く。
