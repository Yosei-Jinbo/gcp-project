# data 層(infra/data/)の設計

Day 03 の ③〜⑤ で作る data 層の解説. 2026-12-08 時点では, コードは書いたが, まだ apply していない.

## 1. 全体像

完成すると, 次のように動く.

```
[手元の PC]
  生成器(Go)
     | (1) sa-generator の権限を借りる
     | (2) S1 のメッセージを publish する
     v
[data-proc]
  トピック s1-flow-records                     ... pubsub.tf
     | スキーマ s1-flow-record で検査する      ... pubsub_schemas.tf
     | (3) 合わないものは拒否する
     v
  サブスクリプション s1-bq-direct-sub          ... pubsub.tf
     | (4) sa-bq-direct として BigQuery に書く
     v
[data-lake]
  データセット raw                             ... bigquery_raw.tf
    テーブル s1_flow_records_direct            ... bigquery_raw.tf

誰が何をしてよいか(権限)                       ... iam.tf
```

Day 03 の完了条件はこの流れが端から端まで通ることだ.

1. 生成器から送った件数と, テーブルの件数が一致する.
2. 合わないメッセージが (3) で拒否される.

## 2. ファイルの構成

infra/data/ のファイルは 2 種類に分かれる.

```
infra/data/
  Terraform 自身の設定(GCP には何も作らない)
    versions.tf        どの Terraform と provider を使い, state をどこに置くか
    providers.tf       GCP にどう接続するか
    data.tf            ほかの層(bootstrap)の出力を読む
    locals.tf          ファイルの中で使う名前の置き場
    outputs.tf         この層の出力(ほかの層に渡す値)

  GCP に作るもの
    pubsub_schemas.tf  スキーマ                      → data-proc
    pubsub.tf          トピック, サブスクリプション  → data-proc
    bigquery_raw.tf    データセット, テーブル        → data-lake
    iam.tf             SA 2 つと, 権限 4 つ
```

前半の 5 つは network 層と同じ形だ. 新しく考えるのは後半の 4 つだ.

名前は似ているが, data 層は data-proc 専用ではない. Terraform の層は「リソースの種類」で分け, プロジェクトは「役割と境界」で分けている. data 層は data-proc と data-lake の両方にリソースを作る.
Terraform が作るのは入れ物(トピック, テーブル)だけで, データそのものは作らない. データは生成器を動かしたときに流れてくる.

## 3. bootstrap 層で API を有効にする

API を呼ぶときは, 利用量の計上先(quota project)でもその API が有効になっている必要がある.

```
terraform apply(data 層) --SA を作る--> IAM API
   計上先 = data-proc                       → data-proc で iam を有効にする

生成器(手元) --SA のトークンをもらう--> IAM Credentials API
   計上先 = seed(ADC の quota project)      → seed で iamcredentials を有効にする
```

`infra/bootstrap/projects.tf` に次の 2 つを足す.

```hcl
module "seed" {
  # ...(省略)
  activate_apis = [
    # ...(省略)
    "iam.googleapis.com",
    # 追加. 手元の ADC(ops@)の quota project は seed.
    # 生成器が「sa-generator のトークンをください」と頼むとき, この API を seed の計上で呼ぶ.
    "iamcredentials.googleapis.com",
  ]
}

locals {
  projects = {
    # ...(省略)
    data-proc = { folder = "data", boundary = "inside", cost = "analytics", sa = "DISABLE",
                  apis = ["compute", "pubsub", "managedkafka", "dataflow", "dataproc", "composer",
                          "datastream", "aiplatform", "bigquery", "bigquerystorage",
                          # 追加. data 層は data-proc の計上で API を呼ぶ(providers.tf).
                          # SA を作る(iam.tf)には IAM API が要る.
                          "iam"] }
  }
}
```

| API | 役割 |
|---|---|
| `iam` | SA を作る, 消す, 権限を設定する(管理の操作) |
| `iamcredentials` | SA の短命のトークンを発行する(借用の操作) |

