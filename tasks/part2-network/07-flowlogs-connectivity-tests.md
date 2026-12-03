# 第2部 ネットワーク / フローログと経路の証明

> 出典: gcp-project-all.md 第2部「必須要件」N12、N13

## このセクションのゴール

全サブネットの VPC Flow Logs を S4 として分析基盤に流し、ネットワークの挙動を自分の BigQuery で分析できるようにする。あわせて、閉域の主要経路(N3、N4、N7、N8)を Network Intelligence Center の接続テストで確かめ、その結果を証拠として残す。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| N12 | フローログ | 必須 | 1.5h | 2(2026-12-23) | N2、D5 |
| N13 | 経路の証明 | 必須 | 2h | 3(2027-01-06) | N3、N4、N7、N8 |

## 前提

- D5 の組織レベル集約シンクが BigQuery(data-lake の raw)に向いている。フローログはこのシンクで S4 として運ばれる。
- 課金データの BigQuery エクスポートが初日から有効になっている(00-common/01-prerequisites.md)。フローログの費用を見積もる材料にする。

---

## N12 フローログ

- 区分: 必須
- 想定工数: 1.5h
- 関門: 2(2026-12-23)
- 依存: N2、D5

### 目的

S4 の実データを作る。X7(通信費用と配置)ではリージョン間と VPN 越えの転送量をこのログから出し、N9 / N10 のファイアウォールと NAT のログとあわせて、ネットワークの挙動を SQL で説明できるようにする。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/network/vpc.tf | 各サブネットの `log_config`(N1 の locals に設定値を持たせる) |
| infra/external/vpc.tf | vpc-onprem、vpc-consumer のサブネットの `log_config` |
| docs/network/flowlog-sizing.md | サンプリング率と集約間隔を決めた計算 |
| dataform/definitions/staging/stg_vpc_flows.sqlx(D19 と共通) | フローログを分析しやすい形に整える staging(任意。X7 で使う) |

GCP 上に作るリソース:

| リソース | Terraform リソース名 | 設定 |
| --- | --- | --- |
| サブネットのフローログ | google_compute_subnetwork の `log_config` | `aggregation_interval`、`flow_sampling`、`metadata`(`INCLUDE_ALL_METADATA` / `EXCLUDE_ALL_METADATA` / `CUSTOM_METADATA`)、`filter_expr` |
| (シンク側)集約シンクのフィルタ | google_logging_organization_sink(D5 と共有) | `logName:"compute.googleapis.com%2Fvpc_flows"` を含める |

### 詳細要件

- [ ] N12-R1 vpc-host、vpc-onprem、vpc-consumer の全サブネットでフローログを有効にする。プロキシ専用サブネットと PSC NAT サブネットは対象外になる(ログの対象にできない)ことを確かめて記録する。
- [ ] N12-R2 サンプリング率と集約間隔は、費用から決める。docs/network/flowlog-sizing.md に「想定フロー数 × サンプリング率 × 1件あたりのサイズ × 集約間隔の逆数」から月額を出し、00-common/04-cost-management.md の月額上限の何%に当たるかを書く。たたき台は `flow_sampling = 0.1`、`aggregation_interval = "INTERVAL_1_MIN"`。
- [ ] N12-R3 メタデータは、X7 で必要な項目(送信元 / 宛先の VPC、リージョン、ゾーン、VM 名、GKE の Pod / Service 名)が入るように選ぶ。全部入れるか `CUSTOM_METADATA` で絞るかを決める。
- [ ] N12-R4 `filter_expr` で、明らかに不要なフロー(例: ヘルスチェック範囲からの通信)を除くかを判断する。
- [ ] N12-R5 D5 の集約シンクのフィルタにフローログを含め、BigQuery の raw に入ることを確かめる。シンク側でもさらに間引くかを判断する。
- [ ] N12-R6 VPN 越え(vpc-onprem ⇄ vpc-host)、PSC 経由(vpc-consumer → 配信 API)、Google API 宛て(restricted VIP / PSC エンドポイント)のフローが、ログでどう見えるかを1件ずつ確かめて記録する(X7 の準備)。
- [ ] N12-R7 データ量を抑えるため、課題書の「データ量の考え方」に従い、生成器の流量を毎秒数百件にとどめた状態で見積もる。

