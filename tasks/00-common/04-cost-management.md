# 共通 / 費用の管理

> 出典: gcp-project-all.md「費用の管理」

## このセクションのゴール

高いリソースを「使う日だけ作り、終わったら Terraform で破棄する」運用を、tfvars のフラグ1つで切り替えられる形にする。予算アラート、課金エクスポート、走査量の上限が初日から効いている。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| C1 | 予算とアラートの Terraform 化 | 必須 | 0.5h | 1 | PR7、P2 |
| C2 | 課金データの BigQuery エクスポート | 必須 | 0.3h | 1 | PR7 |
| C3 | BigQuery の走査量上限 | 必須 | 0.3h | 1 | PR7 |
| C4 | 使う日だけ作る仕組み(フラグと層の分割) | 必須 | 2h | 2 | P2 |
| C5 | 毎日の破棄チェックリストとスクリプト | 必須 | 1h | 2 | C4 |
| C6 | 費用の見える化 | 必須 | 1h | 3 | C2 |

## 前提

- PR7 で予算アラートと課金エクスポートを手作業で先に有効にしている。
- P2 の Terraform 4層(bootstrap、network、platform、data)が使える。

## C1 予算とアラート

- [ ] C1-R1 `google_billing_budget` を seed の bootstrap 層で管理する。閾値は 50%、80%、100%(実績)と 100%(予測)。
- [ ] C1-R2 通知先はメールと Pub/Sub トピック `billing-alerts`(seed)。100% 到達時に通知を見て手動で破棄する運用を基本にし、自動停止(Cloud Run functions で ephemeral リソースのノード数を0にする等)は任意とする。
- [ ] C1-R3 月額の上限を下表に記入する。

| 項目 | 値 |
| --- | --- |
| 総額上限(12月〜3月) | 120,000 円 |
| 月額上限 | 30,000 円 |
| 1日の目安 | 月額上限 ÷ 作業日数 |

## C2 課金データの BigQuery エクスポート

- [ ] C2-R1 標準の使用料金、詳細な使用料金(リソース単位)、料金データの3種を seed の `billing_export` に出す。
- [ ] C2-R2 データセットは Terraform で管理する(エクスポート設定自体はコンソールのみ。runbook に記録)。
- [ ] C2-R3 X5(テナント別配賦)、X7(通信費用)、C6 でこのデータを使う。ラベル(03-global-rules.md の R8)が配賦の鍵になる。

## C3 BigQuery の走査量上限

- [ ] C3-R1 プロジェクト単位の1日あたり上限(`QueryUsagePerDay`)を data-lake と data-proc に設定する。初期値の決め方: オンデマンド単価 × 上限量 が1日の目安の20%以内。
- [ ] C3-R2 ユーザー単位の上限(`QueryUsagePerUserPerDay`)を設定し、エージェントや自動ジョブの暴走を抑える。
- [ ] C3-R3 Dataform と Airflow のジョブには `maximum_bytes_billed` を設定する。
- [ ] C3-R4 上限は Terraform(`google_service_usage_consumer_quota_override`)で管理する。

初日に seed へ設定した値(2026-12-03, gcloud で手作業): プロジェクト 200 GiB/日、ユーザーあたり 100 GiB/日。オンデマンド料金で1日あたり約200円で、1日の目安(約1,000〜1,500円)の20%前後。

## C4 使う日だけ作る仕組み

### 方針

- `terraform apply -target` には頼らない。ターゲット指定は依存関係を壊しやすく、X10 の再構築とも相性が悪い。
- 代わりに、高いリソースを「常設」と「ephemeral(使う日だけ)」に分け、ephemeral のリソースは tfvars のブール値フラグと `count` / `for_each` で作り分ける。
- 状態を持つもの(データ)は常設側に置き、ephemeral 側を消してもデータが消えないようにする。Bigtable のように消すとデータも消えるものは「生成器で入れ直す」と割り切る。

### フラグの一覧

`infra/<層>/ephemeral.auto.tfvars` に置く。CI の apply でも同じファイルを使う。

| リソース | 層 | フラグ | 常設側に残すもの | 破棄時の注意 |
| --- | --- | --- | --- | --- |
| Managed Service for Apache Airflow | data | `enable_airflow` | DAG(リポジトリ)、DAG 用バケットは不要 | D22 に取り組む数日だけ true |
| Managed Service for Apache Kafka | data | `enable_kafka` | トピック定義(コード) | 消すとメッセージも消える。生成器で入れ直す |
| Bigtable | data | `enable_bigtable` | 行キー設計、GC ポリシー(コード) | 1ノード。消すとデータも消える |
| Dataflow ストリーミングジョブ | data | `enable_streaming_jobs` | Flex テンプレート、BigQuery のテーブル | ドレインしてから破棄(下記) |
| GKE ノードプール | platform | `gke_node_count`(0 にする) | クラスタ本体 | クラスタ管理料はかかる。長期間使わないならクラスタごと `enable_gke` |
| Cloud SQL | platform | `cloudsql_activation_policy`(`NEVER` で停止) | インスタンスとデータ | 停止中もストレージ課金。Datastream のストリームは一時停止 |
| HA VPN | network | `enable_hybrid` | Cloud Router の ASN 設計 | トンネル4本 × 時間課金。ネットワーク作業日だけ |
| BigQuery の予約(D32) | data | `enable_reservation` | なし | 自動スケールの上限を小さく |
| Cloud NAT、LB、PSC エンドポイント | network / platform | `enable_nat`、`enable_psc` | アドレス予約は残してよい | 毎日の破棄対象 |
| エージェント用 GKE | devtools | `agent_node_count` | クラスタ本体 | 作業がないときは 0 |
| モデル API | devtools | (上限値) `agent_cost_limit_per_task`、`agent_cost_limit_per_day` | — | E15 の上限を最初に入れる |
| Cloud Workstations | data-proc 等 | `workstation_idle_timeout` | 構成とイメージ | 無操作の自動停止を短く(例: 30分) |
| 学習ジョブと探索 | data-proc / platform | `training_max_parallel` | パイプライン定義 | Spot、同時実行数を絞る |
| GPU(M15、M16) | platform | `enable_gpu_pool` | — | 発展に取り組む時間だけ |

