# 合格条件 / 前半(2027-01-18 まで)

> 出典: gcp-project-all.md「合格条件」>「前半(1/18まで)」

## このファイルの使い方

前半15項目それぞれについて、関係する要件、事前条件、検証手順、期待結果、証拠ファイル名を書く。証拠は 00-common/05-deliverables.md の DL3 の規則で docs/evidence/ に残す。slug は `ac1`〜`ac15`。

コマンド中の `<ORG_ID>`、`<SEED>`、`<NET_HOST>`、`<PLATFORM>`、`<DATA_PROC>`、`<DATA_LAKE>`、`<EXTERNAL>` は各プロジェクト ID に置き換える。

## 一覧

| slug | 項目 | 関門 | 主な要件 |
| --- | --- | --- | --- |
| ac1 | 再現 | 4〜5 | P1〜P3、X10 |
| ac2 | 禁止の強制 | 1〜3 | P4、R2、R3 |
| ac3 | 閉域の端から端 | 2 | N3、N4、N5、N13、D2、D7、D20 |
| ac4 | 名前解決 | 2 | N5 |
| ac5 | 集計の正しさ | 2 | G7、G10、D8、D9、D12 |
| ac6 | 無停止の入れ替え | 3 | D13 |
| ac7 | 検出の一致 | 3 | D10、D25、G6 |
| ac8 | CDC | 2〜3 | N8、D4、D11 |
| ac9 | エンジン間の相互運用 | 3 | D14、D15、D16 |
| ac10 | スキーマ進化 | 4 | X6、G8 |
| ac11 | テナント分離と列の保護 | 3 | D27、D28 |
| ac12 | 持ち出しの拒否 | 3 | N11、D26 |
| ac13 | 利用者の経路 | 3 | N7、D23 |
| ac14 | 品質と来歴 | 3 | D22、D29、D30 |
| ac15 | 説明 | 5 | 各部の設計判断 |

## ac1 再現

- [ ] 全リソースを破棄したあと、CI からの apply だけで全体が元に戻る。

- 関係する要件: P1、P2、P3、X10、DL4
- 関門: 4(X10 の実施)、5(証拠)
- 事前条件: 全層の Terraform が main にマージ済み。runbook の「全体の破棄と再構築」が書かれている。

### 検証手順

1. data → platform → network の順に destroy する(bootstrap 層の seed、状態バケット、WIF は残す)。
   ```bash
   gh workflow run terraform-destroy.yml -f layer=data
   gh workflow run terraform-destroy.yml -f layer=platform
   gh workflow run terraform-destroy.yml -f layer=network
   ```
2. 破棄後に残ったリソースを確認する。
   ```bash
   gcloud asset search-all-resources --scope=folders/<PLATFORM_FOLDER> --format='table(assetType,name)'
   gcloud asset search-all-resources --scope=folders/<DATA_FOLDER> --format='table(assetType,name)'
   ```
3. main への空コミット(またはワークフローの手動実行)で network → platform → data の apply を CI から実行する。
4. k8s のマニフェストを適用し、生成器を流して ac3、ac5 の確認を再度通す。
5. 手元からの apply、コンソール操作を一度もしていないことを、Cloud Audit Logs の作成者で確認する。
   ```bash
   gcloud logging read 'protoPayload.methodName=~"create|insert" AND NOT protoPayload.authenticationInfo.principalEmail=~"sa-tf-"' \
     --organization=<ORG_ID> --freshness=1d --format='table(timestamp,protoPayload.authenticationInfo.principalEmail,protoPayload.methodName)'
   ```

### 期待結果

- 破棄後、platform と data のフォルダ配下にリソースが残っていない(プロジェクト自体を残す方式なら、プロジェクトと有効化した API だけ)。
- CI の apply がすべて成功し、ac3、ac5 が再び通る。
- 手順5の結果が0件(作成操作はすべて Terraform の SA)。

### 証拠