名前は似ているが, 別の API だ. これを入れずに data 層を apply すると, `IAM API has not been used in project ... or it is disabled` のようなエラーになる.

## 4. Terraform 自身の設定

```
versions.tf   Terraform 1.17 系と Google provider 7 系を使う. 記録は data/ に置く
providers.tf  東京に作る. 利用量は data-proc に計上する. ラベルを自動で付ける
data.tf       bootstrap 層の記録から, プロジェクト ID と番号を読む
locals.tf     読んだ値に短い名前を付ける
                  |
                  v
             後のファイル(pubsub.tf など)が local.proc, local.lake を使う
```

### versions.tf

```hcl
terraform {
  required_version = "~> 1.17"   # Terraform 本体の版. 1.17.x なら可, 1.18 は不可
  required_providers {
    # GCP を操作するプラグイン. 7.x なら可. network 層と同じ版にそろえる
    google = { source = "hashicorp/google", version = "~> 7.0" }
  }
  backend "gcs" {                # state(何を作ったかの記録)の置き場所
    bucket = "gtp-seed-aoyc-tfstate"
    prefix = "data"              # → gs://gtp-seed-aoyc-tfstate/data/default.tfstate
  }
}
```

state は層ごとに分かれている.

```
gs://gtp-seed-aoyc-tfstate/
  bootstrap/   bootstrap 層の記録
  network/     network 層の記録
  data/        この層の記録(新しくできる)
```

### providers.tf

```hcl
provider "google" {
  region = "asia-northeast1"     # リソースに region を書かなかったときの既定値

  # API を呼んだときの利用量の計上先. この 2 行はセット.
  # user_project_override = true にしないと, billing_project が使われない.
  billing_project       = "gtp-data-proc-aoyc"
  user_project_override = true

  # この層で作るすべてのリソースに自動で付くラベル.
  # 課金データ(billing_export)を system = data で絞り込めるようになる.
  default_labels = { env = "prod", part = "p3", system = "data", managed-by = "terraform" }
}
```

### data.tf

```hcl
# data ブロックは, 何かを作るのではなく, 既にあるものを読む.
# ここでは bootstrap 層の state を読み, その outputs を使えるようにする.
data "terraform_remote_state" "bootstrap" {
  backend = "gcs"
  config  = { bucket = "gtp-seed-aoyc-tfstate", prefix = "bootstrap" }
}
# 読める値の例:
#   data.terraform_remote_state.bootstrap.outputs.project_ids["data-proc"]     → "gtp-data-proc-aoyc"
#   data.terraform_remote_state.bootstrap.outputs.project_numbers["data-proc"] → "391474355152"
```

プロジェクト ID を直書きせず, bootstrap 層の記録から読む(Day 02 と同じ仕組み).

### locals.tf

```hcl
locals {
  # 長い式に短い名前を付ける. 後のファイルでは local.proc のように書く
  projects = data.terraform_remote_state.bootstrap.outputs.project_ids
  numbers  = data.terraform_remote_state.bootstrap.outputs.project_numbers
  proc     = local.projects["data-proc"]   # "gtp-data-proc-aoyc"
  lake     = local.projects["data-lake"]   # "gtp-data-lake-aoyc"
  location = "asia-northeast1"

  # Pub/Sub のサービスエージェント. Pub/Sub API を有効にすると Google が作る, Pub/Sub 自身の ID.
  # 名前はプロジェクトの番号から決まる(ID ではない). だから project_numbers が要る.
  pubsub_agent = "service-${local.numbers["data-proc"]}@gcp-sa-pubsub.iam.gserviceaccount.com"
}
```

## 5. スキーマ(pubsub_schemas.tf)

```
schemas/s1/flow_record_v1.proto   正本(ここだけを書き換える)
     |
     |  file() で中身をそのまま読む
     v
[data-proc] スキーマ s1-flow-record   Pub/Sub が検査に使う
```