- [ ] C4-R1 上の各フラグを変数として定義し、既定値は false(または 0)にする。
- [ ] C4-R2 ephemeral なリソースにはラベル `ephemeral=true` を付ける(03-global-rules.md)。
- [ ] C4-R3 `make up-<作業名>` / `make down` で tfvars のフラグを切り替えて apply するスクリプト(tools/cost/)を作る。後半は、フラグの変更もプルリクエスト経由にする(R7)。
- [ ] C4-R4 Dataflow のストリーミングジョブは Terraform で消す前にドレインする。`google_dataflow_flex_template_job` の `on_delete = "drain"` を使うか、スクリプトで `gcloud dataflow jobs drain` を実行してから apply する。
- [ ] C4-R5 依存関係に注意する: Datastream は Cloud SQL が止まっている間は一時停止させる。Kafka を消す日は S2 の生成器と Dataflow の S2 入力も止める。

## C5 毎日の破棄チェックリスト

作業を終える日は、次を上から順に確認する。スクリプト `tools/cost/daily-teardown.sh` で自動化し、最後に残存リソースの一覧を出す。

- [ ] Dataflow のストリーミングジョブをドレインした(`gcloud dataflow jobs list --status=active --region=asia-northeast1` が空)。
- [ ] Airflow の環境がない(D22 の作業期間を除く)。
- [ ] Kafka クラスタがない(S2 を使う作業日を除く)。
- [ ] Bigtable インスタンスがない。
- [ ] GKE の全ノードプールが 0 ノード(platform と devtools の両方)。
- [ ] Cloud SQL が停止している。
- [ ] HA VPN のトンネルがない(ネットワーク作業日の翌日以降)。
- [ ] Cloud NAT、ロードバランサ、PSC エンドポイントがない。
- [ ] BigQuery の予約がない。
- [ ] Cloud Workstations が停止している。
- [ ] 実行中の学習ジョブ、探索がない。
- [ ] GPU ノードプールがない。

確認コマンド(ラベルで一括確認):

```bash
gcloud asset search-all-resources --scope=organizations/<ORG_ID> \
  --query='labels.ephemeral=true AND state:(RUNNING OR ACTIVE OR READY)' \
  --format='table(assetType,name,location)'
# 期待: 0件(作業中を除く)
```

## C6 費用の見える化

- [ ] C6-R1 `billing_export` から日別・サービス別・ラベル(`part`、`system`、`cost-center`)別の費用を出すビューを作る。前半は BigQuery のビュー、第3部のマートができたら Dataform に移す。
- [ ] C6-R2 Data Studio(D24 と同じレポート)に費用のページを足す。
- [ ] C6-R3 週に1回、費用の推移を見て、予測が月額上限を超えそうなら翌週の作業計画を見直す(schedule の Day ファイルに書く)。

## データ量の考え方

- 生成器は毎秒数百件で十分(02-generator.md の G9-R1)。
- VPC Flow Logs のサンプリング率は低め(例 0.1)、集約間隔は長め(例 5分)から始め、N12 で費用から決める。
- ログシンクはフィルタで絞る(D5)。データアクセス監査ログは必要なサービスだけ有効にする。

## 受け入れ基準

- [ ] すべてのフラグを false / 0 にして apply すると、C5 の確認コマンドが0件を返す。
- [ ] フラグを true にして apply すると、そのリソースが作られ、データ経路(例: S1 → Dataflow → BigQuery)が動く。
- [ ] 予算アラートのテスト通知が Pub/Sub に届く。

## 証拠

- docs/evidence/cost-estimate-first-half.md、docs/evidence/cost-estimate-second-half.md: 料金計算ツールの見積もり
- docs/evidence/cost-daily-teardown.txt: 破棄スクリプトの実行結果(1回分)
- docs/evidence/cost-monthly-actual.md: 月ごとの実績(C6 のビューの出力)

## 注意点

- GKE のクラスタ管理料はノード数0でもかかる(無料枠はゾーンクラスタ1つ分)。platform のクラスタをゾーンクラスタにする理由になる。
- Cloud SQL は停止中もストレージとバックアップに課金される。
- HA VPN を毎日作り直すと、BGP セッションの確立や接続テスト(N13)の確認に時間がかかる。ネットワーク作業を連続した日にまとめる。