- docs/evidence/ac1-destroy-log.txt、ac1-apply-log.txt(CI のログ)
- docs/evidence/ac1-asset-after-destroy.txt
- docs/evidence/ac1-audit-creators.txt
- docs/evidence/ac1-manual-steps.md(手作業が残った箇所と、0件にした経緯)

## ac2 禁止の強制

- [ ] 外部IPつきのVMとサービスアカウント鍵を作ろうとすると、組織ポリシーで拒否される。Cloud Asset Inventory で検索すると、外部IPと鍵が0件である。

- 関係する要件: P4、R2、R3
- 関門: 1(ポリシー強制)、3(再確認)

### 検証手順

```bash
# 外部IPつきVMの作成(拒否されるべき)
gcloud compute instances create ac2-test --project=<PLATFORM> --zone=asia-northeast1-a \
  --subnet=projects/<NET_HOST>/regions/asia-northeast1/subnetworks/sn-gke-an1 --machine-type=e2-micro
# 鍵の作成(拒否されるべき)
gcloud iam service-accounts keys create /dev/null --iam-account=sa-gke-api@<PLATFORM>.iam.gserviceaccount.com
# 残存の確認
gcloud asset search-all-resources --scope=organizations/<ORG_ID> \
  --asset-types=compute.googleapis.com/Instance --query='networkInterfaces.accessConfigs.natIP:*'
gcloud asset search-all-resources --scope=organizations/<ORG_ID> \
  --asset-types=iam.googleapis.com/ServiceAccountKey --query='keyType=USER_MANAGED'
# 6つのポリシーの有効状態
gcloud org-policies list --organization=<ORG_ID>
```

### 期待結果

- VM 作成は `constraints/compute.vmExternalIpAccess` 違反で失敗する。
- 鍵作成は `constraints/iam.disableServiceAccountKeyCreation` 違反で失敗する。
- 残存の確認はどちらも0件。
- P4 の6つの制約がすべて組織に設定されている。

### 証拠

- docs/evidence/ac2-deny-external-ip.txt、ac2-deny-sa-key.txt、ac2-asset-zero.txt、ac2-org-policies.txt

## ac3 閉域の端から端

- [ ] 外部IPのない擬似オンプレVMから送った S1 が、VPN、Pub/Sub、Dataflow を通って BigQuery の mart に現れる。接続テストがその経路を示す。

- 関係する要件: N3、N4、N5、N13、D1、D2、D7、D12、D19、D20、G9
- 関門: 2
- 事前条件: `enable_hybrid`、`enable_streaming_jobs` が true。Dataform の本番リリース構成がある。

### 検証手順

1. 擬似オンプレVMに外部IPがないことを確認する。
   ```bash
   gcloud compute instances describe onprem-gen --project=<EXTERNAL> --zone=asia-northeast1-a \
     --format='value(networkInterfaces[0].accessConfigs)'
   ```
2. VM 上で名前解決と送信をする(IAP ではなく OS Login + 内部経路で入る)。
   ```bash
   dig +short pubsub.googleapis.com   # 199.36.153.4〜7 のいずれか
   gen run --seed 42 --scenario baseline --sink pubsub --topic projects/<DATA_PROC>/topics/s1-flow-raw --duration 10m
   ```
3. ウォーターマークが進んだあと、mart を確認する。
   ```bash
   bq query --use_legacy_sql=false 'SELECT COUNT(*) FROM `<DATA_LAKE>.mart.mart_job_congestion` WHERE run_seed = 42'
   ```
4. 接続テストを実行する。
   ```bash
   gcloud network-management connectivity-tests describe ct-onprem-to-restricted-vip --project=<NET_HOST>
   ```

### 期待結果

- 手順1の出力が空。手順2で restricted VIP に解決される。
- 手順3で行が返る。
- 接続テストの結果が `REACHABLE` で、経路に VPN トンネルが含まれる。

### 証拠

