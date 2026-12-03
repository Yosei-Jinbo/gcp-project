# Day 10 — 限定公開 GKE クラスタと Kafka

- 目安日: 2026-12-17(木) / 第3週 / 約5h
- 系統: A(第1部)・C(第3部)
- 次の関門: 関門2(2026-12-23)まで今日を含めて5作業日

## 今日のゴール

Shared VPC 上に限定公開の Standard GKE クラスタがあり、DNS エンドポイントからだけ操作できる。Managed Service for Apache Kafka のクラスタに S2 用のトピックがある。

## 作業

### 系統A: P7 GKE クラスタ(参照: ../../part1-platform/05-gke-cluster-workloads.md)
- [ ] P7-R* platform に、net-host の GKE 用サブネットとセカンダリ範囲を使うゾーンクラスタ(Standard)を作る
- [ ] 限定公開ノード、Dataplane V2、Workload Identity 連携、Shielded ノードを有効にする。ノードプールは Spot VM、自動スケールの最小0
- [ ] コントロールプレーンは DNS エンドポイントだけを有効にし、IP エンドポイントを無効にする。CI と自分の ID にだけ到達を許す
- [ ] ノードのサービスアカウントは専用のもの(最小ロール)にする

### 系統C: D3 Kafka(参照: ../../part3-data/01-ingestion.md)
- [ ] D3-R* data-proc に最小構成の Kafka クラスタを作り、Shared VPC のサブネットに接続する
- [ ] S2 のトピックを作る。大口テナントの偏りを踏まえてパーティション数とキー(テナントだけにしない、など)を決め、理由をメモする
- [ ] S2 のスキーマを Avro か Protocol Buffers で定義する(D1)

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| infra/platform/gke.tf | 限定公開 Standard クラスタ、Spot ノードプール |
| infra/data/kafka.tf | Kafka クラスタ、トピック |
| schemas/s2/v1 | S2 のスキーマ |

## 完了条件

- [ ] `gcloud container clusters describe` で privateClusterConfig、datapathProvider=ADVANCED_DATAPATH、workloadPool が設定されている
- [ ] DNS エンドポイント経由で `kubectl get nodes` が通り、IP エンドポイントが無効である
- [ ] Kafka のトピックが作られ、パーティション数が設計どおりである

## 終了時の片付け

- GKE のノードプールを0台にする
- Kafka クラスタを破棄する(トピック定義は Terraform に残る)

## 詰まったとき

- GKE の Shared VPC 権限で止まったら、系統C の S2 生成器(Go などで書く)を手元で先に作る
