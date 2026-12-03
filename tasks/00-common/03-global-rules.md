# 共通 / 全体ルール・プロジェクト構成・データ経路・命名規則

> 出典: gcp-project-all.md「題材と前提条件」>「全体のルール」、「全体構成」

## このセクションのゴール

全体ルール7つを「何をすれば守ったことになり、どう確かめるか」まで具体化し、全部で共通に使うプロジェクト名、境界、データ経路、命名規則、ラベルを1か所で決める。各部のセクションファイルはここの名前を使う。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| R1 | Terraform だけで作る | 必須 | 各部に含む | 全関門 | なし |
| R2 | サービスアカウント鍵を作らない | 必須 | 各部に含む | 全関門 | P4 |
| R3 | 外部IPを付けない | 必須 | 各部に含む | 全関門 | P4 |
| R4 | リージョンは東京が主、大阪が副 | 必須 | 各部に含む | 全関門 | P4 |
| R5 | 発展は任意 | — | — | — | — |
| R6 | 設計判断を自分の言葉で記録する | 必須 | 各部に含む | 5、8 | 05-deliverables.md |
| R7 | 第5部の配送経路が動いたあとは main への変更をすべてプルリクエスト経由にする | 必須 | 第5部に含む | 6 | E1 |
| R8 | 命名規則とラベル | 必須 | 1h | 1 | なし |

## R1 Terraform だけで作る

- [ ] R1-R1 GCP リソースはすべて infra/ の Terraform で作る。コンソールは調査と確認だけに使う。
- [ ] R1-R2 例外(Cloud Identity の組織作成、ドメイン確認、課金アカウントの作成、GitHub 組織の作成など、Terraform で作れないもの)は runbook の「初回だけの手作業」に列挙する。
- [ ] R1-R3 Kubernetes 上のリソースは k8s/ のマニフェスト(前半は kubectl apply か Terraform、後半は GitOps)で管理し、kubectl edit などの直接変更をしない。
- [ ] R1-R4 Data Studio のレポートは Terraform 管理外なので、作成手順と共有設定を docs/runbook.md に書き、データソースの権限は BigQuery 側(Terraform)で管理する。

確認: X10 の全体再構築で、手作業が残った箇所が0件であること。E10 のドリフト検出で差分が0であること。

## R2 サービスアカウント鍵を作らない

- [ ] R2-R1 組織ポリシー `iam.disableServiceAccountKeyCreation` と `iam.disableServiceAccountKeyUpload` を強制する(P4)。
- [ ] R2-R2 人は `gcloud auth login` と権限借用、CI は Workload Identity 連携(P3)、GKE は Workload Identity 連携、VM はメタデータサーバの SA、Kafka は OAUTHBEARER、Cloud SQL は IAM データベース認証で認証する。
- [ ] R2-R3 外部サービス(GitHub、モデル API)への認証も鍵なしにする。GitHub App の秘密鍵は Secret Manager に置き、取り出せるのは E13 のオペレータの SA だけにする。

確認:

```bash
gcloud asset search-all-resources --scope=organizations/<ORG_ID> \
  --asset-types=iam.googleapis.com/ServiceAccountKey \
  --query='keyType=USER_MANAGED'
# 期待: 0件
```

## R3 外部IPを付けない

- [ ] R3-R1 組織ポリシー `compute.vmExternalIpAccess` を「すべて拒否」にする(P4)。
- [ ] R3-R2 GKE は限定公開ノード、Dataflow は `--no_use_public_ips`(Java は `--usePublicIps=false`)、Spark サーバーレスはサブネット指定で外部IPなし、Cloud SQL は限定公開IPのみ。
- [ ] R3-R3 外向き通信が必要なものだけ Cloud NAT を通す(N10)。

確認:

```bash
gcloud asset search-all-resources --scope=organizations/<ORG_ID> \
  --asset-types=compute.googleapis.com/Instance \
  --query='networkInterfaces.accessConfigs.natIP:*'
# 期待: 0件
```

## R4 リージョン