- docs/evidence/ac3-onprem-no-external-ip.txt、ac3-dns-vip.txt、ac3-mart-rows.txt
- docs/evidence/ac3-connectivity-test.png(N13 の結果画面)

## ac4 名前解決

- [ ] 擬似オンプレから GCP 側の限定公開ゾーンの名前が引ける。GCP 側から擬似オンプレのゾーンの名前も引ける。

- 関係する要件: N5
- 関門: 2

### 検証手順

```bash
# 擬似オンプレVMから(自前DNS → 受信サーバーポリシーの転送先IP)
dig @<onprem-dns-ip> api.internal.<gcp-zone> +short
dig @<onprem-dns-ip> storage.googleapis.com +short
# GCP 側(GKE の Pod か net-host のVM)から
kubectl run dnstest --rm -it --image=busybox -n api -- nslookup gen01.onprem.<onprem-zone>
```

### 期待結果

- 擬似オンプレから、GCP 側限定公開ゾーンの名前と googleapis.com(VIP)が解決できる。
- GCP 側から、擬似オンプレのゾーンの名前が、転送ゾーン経由で解決できる。

### 証拠

- docs/evidence/ac4-onprem-to-gcp.txt、ac4-gcp-to-onprem.txt

## ac5 集計の正しさ

- [ ] 重複、順序の入れ替え、遅延を注入した S1 と S2 に対して、BigQuery の集計が生成器の正解と完全に一致する。

- 関係する要件: G6、G7、G10、D7、D8、D9、D11、D12
- 関門: 2
- 事前条件: シナリオ `late-dup-reorder`(重複率5%、順序入替、遅延最大10分)を testdata に固定している。

### 検証手順

```bash
gen truth --seed 42 --scenario late-dup-reorder --out truth/
gen run   --seed 42 --scenario late-dup-reorder --sink pubsub ...   # S1
gen run   --seed 42 --scenario late-dup-reorder --sink kafka  ...   # S2
verify --truth truth/ --kind fixed10s  --bq <DATA_LAKE>.staging.s1_flow_fixed10s  --wait-until-watermark <終了時刻+10m>
verify --truth truth/ --kind sliding1m --bq <DATA_LAKE>.staging.s1_flow_sliding1m
verify --truth truth/ --kind sessions  --bq <DATA_LAKE>.staging.s1_flow_sessions
verify --truth truth/ --kind s2_ttft   --bq <DATA_LAKE>.mart.mart_ttft_quality
```

### 期待結果

- 4つの `verify` がすべて終了コード0(差分0件)。
- 注入した重複件数が、パイプラインの重複排除カウンタ(D9)と一致する。

### 証拠

- docs/evidence/ac5-verify-fixed10s.md、ac5-verify-sliding1m.md、ac5-verify-sessions.md、ac5-verify-s2-ttft.md
- docs/evidence/ac5-scenario.yaml(使ったシナリオ設定)

## ac6 無停止の入れ替え

- [ ] データを流し続けたまま D13 の2通りの入れ替えをしても、集計が正解と一致する。

- 関係する要件: D13、G10
- 関門: 3

### 検証手順

1. 生成器を流し続ける(`--duration 60m`)。
2. 互換性のある更新を行う。
   ```bash
   gcloud dataflow flex-template run s1-agg --update --region=asia-northeast1 --template-file-gcs-location=... \
     --transform-name-mappings='{"OldStep":"NewStep"}'
   ```
3. 互換性のない変更を、ドレインしてから再起動で行う。
   ```bash
   gcloud dataflow jobs drain <JOB_ID> --region=asia-northeast1
   gcloud dataflow flex-template run s1-agg-v3 ...   # 未処理分は Pub/Sub のサブスクリプションから再開
   ```
4. 終了後に ac5 と同じ `verify` を実行する。

### 期待結果

- 2回の入れ替えのあとも `verify` が差分0件。
- ジョブ履歴に、更新されたジョブとドレイン後の新ジョブがそれぞれ残る。

### 証拠