### 受け入れ基準

- [ ] `gcloud compute networks subnets list --project=<net-host> --format="table(name,region,logConfig.enable,logConfig.flowSampling,logConfig.aggregationInterval)"` で、対象の全サブネットが `True`。external も同様。
- [ ] BigQuery で次のクエリが直近1時間の行を返す(テーブル名は D5 のシンク設定による)。
  ```sql
  SELECT jsonPayload.connection.src_ip, jsonPayload.connection.dest_ip,
         jsonPayload.src_vpc.vpc_name, jsonPayload.dest_vpc.vpc_name,
         SUM(CAST(jsonPayload.bytes_sent AS INT64)) AS bytes
  FROM `<data-lake>.raw_logs.compute_googleapis_com_vpc_flows_*`
  WHERE timestamp > TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 1 HOUR)
  GROUP BY 1,2,3,4 ORDER BY bytes DESC LIMIT 20;
  ```
- [ ] 擬似オンプレ VM(192.168.1.x)から vpc-host 内(10.10.x.x)へのフローが、上記のクエリで見える。
- [ ] 課金データのエクスポートで、フローログ(Cloud Logging の取り込み)の費用が見積もりと大きくずれていないことを確認する。

### 証拠

- docs/evidence/N12-subnet-flowlogs.txt: 全サブネットの logConfig 一覧
- docs/evidence/N12-flowlog-query.txt: BigQuery のクエリと結果
- docs/evidence/N12-flowlog-sizing.md: 見積もりと実績(docs/network/flowlog-sizing.md へのリンクでもよい)

### 関連する設計判断

- docs/adr/0212-flowlog-sampling.md(任意。サンプリング率と集約間隔の根拠)

### 注意点

- フローログの費用の大半は Cloud Logging の取り込みと BigQuery の保存にかかる。ログバケットの `_Default` シンクにも流れていると二重に課金されるので、`_Default` 側の除外フィルタを検討する。
- 集約シンクから BigQuery に入るテーブルは日付シャーディングか分割テーブルかをシンク設定(`use_partitioned_tables`)で選べる。D17 の物理設計と合わせて分割テーブルにする。

---

## N13 経路の証明

- 区分: 必須
- 想定工数: 2h
- 関門: 3(2027-01-06)
- 依存: N3、N4、N7、N8

### 目的

「閉域で通っている」ことを、実際の通信の成否だけでなく、構成の解析結果として示す。接続テストは経路上のファイアウォール、ルート、VPN、PSC を一つずつ評価して到達可否を出すので、合格条件「閉域の端から端」の「接続テストがその経路を示す」の証拠になる。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| infra/network/connectivity_tests.tf | 接続テストの定義 |
| tools/network/run-connectivity-tests.sh | 全テストを再実行して結果を JSON で保存するスクリプト |
| docs/evidence/N13-*.json | 各テストの結果 |

GCP 上に作るリソース:

| テスト名(例) | 経路 | 送信元 | 宛先 | プロトコル / ポート | Terraform リソース名 |
| --- | --- | --- | --- | --- | --- |
| ct-n3-onprem-to-host | N3 | 擬似オンプレ VM(external) | net-host の検証用 VM(10.10.8.x) | TCP 22 または ICMP | google_network_management_connectivity_test |
| ct-n4-onprem-to-vip | N4 | 擬似オンプレ VM | 199.36.153.4(restricted VIP) | TCP 443 | 同上 |
| ct-n5-gcp-to-onprem-dns | N5(任意) | 35.199.192.0/19 内の IP(または net-host の VM) | CoreDNS(192.168.1.10) | UDP 53 | 同上 |
| ct-n7-consumer-to-psc | N7 | 利用者 VM(vpc-consumer) | 利用者側 PSC エンドポイント(172.20.0.100) | TCP 80 / 443 | 同上 |
| ct-n8-netattach-to-cloudsql | N8 | ネットワークアタッチメントのサブネット内の IP(10.10.21.x) | Cloud SQL 用 PSC エンドポイント(10.10.8.50)またはプロキシ VM | TCP 5432 | 同上 |
| ct-n8-cloudsql-instance | N8(補助) | net-host の検証用 VM | Cloud SQL インスタンス(`cloud_sql_instance` を宛先に指定) | TCP 5432 | 同上 |
| ct-deny-onprem-to-pod | 拒否の確認 | 擬似オンプレ VM | GKE の Pod 範囲の IP | TCP 8080 | 同上 |

