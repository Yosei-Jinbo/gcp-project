# 第2部 ネットワーク / VPC Service Controls

> 出典: gcp-project-all.md 第2部「必須要件」N11

## このセクションのゴール

net-host、platform、data-proc、data-lake を1つのサービス境界に入れ、境界の外へのデータ持ち出しを API のレベルで拒否する。いきなり強制せず、ドライランで違反ログを集め、上りと下りのルールを最小にしてから強制モードに切り替える。関門3(2027-01-06)で強制モードになっていることが条件である。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| N11 | VPC Service Controls | 必須 | 4h(ドライラン期間を除く) | 3(2027-01-06) | N2〜N8、P1、P3、D5 |

## 前提

- 組織があり、自分が Access Context Manager の管理者権限(`roles/accesscontextmanager.policyAdmin`)を持つ。
- D5 の組織レベル集約シンクで、監査ログが BigQuery に入っている(違反ログを SQL で集計するため)。
- P3 の CI 用 SA、D26 の BigQuery Sharing、第5部の S6 / S7 の書き込み SA が決まっている(S6 / S7 は後半で作るので、ルール案だけ先に書き、後半で有効にする)。
- ドライランは、関門2(2026-12-23)の直後から最低1週間流しておく。年末年始に全経路を一度ずつ動かして違反を出し切る。

---

## N11 VPC Service Controls

- 区分: 必須
- 想定工数: 4h
- 関門: 3(2027-01-06)
- 依存: N2〜N8、P1、P3、D5

### 目的