- docs/evidence/ac6-update-job.txt、ac6-drain-restart.txt、ac6-verify.md

## ac7 検出の一致

- [ ] D10 のマイクロバースト検出が、注入した区間と一致する。D25 の異常検知もその区間を拾う。

- 関係する要件: G6(burst)、G7(`s1_bursts.jsonl`)、D10、D25
- 関門: 3

### 検証手順

```bash
gen truth --seed 7 --scenario burst --out truth/
verify --truth truth/ --kind bursts --bq <DATA_LAKE>.staging.s1_microbursts
bq query --use_legacy_sql=false '
  SELECT * FROM ML.DETECT_ANOMALIES(MODEL `<DATA_LAKE>.mart.congestion_arima`,
    STRUCT(0.99 AS anomaly_prob_threshold), TABLE `<DATA_LAKE>.mart.congestion_ts`)
  WHERE is_anomaly'
```

### 期待結果

- D10 の検出区間が注入区間と一致する(開始・終了の許容誤差は ADR 0010 で決めた値。既定はウィンドウ1つ分)。
- D25 の異常点が、注入したすべてのバースト区間に1点以上含まれる。

### 証拠

- docs/evidence/ac7-verify-bursts.md、ac7-bqml-anomalies.txt

## ac8 CDC

- [ ] Cloud SQL の行を更新、削除すると BigQuery に反映される。その後のストリーム結合(D11)の結果も変わる。

- 関係する要件: N8、D4、D11、G4
- 関門: 2(反映)、3(結合の変化)

### 検証手順

```bash
# Cloud SQL 側(限定公開IP、IAM 認証)
psql "host=<private-ip> dbname=ledger user=sa-ledger@<PLATFORM>.iam sslmode=require" \
  -c "UPDATE jobs SET tenant_id='tenant-b' WHERE job_id='job-001';" \
  -c "DELETE FROM jobs WHERE job_id='job-002';"
# BigQuery 側
bq query --use_legacy_sql=false 'SELECT job_id, tenant_id FROM `<DATA_LAKE>.raw.ledger_jobs` WHERE job_id IN ("job-001","job-002")'
# 結合結果の変化
bq query --use_legacy_sql=false 'SELECT tenant_id, COUNT(*) FROM `<DATA_LAKE>.staging.s1_flow_enriched`
  WHERE job_id="job-001" AND window_start > TIMESTAMP("<更新時刻>") GROUP BY 1'
```

### 期待結果

- 鮮度の設定(D4 で決めた値)以内に、job-001 が tenant-b に変わり、job-002 が消える。
- 更新時刻以降の S1 の結合結果で、job-001 のテナントが tenant-b になる。

### 証拠

- docs/evidence/ac8-sql-change.txt、ac8-bq-reflected.txt、ac8-join-changed.txt

## ac9 エンジン間の相互運用

- [ ] 同じ Iceberg テーブルを、Spark から BigQuery へ、BigQuery から Spark へ、両方向で読み書きできる。

- 関係する要件: D14、D15、D16
- 関門: 3

### 検証手順

```bash
# Spark が書いたテーブルを BigQuery で読む
gcloud dataproc batches submit pyspark pipelines/spark/write_iceberg.py --region=asia-northeast1 --subnet=... ...
bq query --use_legacy_sql=false 'SELECT COUNT(*) FROM `<DATA_LAKE>.lakehouse.s1_flow_history`'
# BigQuery が書いたテーブルを Spark で読む
bq query --use_legacy_sql=false 'INSERT INTO `<DATA_LAKE>.lakehouse.s1_flow_bq_written` SELECT ...'
gcloud dataproc batches submit pyspark pipelines/spark/read_iceberg.py --region=asia-northeast1 ...
```

### 期待結果

- 両方向で件数が一致し、Spark 側と BigQuery 側のスナップショット ID が同じカタログで確認できる。

### 証拠

- docs/evidence/ac9-spark-to-bq.txt、ac9-bq-to-spark.txt