```hcl
resource "google_pubsub_schema" "s1" {
  project = local.proc                # data-proc に作る
  name    = "s1-flow-record"          # Pub/Sub 上の名前
  type    = "PROTOCOL_BUFFER"         # 形式. Avro なら "AVRO"

  # path.module = この .tf があるフォルダ(infra/data). そこから 2 つ上がリポジトリの直下.
  # .proto の中身を文字列としてそのまま渡す. 定義を tf にコピーしないので, ずれない.
  definition = file("${path.module}/../../schemas/s1/flow_record_v1.proto")
}
# 作られたあと使える値:
#   google_pubsub_schema.s1.id          → "projects/gtp-data-proc-aoyc/schemas/s1-flow-record"
#   google_pubsub_schema.s1.revision_id → 改訂の ID(X6 で使う)
```

.proto を書き換えれば, 次の apply で Pub/Sub 側も変わる. 定義が 1 か所にしかないので, ずれない.

## 6. トピック(pubsub.tf の前半)

```
生成器 --publish(BINARY)--> トピック s1-flow-records
                              |  スキーマ s1-flow-record で検査
                              |    合う     → 受け付けて 1 日預かる
                              |    合わない → INVALID_ARGUMENT で拒否
                              v
                           サブスクリプションへ配る(8 章)
```

```hcl
resource "google_pubsub_topic" "s1" {
  project = local.proc
  name    = "s1-flow-records"

  # 受け付けたメッセージを預かる期間. 配り終えたあとも 1 日は残る.
  # 障害のあと「昨日の 15 時から読み直す」ような再処理(シーク)ができる.
  message_retention_duration = "86400s"   # 秒で書く. 86400 秒 = 1 日

  schema_settings {
    # 5 章で作ったスキーマを付ける. .id は "projects/.../schemas/s1-flow-record"
    schema = google_pubsub_schema.s1.id

    # メッセージの中身の形式. 生成器は proto.Marshal(バイナリ)で送るので BINARY.
    # JSON にすると, 生成器も JSON で送る必要がある.
    encoding = "BINARY"

    # 受け付ける改訂の範囲(first_revision_id / last_revision_id)は, 改訂が 2 つになる X6 で決める.
    # 今は改訂が 1 つしかないので, 指定しなくても範囲は同じ.
  }
}
```

`schema = google_pubsub_schema.s1.id` のように別のリソースを参照すると, Terraform は「スキーマを先に作り, 次にトピック」という順番を自動で決める. 順番を自分で書く必要はない.
Day 08 ではこのトピックに Dataflow 用のサブスクリプションを足す.

## 7. データセットとテーブル(bigquery_raw.tf)

```
[data-lake]
  データセット raw            テーブルを入れるフォルダのようなもの. 場所(東京)はここで決まる
    テーブル s1_flow_records_direct
      列 = Pub/Sub が書く 4 列 + メッセージの 15 項目
      日ごとのパーティション(event_time の日付)
         2026-12-01 の分 | 2026-12-02 の分 | ...
         → 「12/01 だけ」のクエリは, その日の分しか読まない(安い, 速い)
```

