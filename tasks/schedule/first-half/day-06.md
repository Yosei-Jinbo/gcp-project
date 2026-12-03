# Day 06 — 擬似オンプレと HA VPN、暗号鍵

- 目安日: 2026-12-11(金) / 第2週 / 約5h
- 系統: B(第2部)・A(第1部)
- 次の関門: 関門2(2026-12-23)まで今日を含めて9作業日

## 今日のゴール

external の擬似オンプレ VPC と net-host の VPC が、99.99% 構成の HA VPN と BGP でつながる。seed に Cloud KMS の鍵があり、Cloud Storage と BigQuery が CMEK で暗号化されている。

## 作業

### 系統B: N3 擬似オンプレ接続(参照: ../../part2-network/02-hybrid-vpn-dns.md)
- [ ] N3-R* external に擬似オンプレ VPC とサブネット(docs/ip-plan.md の範囲)を作る
- [ ] 両側に HA VPN ゲートウェイと Cloud Router を作り、トンネル4本(各インターフェースに2本)と BGP セッションを張る。ASN を決めて ip-plan に追記する
- [ ] カスタムルート広告で、net-host 側からは必要なサブネットだけを、擬似オンプレ側からはオンプレ範囲だけを広告する
- [ ] 擬似オンプレに外部IPなしの VM を1台置き、net-host 側の VM へ内部IPで ping が通ることを確かめる

### 系統A: P6 暗号鍵(参照: ../../part1-platform/04-kms-cmek.md)
- [ ] P6-R* seed にキーリング(asia-northeast1)と、用途別の鍵(storage、bigquery、pubsub、dataflow、bigtable)を作る。ローテーション周期を決めて設定する
- [ ] 各サービスのサービスエージェントに、対応する鍵の暗号化・復号ロールを鍵単位で与える
- [ ] data-lake のバケットと BigQuery データセットの既定の鍵を CMEK にする。Pub/Sub トピックにも鍵を指定する

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| infra/network/vpn.tf | HA VPN、Cloud Router、BGP |
| external の擬似オンプレ VPC と VM | 外部IPなし |
| infra/bootstrap/kms.tf | キーリングと鍵 |
| data 層の CMEK 設定 | GCS、BigQuery、Pub/Sub |

## 完了条件

- [ ] `gcloud compute routers get-status` で BGP セッションが4本とも Established、学習経路が想定どおり
- [ ] `gcloud compute vpn-tunnels list` で4本とも ESTABLISHED
- [ ] `bq show --format=prettyjson <dataset>` に defaultEncryptionConfiguration が出る

## 終了時の片付け

- HA VPN のトンネルとゲートウェイ、擬似オンプレ VM を Terraform で破棄する(network 層の vpn を変数で無効化できるようにしておく)
- KMS の鍵は残す(破棄すると予約期間に入るため)

## 詰まったとき

- BGP が張れないときは、系統A の CMEK を先に仕上げ、VPN は Day 07 の冒頭でやり直す