## ac10 スキーマ進化

- [ ] X6 の列追加が、ジョブを止めずに mart まで届く。

- 関係する要件: X6、G8、D1、D7、D13、D19
- 関門: 4

### 検証手順

1. 生成器を v1 で流し始め、`--switch-at` で v2 に切り替える。
2. X6 で設計した順序(Pub/Sub スキーマの版追加 → BigQuery 列追加 → Beam の互換更新 → Dataform → Iceberg)で変更する。
3. 途中で Dataflow ジョブが停止していないことを確認する。
   ```bash
   gcloud dataflow jobs list --region=asia-northeast1 --status=active
   gcloud pubsub schemas list-revisions s1-flow --project=<DATA_PROC>
   bq query --use_legacy_sql=false 'SELECT COUNTIF(pfc_pause_count IS NOT NULL) FROM `<DATA_LAKE>.mart.mart_job_congestion`'
   ```
4. 切り替えの前後を含む区間で `verify` を実行する。

### 期待結果

- ジョブ ID が変わらない(互換更新)か、ドレイン後再起動でも欠損がない。
- mart に新しい列の値が入り、`verify` が差分0件。

### 証拠

- docs/evidence/ac10-schema-revisions.txt、ac10-job-continuity.txt、ac10-mart-new-column.txt

## ac11 テナント分離と列の保護

- [ ] テナントAの利用者には、テナントBの行が1行も返らない。権限のない利用者には、IPアドレス列がマスクされて返る。

- 関係する要件: D27、D28、PR1-R5
- 関門: 3

### 検証手順

```bash
# テナントA利用者として(権限借用か、そのユーザーでログイン)
bq query --use_legacy_sql=false 'SELECT tenant_id, COUNT(*) FROM `<DATA_LAKE>.mart.mart_ttft_quality` GROUP BY 1'
# 権限なし利用者として
bq query --use_legacy_sql=false 'SELECT src_ip, dst_ip FROM `<DATA_LAKE>.staging.s1_flow_enriched` LIMIT 5'
```

### 期待結果

- テナントA利用者の結果は `tenant_id = tenant-a` の1行だけ。
- 権限なし利用者の `src_ip`、`dst_ip` はハッシュ値で返る。Fine-Grained Reader を持つ利用者には実値が返る。

### 証拠

- docs/evidence/ac11-tenant-a.txt、ac11-masked.txt、ac11-unmasked-authorized.txt

## ac12 持ち出しの拒否

- [ ] 境界内のテーブルを境界外のバケットへ書き出す操作が拒否され、監査ログに違反が残る。external から読めるのは BigQuery Sharing 経由の共有だけである。

- 関係する要件: N11、D26
- 関門: 3(強制モード)

### 検証手順

```bash
bq extract <DATA_LAKE>:mart.mart_ttft_quality gs://<EXTERNAL>-sink/out.csv
gcloud logging read 'protoPayload.metadata.@type="type.googleapis.com/google.cloud.audit.VpcServiceControlAuditMetadata"' \
  --project=<DATA_LAKE> --freshness=1h --limit=5
# external のプロジェクトから直接読む(拒否されるべき)
bq query --project_id=<EXTERNAL> --use_legacy_sql=false 'SELECT 1 FROM `<DATA_LAKE>.mart.mart_ttft_quality` LIMIT 1'
# Sharing のリンク済みデータセットを読む(通るべき)
bq query --project_id=<EXTERNAL> --use_legacy_sql=false 'SELECT COUNT(*) FROM `<EXTERNAL>.shared_mart.mart_ttft_quality`'
```

### 期待結果

- 書き出しが `VPC_SERVICE_CONTROLS` 違反で拒否され、監査ログに `RESOURCES_NOT_IN_SAME_SERVICE_PERIMETER` などの違反理由が残る。
- external から元テーブルの直接読み取りは拒否、Sharing 経由は成功する。
- 境界は強制モード(ドライランではない)。