### 詳細要件

- [ ] N13-R1 上記の N3、N4、N7、N8 の4経路(と拒否の確認1件以上)の接続テストを Terraform で定義する。テストはリソースを作り直しても再実行できるよう、送信元と宛先は IP 直書きではなくインスタンスやエンドポイントの参照で指定できるものは参照にする。
- [ ] N13-R2 テストが `REACHABLE` になるまで構成を直す。途中で `UNREACHABLE` になった場合、結果の `steps` のどの段(ファイアウォール、ルート、VPN トンネル、PSC)で落ちたかを記録する。
- [ ] N13-R3 tools/network/run-connectivity-tests.sh で、全テストを `rerun` し、結果を `docs/evidence/N13-<テスト名>.json` に保存する。X10(全体の再構築)のあとにも同じスクリプトで再確認する。
- [ ] N13-R4 拒否の確認テスト(擬似オンプレ → Pod 範囲)が `UNREACHABLE` で、理由が「経路がない」(N3 で広告していないため)か「ファイアウォールで拒否」であることを記録する。
- [ ] N13-R5 Google API 宛て(N4)のテストで、接続テストが restricted VIP をどう扱うか(宛先として評価できる範囲)を確かめ、評価しきれない部分は N4 の実通信の証拠で補う。
- [ ] N13-R6 N8 は Datastream 自体を送信元に指定できないので、ネットワークアタッチメントのサブネット内の IP を送信元にしたテストと、実際の `connection-profiles discover` の成功の2つで証明する。

### 受け入れ基準

- [ ] `gcloud network-management connectivity-tests list --project=<net-host> --format="table(name,reachabilityDetails.result)"` で、N3、N4、N7、N8 のテストが `REACHABLE`、拒否の確認テストが `UNREACHABLE`。
- [ ] `gcloud network-management connectivity-tests rerun ct-n3-onprem-to-host --project=<net-host>` のあと、`describe --format=json` の `reachabilityDetails.traces[].steps[]` に VPN トンネル(`vpnTunnel`)の段が含まれる。
- [ ] ct-n7 の `steps` に PSC(`forwardingRule` の PSC 接続)の段が含まれ、VPC ピアリングの段が含まれない。
- [ ] docs/evidence/N13-*.json が全テスト分ある。

### 証拠

- docs/evidence/N13-ct-n3-onprem-to-host.json
- docs/evidence/N13-ct-n4-onprem-to-vip.json
- docs/evidence/N13-ct-n7-consumer-to-psc.json
- docs/evidence/N13-ct-n8-netattach-to-cloudsql.json
- docs/evidence/N13-ct-deny-onprem-to-pod.json
- docs/evidence/N13-summary.txt: `connectivity-tests list` の表

### 関連する設計判断

- なし(各経路の ADR から証拠として参照する)

### 注意点

- 接続テストは構成の解析であり、実際のパケットは送らない(ライブデータプレーン解析が使える経路では補助的に実通信も評価される)。合格条件の証拠には、実通信(curl、publish、discover)と接続テストの両方を残す。
- HA VPN を毎日破棄していると、テストの参照先が消えて `UNREACHABLE` になる。テストの実行は VPN を作った日にまとめて行い、結果を保存してから破棄する。
- 接続テストは1回の実行ごとに課金される。スクリプトで全件を再実行するのは、構成を変えた日と再構築の日に限る。