- [ ] R4-R1 主リージョンは asia-northeast1、副リージョンは asia-northeast2。組織ポリシー `gcp.resourceLocations` で `in:asia-northeast1-locations`、`in:asia-northeast2-locations` に制限する。グローバルリソース(ファイアウォールポリシー、グローバルLBなど)に必要な `global` の扱いを P4 で確認する。
- [ ] R4-R2 BigQuery のデータセットは `asia-northeast1`(単一リージョン)に置く。マルチリージョン US / EU は使わない。
- [ ] R4-R3 大阪は D34(発展)の副系とバックアップに使う。

## R6 設計判断の記録

- [ ] R6-R1 各部の「記録する設計判断」25件と、第4部の X1〜X10 の結果を、docs/adr/ に1判断1ファイルで書く。書式は 05-deliverables.md。
- [ ] R6-R2 実装中に課題書にない判断(例: Beam を Java と Python のどちらで書くか)をした場合も ADR にする。

## R7 プルリクエスト経由の変更

- [ ] R7-R1 E1 のブランチ保護が有効になった日(目安は関門6の前)を runbook に記録し、それ以降の main への直接 push を0件にする。
- [ ] R7-R2 Terraform の apply は CI からだけ実行する。ローカルからの apply は、配送経路ができるまでの bootstrap 層に限る。

確認: GitHub の監査ログと main のコミット履歴で、その日以降のコミットがすべてマージコミット(またはマージキュー経由)であること。

## プロジェクトとフォルダ

| プロジェクト | フォルダ | 置くもの | 境界 | Shared VPC |
| --- | --- | --- | --- | --- |
| seed | bootstrap | Terraform の状態、CI の ID 連携、Cloud KMS、ログ集約、課金エクスポート | 外 | — |
| net-host | platform | Shared VPC ホスト、Cloud Router、HA VPN、Cloud NAT、Cloud DNS、ファイアウォールポリシー | 内 | ホスト |
| platform | platform | GKE、S2 の生成器、配信API、推論サーバ、Cloud SQL | 内 | サービス |
| data-proc | data | Pub/Sub、Kafka、Dataflow、Spark、Airflow、Datastream、学習パイプライン | 内 | サービス |
| data-lake | data | Cloud Storage、BigQuery、Bigtable、Knowledge Catalog、モデルの成果物 | 内 | — |
| devtools | devtools | エージェント用 GKE、Renovate、CI の実行環境 | 外 | 独自 VPC |
| external | external | 擬似オンプレ VPC、外部利用者 VPC、共有データの受け手 | 外 | 独自 VPC |

- プロジェクト ID は `<接頭辞>-<名前>-<4桁の接尾辞>`(例: `gtp-data-lake-7k2q`)。接頭辞は短く(3〜4文字)、接尾辞は X10 の再構築でプロジェクトを作り直す場合に変える。作り直さない方式にするなら接尾辞は固定でよい。どちらにするかは P1 で決める。
- 境界の内側: net-host、platform、data-proc、data-lake(N11)。外側: seed、devtools、external。

## 境界を越える経路(これ以外は拒否)

| 向き | 経路 | 根拠 |
| --- | --- | --- |
| 外 → 内 | 擬似オンプレ → HA VPN → restricted VIP → Pub/Sub、Cloud Storage | N3、N4 |
| 外 → 内 | CI の ID(GitHub Actions、seed の WIF)→ 各 API | N11 |
| 外 → 内 | S6 を書き込む ID(devtools のエージェント実行環境)→ Pub/Sub | N11、E16 |
| 外 → 内 | S7 を書き込む ID(GitHub Webhook の受け口)→ Pub/Sub | N11、E18 |
| 内 → 外 | BigQuery Sharing で external の購読者にマート (a) | D26、N11 |
| 外 → 内(ネットワーク) | external の利用者 VPC → PSC エンドポイント → 配信APIのサービスアタッチメント | N7 |

## データ経路