### 証拠

- docs/evidence/ac12-extract-denied.txt、ac12-audit-violation.txt、ac12-direct-denied.txt、ac12-sharing-ok.txt、ac12-perimeter-enforced.txt

## ac13 利用者の経路

- [ ] external の利用者 VPC から、PSC エンドポイント経由で配信APIを呼べる。VPC ピアリングは1本も存在しない。

- 関係する要件: N7、D23、P8
- 関門: 3

### 検証手順

```bash
# external 利用者VPC内のVMから
curl -s http://<psc-endpoint-ip>/v1/tenants/tenant-a/flows/recent?minutes=5
# ピアリングの確認
for p in <NET_HOST> <PLATFORM> <DATA_PROC> <DATA_LAKE> <EXTERNAL> <DEVTOOLS> <SEED>; do
  gcloud compute networks peerings list --project=$p; done
```

### 期待結果

- 配信APIが Bigtable の直近フローを返す。
- ピアリングの一覧がすべて空(サービスネットワーキングのピアリングを使う構成にしていないこと。Cloud SQL を PSC で構成した場合)。

### 注意点

Cloud SQL の限定公開IPを「プライベートサービスアクセス」で作るとサービスネットワーキングのピアリングができる。「ピアリングは1本も存在しない」を満たすため、Cloud SQL は PSC 有効のインスタンスにする(N8 と合わせて判断する)。

### 証拠

- docs/evidence/ac13-psc-call.txt、ac13-no-peering.txt

## ac14 品質と来歴

- [ ] 不正レコードを注入した日の DAG が品質スキャンで止まり、mart が更新されない。Knowledge Catalog で、S1 から mart までのリネージが1本につながって見える。

- 関係する要件: G6(invalid)、D22、D29、D30
- 関門: 3

### 検証手順

1. `--scenario invalid-heavy`(不正率をしきい値超えに設定)で S5 相当のバッチと S1 を流す。
2. DAG を実行する(`enable_airflow=true` の日に行う)。
   ```bash
   gcloud composer environments run <ENV> --location=asia-northeast1 dags trigger -- daily_pipeline
   gcloud composer environments run <ENV> --location=asia-northeast1 tasks states-for-dag-run -- daily_pipeline <RUN_ID>
   ```
3. mart の最終更新時刻が変わっていないことを確認する。
   ```bash
   bq show --format=prettyjson <DATA_LAKE>:mart.mart_job_congestion | jq .lastModifiedTime
   ```
4. Knowledge Catalog のリネージ画面で、Pub/Sub トピック → raw → staging → mart がつながっていることを記録する。

### 期待結果

- 品質スキャンのタスクが失敗し、Dataform 実行と完了通知のタスクが `upstream_failed` になる。
- mart の最終更新時刻が DAG 実行前と同じ。
- リネージが1本につながって見える。

### 証拠

- docs/evidence/ac14-dag-states.txt、ac14-mart-not-updated.txt、ac14-dq-scan-result.txt、ac14-lineage.png

## ac15 説明

- [ ] 各部の「記録する設計判断」のすべてに、代替案と不採用の理由が書いてある。

- 関係する要件: 第1部〜第3部の設計判断(14件)、X1〜X10 の結果(10件)、DL2
- 関門: 5

### 検証手順

```bash
ls docs/adr/01*.md docs/adr/02*.md docs/adr/03*.md docs/adr/04*.md | wc -l   # 24 以上
grep -L '## 捨てた案とその理由' docs/adr/0[1-4]*.md                         # 空であること
```

### 期待結果

- 第1部3件、第2部4件、第3部7件、第4部10件の合計24件がそろい、すべてに「選択肢」「捨てた案とその理由」がある。

### 証拠

- docs/evidence/ac15-adr-list.txt

## 関門5の完了定義

- [ ] ac1〜ac15 のすべてにチェックが入り、docs/evidence/README.md からリンクされている。