```hcl
resource "google_bigquery_dataset" "raw" {
  project    = local.lake          # 保存の箱(data-lake)に作る
  dataset_id = "raw"               # 届いたものをそのまま入れる層. 後で staging, mart の層が続く
  location   = local.location      # 東京. Pub/Sub や Dataflow と同じ場所にして, 越境の転送を避ける
}

resource "google_bigquery_table" "s1_direct" {
  project    = local.lake
  dataset_id = google_bigquery_dataset.raw.dataset_id   # 上のデータセットの中に作る
  table_id   = "s1_flow_records_direct"                 # D6 で指定された名前

  # 既定は true(destroy で消せない). 中身は生成器で同じものを作り直せるので false にする.
  deletion_protection = false

  time_partitioning {
    type  = "DAY"          # 日ごとに分ける
    field = "event_time"   # どの列の日付で分けるか(D6-R4). TIMESTAMP 型の列である必要がある
  }

  # 列の定義. jsonencode は HCL のリストを JSON の文字列に変える関数
  schema = jsonencode([
    # --- write_metadata = true のとき Pub/Sub が書く列(名前と型は決まっている) ---
    { name = "subscription_name", type = "STRING" },     # どのサブスクリプション経由か
    { name = "message_id",        type = "STRING" },     # Pub/Sub が付けた ID. 再送すると変わる
    { name = "publish_time",      type = "TIMESTAMP" },  # Pub/Sub が受け付けた時刻
    { name = "attributes",        type = "STRING" },     # メッセージの属性(今は空)

    # --- メッセージの項目. use_topic_schema = true のとき, proto と同じ名前の列に入る ---
    { name = "event_id",       type = "STRING" },     # 生成器が付けた ID. 重複を送っても同じ値
    { name = "event_time",     type = "TIMESTAMP" },  # proto では int64(マイクロ秒). 書けるかは apply で確かめる
    { name = "src_ip",         type = "STRING" },
    { name = "dst_ip",         type = "STRING" },
    { name = "src_port",       type = "INTEGER" },
    { name = "dst_port",       type = "INTEGER" },
    { name = "protocol",       type = "INTEGER" },
    { name = "bytes",          type = "INTEGER" },
    { name = "ecn_marked",     type = "INTEGER" },
    { name = "cnp_count",      type = "INTEGER" },
    { name = "queue_depth",    type = "INTEGER" },
    { name = "host_id",        type = "STRING" },
    { name = "switch_id",      type = "STRING" },
    { name = "flow_id",        type = "STRING" },
    { name = "schema_version", type = "INTEGER" },
    # mode を書かないと NULLABLE(空を許す). raw は検査せずに受ける場所なので, すべて NULLABLE
  ])
}
```

パーティションに分けると, 「12/01 の分だけ」を読むクエリが, その日の分しか読まずに済む. そのぶん料金が安くなり, クエリも速くなる.
`message_id` と `event_id` の違いは, 重複の分析(D9)で使う. 生成器が同じイベントを 2 回送ると, `event_id` は同じで `message_id` は別になる. 「同じ `event_id` が複数ある行 = 重複」と判定できる.

## 8. BigQuery サブスクリプション(pubsub.tf の後半)

```
トピック s1-flow-records
   |
   v
サブスクリプション s1-bq-direct-sub
   |  1. メッセージ(BINARY)をスキーマで読み解く
   |  2. 項目ごとに, 同じ名前の列に入れる(use_topic_schema)
   |  3. publish_time などの 4 列も足す(write_metadata)
   |  4. sa-bq-direct の権限で書く(service_account_email)
   v
raw.s1_flow_records_direct
```

```hcl
resource "google_pubsub_subscription" "s1_bq_direct" {
  project = local.proc                  # サブスクリプションはトピックと同じ data-proc に置く
  name    = "s1-bq-direct-sub"
  topic   = google_pubsub_topic.s1.id   # どのトピックから受け取るか

  # この block があると「BigQuery に直接書く」種類のサブスクリプションになる.
  # ない場合は, プログラムが取りに来る(pull)普通のサブスクリプション.
  bigquery_config {
    # 書き込み先. 形式は「プロジェクト.データセット.テーブル」
    table = "${local.lake}.${google_bigquery_dataset.raw.dataset_id}.${google_bigquery_table.s1_direct.table_id}"
    #     → "gtp-data-lake-aoyc.raw.s1_flow_records_direct"

    use_topic_schema = true   # false だと, メッセージ全体が data という 1 列に入るだけ
    write_metadata   = true   # subscription_name, message_id, publish_time, attributes も書く

    # 誰の権限で BigQuery に書くか. 書かないと Pub/Sub のサービスエージェント自身の権限で書く
    service_account_email = google_service_account.bq_direct.email
  }
  # デッドレター(D6-R5)は Day 13 で足す

  # 権限が付く前にサブスクリプションを作ると, 作成で失敗するか, 配信が止まる.
  # 参照関係だけでは順番が決まらないので, 「権限を先に」と明示する
  depends_on = [
    google_bigquery_table_iam_member.bq_direct_writer,     # sa-bq-direct がテーブルに書ける
    google_service_account_iam_member.pubsub_agent_token,  # Pub/Sub が sa-bq-direct を借りられる
  ]
}
```