IAM が正しくても、盗まれた認証情報や設定の誤りでデータが境界外のプロジェクトにコピーされる経路は残る。境界はその経路(境界外のバケットへの書き出し、境界外のプロジェクトへのテーブルコピー等)を API の段階で拒否する。合格条件「持ち出しの拒否」の本体である。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/bootstrap/access_policy.tf | 組織のアクセスポリシー(なければ作る) |
| infra/network/vpcsc_perimeter.tf | サービス境界、ドライラン構成、上り / 下りルール |
| infra/network/vpcsc_rules/*.tf | 許可する ID ごとのルール(1 ID 1ファイル) |
| docs/network/vpcsc-dryrun-report.md | ドライランで出た違反の集計と、それぞれの扱い(ルール化 / 設計で消す / 拒否のまま) |
| tools/vpcsc/violations.sql | 違反ログを集計する SQL |

GCP 上に作るリソース:

| リソース | Terraform リソース名 |
| --- | --- |
| アクセスポリシー(組織) | google_access_context_manager_access_policy |
| サービス境界(境界タイプ REGULAR) | google_access_context_manager_service_perimeter |
| 上り / 下りルール | 境界リソース内の `status.ingress_policies` / `status.egress_policies`、ドライランは `spec.*` と `use_explicit_dry_run_spec = true` |
| アクセスレベル(必要な場合のみ。例: 調査用に自分の端末の IP) | google_access_context_manager_access_level |

### 境界に入れるもの

| 項目 | 値 |
| --- | --- |
| プロジェクト | net-host、platform、data-proc、data-lake(プロジェクト番号で指定) |
| 制限するサービス | bigquery、storage、pubsub、dataflow、bigtable、bigtableadmin、datastream、managedkafka、dataproc、composer、dataplex、datacatalog、dataform、aiplatform、container、artifactregistry、logging、monitoring、sqladmin、secretmanager、dlp など。使うサービスを P1 の API 有効化一覧から洗い出して決める |
| VPC で使えるサービスの制限(`vpc_accessible_services`) | 有効にし、`RESTRICTED-SERVICES` に限定するかを決める |
| 境界外 | seed、devtools、external |

### 手順

1. **境界案を書く**: 上記の構成でドライラン(`spec`)だけを持つ境界を作る。`status` は空のまま(何も拒否しない)。
2. **違反を集める**: 1週間以上、全経路(S1〜S5、CI の plan / apply、Dataform、Airflow、Spark、BigQuery Sharing、配信 API、CMEK の鍵利用、ログシンク)を一度ずつ動かす。
3. **集計する**: BigQuery の監査ログ(D5)を tools/vpcsc/violations.sql で集計する。集計軸は「サービス、メソッド、呼び出し元の ID、送信元(プロジェクト / ネットワーク / IP)、宛先プロジェクト、違反の理由」。
4. **仕分ける**: 違反1件ごとに、(a) 正規の経路なので上り / 下りルールにする、(b) 設計を変えて違反そのものを消す、(c) 拒否されるべきなので拒否のままにする、のどれかに決め、docs/network/vpcsc-dryrun-report.md に記録する。
5. **ルールを最小化する**: (a) のルールは「ID × 送信元 × サービス × メソッド × 宛先リソース」をすべて絞る。`*`(全メソッド)や全 ID を使わない。
6. **再びドライラン**: ルールを `spec` に入れて、違反が (c) だけになることを確かめる。
7. **強制する**: `spec` を `status` に移す(`use_explicit_dry_run_spec` の切り替え)。直後に全経路を動かし、壊れていないことを確かめる。

### 許可する3つの ID とルール案

課題書の指定は次の3つだけである。それぞれのルール案を1ファイルずつ書く。

| ID | 方向 | 送信元 / 宛先 | サービスとメソッド | 対象リソース | 時期 |
| --- | --- | --- | --- | --- | --- |
| CI の ID(P3 の Workload Identity 連携で借用する Terraform 実行 SA) | 上り | 送信元: 境界外の呼び出し(GitHub Actions のランナー = インターネット)。`sources.access_level` または全送信元、`identities` は CI の SA だけ | Terraform が使う管理 API(compute、container、bigquery、storage、pubsub、dataflow、datastream、cloudkms 参照 等)。`method = "*"` を使う場合は理由を書く | 境界内の4プロジェクト | 前半 |
| CI の ID | 下り | 境界内 → seed(Terraform 状態バケット) | storage.googleapis.com の読み書き | seed プロジェクト | 前半 |
| BigQuery Sharing による external への共有 | 上り / 下り | external の購読者 ID ⇄ data-lake のリスティングと共有データセット | analyticshub.googleapis.com、bigquery.googleapis.com(購読、リンクされたデータセットの読み取り) | data-lake の共有用データセット、external プロジェクト | 前半 |
| S6 と S7 を書き込む ID(devtools の書き込み SA) | 上り | 送信元: devtools プロジェクト、`identities` は S6 / S7 の書き込み SA だけ | pubsub.googleapis.com の `google.pubsub.v1.Publisher.Publish` だけ | data-proc の S6 / S7 トピック | 後半(ルール案は前半に書き、後半で有効化) |

### 3つ以外に違反として出てくる見込みのもの

課題書は許可を3つに限っている。次のものはドライランで違反になる見込みが高いので、設計で消すか、例外として ADR に理由を書くかを決める。

| 見込まれる違反 | 原因 | 選択肢 |
| --- | --- | --- |
| CMEK の鍵利用(境界内のサービス → seed の Cloud KMS) | 鍵が境界外の seed にある(P6) | cloudkms を制限サービスに入れない / seed の鍵への下りルール / 鍵を境界内に置き直す |
| 組織の集約ログシンク → data-lake の BigQuery | シンクの書き込み ID が境界外から書き込む(D5) | シンクの書き込み ID への上りルール / シンクの宛先を変える |
| seed の集約シンク(P10)へのログ送信 | ログの宛先が境界外 | logging を制限サービスから外すかを検討 |
| 自分が手元の端末から bq / gcloud で調査する | 端末は境界外 | アクセスレベル(IP 範囲)/ Cloud Workstations(E17)を境界内に置いて使う |
| Artifact Registry からのイメージ取得 | レジストリを境界外(devtools)に置いた場合 | 第5部の設計判断「Artifact Registry を境界の内と外のどちらに置くか」で決める |

### 詳細要件

- [ ] N11-R1 境界の構成(プロジェクト、制限サービス、VPC で使えるサービス)を Terraform で書き、最初は `use_explicit_dry_run_spec = true` で `spec` のみを持たせる。
- [ ] N11-R2 ドライランを最低1週間流し、手順2の全経路を一度ずつ動かす。動かした日時と経路を docs/network/vpcsc-dryrun-report.md に記録する。
- [ ] N11-R3 違反ログを集計する SQL を tools/vpcsc/violations.sql に置く。監査ログのうち `protoPayload.metadata.@type = "type.googleapis.com/google.cloud.audit.VpcServiceControlAuditMetadata"` を対象にし、ドライランの違反(`dryRun = true`)と強制の違反を分けて数える。
- [ ] N11-R4 違反の全件を (a)(b)(c) に仕分け、(a) は許可する3つの ID のどれかに当てはまることを確認する。当てはまらないものは (b) として設計を変えるか、例外として ADR に書く。
- [ ] N11-R5 上り / 下りルールは、ID、送信元、サービス、メソッド、宛先リソースをすべて指定する。全メソッドを許可する場合は理由を ADR に書く。
- [ ] N11-R6 S6 / S7 のルールは、前半の時点では Terraform にコメントアウトか `count = 0` で用意し、後半(第5部)で有効にする。
- [ ] N11-R7 強制に切り替えたら、S1〜S5 の全経路、CI の plan / apply、BigQuery Sharing の購読を動かし、すべて成功することを確かめる。
- [ ] N11-R8 強制の違反が出たときの調べ方(エラーの `vpcServiceControlsUniqueIdentifier` から監査ログを引く手順)を docs/runbook.md に書く。
- [ ] N11-R9 境界の構成変更は CI の apply 経由だけで行う。手元から境界を変更しない(境界を誤って広げると持ち出し防止が破れるため、変更はレビューを通す)。

### 受け入れ基準

- [ ] `gcloud access-context-manager perimeters describe <perimeter> --policy=<policy-id> --format=json` で、`status.resources` に4プロジェクトがあり、`status.restrictedServices` が設計どおり、`useExplicitDryRunSpec` が `false`(強制)。
- [ ] 持ち出しの拒否(合格条件): 境界内のテーブルを境界外(external)のバケットへ書き出すと拒否される。
  ```
  bq extract --destination_format=CSV <data-lake>:mart.a_inference_quality gs://<external-bucket>/leak.csv
  # 期待: "VPC Service Controls: Request is prohibited by organization's policy. vpcServiceControlsUniqueIdentifier: ..."
  ```
- [ ] 境界外のプロジェクトへのテーブルコピーが拒否される: `bq cp <data-lake>:mart.xxx <external>:tmp.xxx`。
- [ ] 境界外のバケットへの `gcloud storage cp gs://<data-lake-bucket>/obj gs://<external-bucket>/` が拒否される。
- [ ] 上記の拒否が監査ログ(BigQuery の S4)に違反として残り、tools/vpcsc/violations.sql で引ける。
- [ ] external から読めるのは BigQuery Sharing 経由の共有だけ: external の購読者がリンクされたデータセットを `bq query` で読める。同じ ID で data-lake の他のデータセットを直接読もうとすると拒否される。
- [ ] 擬似オンプレからの S1 の publish(N4)と、CI の apply が強制後も成功する。

### 証拠

- docs/evidence/N11-perimeter.txt: 境界の describe 出力(強制モード)
- docs/evidence/N11-dryrun-report.md: ドライランの違反集計と仕分け(docs/network/vpcsc-dryrun-report.md へのリンクでもよい)
- docs/evidence/N11-exfiltration-denied.txt: bq extract / bq cp / gcloud storage cp が拒否された出力
- docs/evidence/N11-violation-log.txt: 違反の監査ログを SQL で引いた結果
- docs/evidence/N11-sharing-only.txt: BigQuery Sharing 経由の読み取り成功と直接読み取りの拒否

### 関連する設計判断

- docs/adr/0207-net-host-in-perimeter.md(必須。09 の設計判断3)
- docs/adr/0211-vpcsc-ingress-egress.md(任意。ルールの最小化と例外の扱い)
- docs/adr/0205-google-api-access-vip-vs-psc.md(必須。restricted VIP / PSC との関係)

### 注意点

- 境界を強制すると、境界外の端末からコンソールや bq での調査ができなくなる。調査用のアクセスレベルを作るか、境界内の Cloud Workstations を使う。どちらにしたかを runbook に書く。
- 擬似オンプレから VPN 経由で来た API 呼び出しは、VPN トンネルを持つ VPC(net-host)のネットワークから来たものとして扱われる。net-host を境界に入れないと、擬似オンプレからの publish が境界外からの呼び出しとして拒否される。これが設計判断3の核心なので、ドライランの違反ログで実際に確かめる。
- 境界の変更は反映まで数分かかることがある。切り替え直後の失敗は少し待ってから再確認する。
- Terraform で `status` と `spec` を同時に扱うときは、ドライラン用の専用リソース(`google_access_context_manager_service_perimeter_dry_run_*` 系)と混在させない。どちらか一方の書き方に統一する。
