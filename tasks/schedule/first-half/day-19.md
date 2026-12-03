# Day 19 — 配信API、Gateway、NetworkPolicy、PSC での公開

- 目安日: 2026-12-29(火) / 第4週 / 約5h
- 系統: A(第1部)・C(第3部)・B(第2部)
- 次の関門: 関門3(2027-01-06)まで今日を含めて7作業日

## 今日のゴール

GKE 上の配信APIが Bigtable の最新状態と BigQuery の集計を返し、Gateway API の内部アプリケーションロードバランサに載る。名前空間をまたぐ通信は既定で拒否される。external の利用者 VPC から PSC エンドポイント経由で配信APIを呼べる。

## 作業

### 準備
- [ ] GKE のノードを戻し、Bigtable を apply で作り直して生成器で入れ直す

### 系統C: D23 配信API(参照: ../../part3-data/05-serving-consumption.md)
- [ ] D23-R* Go などで配信API を書く。Bigtable から直近のフロー状態、BigQuery から集計を返す。認証は Workload Identity 連携

### 系統A: P8 GKE 上のワークロード(参照: ../../part1-platform/05-gke-cluster-workloads.md)
- [ ] P8-R* 配信API を Gateway API(gke-l7-rilb)で内部アプリケーションロードバランサに載せる。プロキシ専用サブネットを使う
- [ ] 不正レコードの再処理ワーカー(デッドレターのサブスクリプションを読む)を Deployment で動かす
- [ ] 名前空間ごとに既定拒否の NetworkPolicy を置き、必要な通信だけを許可する

### 系統B: N7 PSC(公開サービス)(参照: ../../part2-network/03-private-service-connect.md)
- [ ] N7-R* 内部ロードバランサの転送ルールをサービスアタッチメントとして公開し、PSC NAT 用のサブネットを割り当てる。接続を external のプロジェクトだけに許可する
- [ ] external の利用者 VPC に PSC エンドポイントを作り、利用者 VM から配信API を呼ぶ

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| serving-api のコード | Bigtable と BigQuery を読む API |
| k8s/serving-api/ | Deployment、Gateway、HTTPRoute、NetworkPolicy |
| k8s/reprocess-worker/ | 再処理ワーカー |
| infra/network/psc-service.tf | サービスアタッチメント、利用者側エンドポイント |

## 完了条件

- [ ] 利用者 VM から `curl http://<PSC エンドポイント>/...` が成功する
- [ ] `gcloud compute networks peerings list` が全プロジェクトで空である
- [ ] 別の名前空間の Pod から配信API への通信が拒否される

## 終了時の片付け

- PSC エンドポイント、内部ロードバランサ、Bigtable を破棄し、GKE のノードを0台にする

## 詰まったとき

- Gateway の作成で止まったら、系統B の N11(Day 20 の VPC Service Controls のドライラン)の Terraform を先に書く