`depends_on` が要るのはここだけだ. ほかのリソースは参照(`google_xxx.yyy.id` など)から順番が自動で決まる. 権限は参照されないので, 明示しないと同時に作られてしまう.

## 9. 権限(iam.tf)

登場人物は 4 つある.

| 登場人物 | してよいこと | 付ける場所 |
|---|---|---|
| sa-generator(生成器の ID) | s1-flow-records に publish する | トピック 1 つだけ |
| gcp-data-engineers@(ops@ が入っている) | sa-generator の権限を借りる | sa-generator だけ |
| sa-bq-direct(書き込みの ID) | raw テーブルにデータを書く | テーブル 1 つだけ |
| Pub/Sub のサービスエージェント | sa-bq-direct の権限を借りる | sa-bq-direct だけ |

これを流れに当てはめると, 次のようになる. 図の (A)〜(D) が, 下のコードの 4 つの権限に対応する.

```
あなた(ops@)
   | (A) sa-generator を借りてよい
   v
sa-generator --(B) publish してよい--> トピック s1-flow-records
                                          |
                                          v
                                 Pub/Sub(サービスエージェント)
                                    | (C) sa-bq-direct を借りてよい
                                    v
                                 sa-bq-direct --(D) 書いてよい--> raw テーブル
```

```hcl
# ===== 生成器の ID =====
resource "google_service_account" "generator" {
  project      = local.proc          # SA もどこかのプロジェクトに属する. ここでは data-proc
  account_id   = "sa-generator"      # → sa-generator@gtp-data-proc-aoyc.iam.gserviceaccount.com
  display_name = "S1 生成器(publish だけ)"
}

# (B) sa-generator は, このトピックにだけ publish してよい
resource "google_pubsub_topic_iam_member" "generator_publisher" {
  project = local.proc
  topic   = google_pubsub_topic.s1.name   # 権限を付ける対象 = トピック 1 つ
  role    = "roles/pubsub.publisher"      # できること = publish だけ(読む, 消すはできない)
  member  = google_service_account.generator.member  # 誰に = "serviceAccount:sa-generator@..."
}
# _iam_member は「この 1 人を足す」だけ. ほかの人の権限は消さない(_binding や _policy は全部を上書きする)

# (A) gcp-data-engineers@ の人は, sa-generator の権限を借りてよい
resource "google_service_account_iam_member" "generator_impersonate" {
  service_account_id = google_service_account.generator.name  # 対象 = sa-generator という SA そのもの
  role               = "roles/iam.serviceAccountTokenCreator" # できること = この SA のトークンを発行する
  member             = "group:gcp-data-engineers@gtpyard.com" # 誰に = グループ(ops@ が入っている)
}

# ===== BigQuery に書く ID =====
resource "google_service_account" "bq_direct" {
  project      = local.proc   # サブスクリプションと同じプロジェクトに置く(プロジェクトをまたぐ利用を避ける)
  account_id   = "sa-bq-direct"
  display_name = "S1 直行経路の BigQuery サブスクリプション"
}

# (D) sa-bq-direct は, このテーブルにだけ書いてよい
resource "google_bigquery_table_iam_member" "bq_direct_writer" {
  project    = local.lake
  dataset_id = google_bigquery_dataset.raw.dataset_id
  table_id   = google_bigquery_table.s1_direct.table_id  # 対象 = テーブル 1 つ
  role       = "roles/bigquery.dataEditor"               # できること = 行の読み書き
  member     = google_service_account.bq_direct.member
}

# (C) Pub/Sub のサービスエージェントは, sa-bq-direct の権限を借りてよい
resource "google_service_account_iam_member" "pubsub_agent_token" {
  service_account_id = google_service_account.bq_direct.name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "serviceAccount:${local.pubsub_agent}"  # 誰に = Pub/Sub 自身
}
```