| 記号 | 経路 | 主な要件 |
| --- | --- | --- |
| S1 | 擬似オンプレVM → HA VPN → Pub/Sub → Dataflow → BigQuery、Bigtable、Iceberg | N3、N4、D1、D2、D7〜D12、D14 |
| S1(直行) | Pub/Sub → BigQuery サブスクリプション → raw | D6 |
| S2 | GKE の生成器 → Kafka → Dataflow → BigQuery | P8、D3、D7 |
| S3 | Cloud SQL → Datastream → BigQuery | N8、D4 |
| S4 | ログシンク → BigQuery | N12、D5 |
| S5 | 擬似オンプレVM → Cloud Storage → Spark → Iceberg | D15 |
| S6 | エージェント実行環境 → Pub/Sub → BigQuery | E16 |
| S7 | GitHub Webhook → Pub/Sub → BigQuery | E18 |
| 変換 | Dataform: raw → staging → mart | D19、D20 |
| 利用 | 配信API、Data Studio、BigQuery Sharing、BigQuery ML | D23〜D26 |
| ML | mart → 特徴量 → 学習 → モデルレジストリ → 推論 | M1〜M12 |

## R8 命名規則とラベル

### 命名規則

| 対象 | 規則 | 例 |
| --- | --- | --- |
| サービスアカウント | `sa-<ワークロード>` | `sa-dataflow-s1`、`sa-gke-api`、`sa-tf-network` |
| Pub/Sub トピック | `<データ記号>-<用途>` | `s1-flow-raw`、`s1-flow-dlq`、`s6-agent-log` |
| サブスクリプション | `<トピック>-<消費者>` | `s1-flow-raw-dataflow`、`s1-flow-raw-bqsub` |
| BigQuery データセット | `<層>`(環境は接尾辞) | `raw`、`staging`、`mart`、`raw_pr123`(E3) |
| BigQuery テーブル | `<データ記号>_<内容>` | `s1_flow_raw`、`s2_trace_raw`、`mart_ttft_quality` |
| バケット | `<プロジェクトID>-<用途>` | `gtp-data-lake-7k2q-iceberg` |
| KMS | キーリング `kr-<リージョン>`、鍵 `key-<サービス>` | `kr-asia-northeast1/key-bigquery` |
| サブネット | `sn-<用途>-<リージョン略>` | `sn-gke-an1`、`sn-dataflow-an1`、`sn-proxy-an1`、`sn-psc-an1` |
| GKE 名前空間 | `<用途>`、検証環境は `pr-<番号>` | `generator`、`api`、`reprocess`、`pr-123` |
| ADR | `NNNN-<slug>.md` | `0201-vip-vs-psc.md` |

### 必須ラベル

ラベルは X5(費用の配賦)、X7(通信費用)、E6(ラベル必須の検査)で使う。全リソースに付け、E6 のポリシー検査で欠落を拒否する。

| キー | 値の例 | 意味 |
| --- | --- | --- |
| `env` | `prod`、`pr-123`、`dev` | 環境 |
| `part` | `p1`〜`p6` | 課題書のどの部のリソースか |
| `system` | `platform`、`network`、`data`、`devops`、`ml` | 系統 |
| `data-source` | `s1`〜`s7`、`none` | どのデータの経路か |
| `owner` | `self`、`agent` | 作った主体(人か機械か)。E18 の比較に使う |
| `cost-center` | `analytics`、`devtools`、`ml`、`shared` | 費用の配賦先 |
| `ephemeral` | `true`、`false` | 毎日の破棄対象か(04-cost-management.md) |
| `managed-by` | `terraform`、`config-connector`、`gitops` | 管理手段(P11 の責任分界) |

- [ ] R8-R1 Terraform のプロバイダ設定 `default_labels` で `managed-by`、`env` を全リソースに付ける。
- [ ] R8-R2 ラベルを付けられないリソース(一部の IAM、組織ポリシーなど)は一覧にして E6 の検査対象から外す。
- [ ] R8-R3 BigQuery のジョブにもラベル(`tenant`、`mart`、`caller`)を付け、X5 のテナント別配賦に使う。

## 受け入れ基準

- [ ] 上の R2、R3 の確認コマンドがどちらも0件を返す。
- [ ] `gcloud asset search-all-resources --scope=organizations/<ORG_ID> --query='NOT labels.env:*'` の結果が、R8-R2 の除外一覧と一致する。
- [ ] runbook の「初回だけの手作業」以外に、手作業で作ったリソースがない。