- どの ID にも「必要な 1 つのリソースに, 必要な 1 つの操作」しか許していない. これが最小権限(P5)だ. プロジェクト全体には権限を付けない.
- IAM の書き方はどれも「対象(何に)× role(何をしてよいか)× member(誰に)」の 3 つだ. リソースの種類ごとに `google_<対象>_iam_member` がある.
- 「借りる」(`roles/iam.serviceAccountTokenCreator`)は, 短い時間だけ使えるトークンを発行してもらうことだ. 鍵ファイルを使わずに済む.
- (A) と (C) は同じ「借りてよい」権限で, 借りる人が違うだけだ. (A) は人(あなた)が手元から借りるもので, (C) は Pub/Sub が自動で借りるものだ.
- サービスエージェントは Google が管理する Pub/Sub 自身の ID だ. Pub/Sub が BigQuery に書くとき, 自分では書かずに sa-bq-direct の権限を借りて書く.

## 10. 出力(outputs.tf)

```hcl
# apply の最後に表示され, state にも残る. ほかの層(Dataflow など)が remote_state で読める
output "s1_topic" {
  value = google_pubsub_topic.s1.id      # "projects/gtp-data-proc-aoyc/topics/s1-flow-records"
}
output "s1_raw_table" {
  value = "${local.lake}.${google_bigquery_dataset.raw.dataset_id}.${google_bigquery_table.s1_direct.table_id}"
}
output "generator_sa" {
  value = google_service_account.generator.email  # 生成器の --impersonate に渡す値
}
```

## 11. apply したときに作られる順番

Terraform は参照と `depends_on` から順番を決める. 互いに関係のないものは同時に作られる.

```
1. スキーマ               データセット raw     sa-generator     sa-bq-direct
      |                       |                    |                |
      v                       v                    |                |
2. トピック               テーブル                 |                |
      |                       |                    |                |
      +--> (B) publish の権限 <--------------------+                |
      |                       +--> (D) 書き込みの権限 <-------------+
      |                            (C) 借用の権限 <-----------------+
      |                            (A) 借用の権限(sa-generator)
      v                                 |
3. サブスクリプション <-----------------+ (D と C が終わってから)
```

## 12. 作業との対応

```
② スキーマの登録              pubsub_schemas.tf
③ トピック                    pubsub.tf(前半)
④ raw テーブル                bigquery_raw.tf
④ BigQuery サブスクリプション pubsub.tf(後半)+ iam.tf(sa-bq-direct)
⑤ 生成器用の SA               iam.tf(sa-generator)+ bootstrap 層(API 2 つ)
⑤ 生成器から送る              generator/internal/sink/pubsub.go
```

## 13. apply で確かめること

設計の段階で確かめきれていない点.

1. proto の int64(マイクロ秒)の event_time を BigQuery の TIMESTAMP 型の列に書けるかは, まだ確かめていない. 書けなければ, サブスクリプションを作る時点で「スキーマが合わない」というエラーになる. その場合は raw の列を INTEGER 型にして, パーティションの方法を変える.
2. `pubsub_agent_token` の付与は, Pub/Sub のサービスエージェントがまだないと失敗する. 失敗したら, サービスエージェントを明示的に作るリソースを足す.
3. サブスクリプションの作成が通っても, 権限が足りないと配信が止まる(D6 の注意点). `gcloud pubsub subscriptions describe s1-bq-direct-sub --project=gtp-data-proc-aoyc` で `state: ACTIVE` になっているかを見る.
