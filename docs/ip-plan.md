# IP 計画(N1)

全 VPC のアドレス範囲をここで決める. Terraform はこの値を `infra/network/locals.tf` に写して使い, サブネットや経路広告の範囲をコードに直書きしない(N1-R10). 範囲を変えるときは, 先にこの文書を直してコミットする.

- 初版: 2026-12-05
- 対象: vpc-host(net-host), vpc-onprem / vpc-consumer(external), vpc-devtools(devtools)

## 1. 大きな分け方(N1-R9)

RFC1918 の3つの範囲を, 役割ごとに丸ごと分ける.

| 範囲 | 役割 | 理由 |
|---|---|---|
| 10.0.0.0/8 | GCP(vpc-host, vpc-devtools) | 一番広い範囲を, サブネットと GKE の Pod / Service を最も多く使う GCP に割り当てる |
| 192.168.0.0/16 | 擬似オンプレ(vpc-onprem) | 実際の社内ネットワークでよく使われる範囲. HA VPN でつなぐので, GCP 側と絶対に重ねない |
| 172.16.0.0/12 | 外部利用者(vpc-consumer) | PSC で配信 API を使う相手. 相手のネットワークとは経路を交換しないが, 見分けやすいように分ける |

- 3つが重ならないので, VPN でつないだときの経路の衝突と, ログを読むときの取り違えがない.
- 意図的に重ねる確認(N15, 発展)は, 必須の段階では行わない. 行うときは「4. 予約と拡張」の範囲を使い, この文書に追記する.

### 10.0.0.0/8 の中の割り当て

```
10.0.0.0/8
├ 10.10.0.0/16   vpc-host 東京のプライマリ
├ 10.11.0.0/16   vpc-host 大阪のプライマリ
├ 10.12.0.0/14   vpc-host 予約(将来のリージョンや用途)
├ 10.20.0.0/16   vpc-host GKE の Pod(東京). 今は先頭の /18 だけ使う
├ 10.30.0.0/16   vpc-host GKE の Service(東京). 今は先頭の /20 だけ使う
├ 10.40.0.0/16   vpc-devtools ノード
├ 10.41.0.0/16   vpc-devtools Pod. 今は先頭の /18 だけ使う
├ 10.42.0.0/16   vpc-devtools Service. 今は先頭の /20 だけ使う
└ 10.255.255.0/24 特別な IP(Google API 向け PSC エンドポイント)
```

- 用途ごとに /16 単位の箱を先に決め, 中は必要な分だけ使う. 後から足すときは, 同じ箱の続きを使う.
- 2番目のオクテットで用途が分かる(10.10 = 東京, 10.20 = Pod など). ログやファイアウォールのルールを読むときに迷わない.

## 2. 計画表

`使える数` は GCP がサブネットごとに予約する4つを引いた値. 共有先は Shared VPC で `roles/compute.networkUser` を与える相手(N2-R2, Day 04).

### vpc-host(net-host, Shared VPC ホスト)

| 名前 | VPC | プロジェクト | リージョン | 種別 | CIDR | 使える数 | 使うもの | 共有先 | BGP 広告 | 備考 |
|---|---|---|---|---|---|---|---|---|---|---|
| snet-tyo-gke | vpc-host | net-host | asia-northeast1 | プライマリ | 10.10.0.0/22 | 1,020 | GKE ノード, 内部パススルー LB | platform の GKE サービスエージェント, Google API サービスエージェント | しない | Day 02 で最初に作る |
| snet-tyo-gke / pods | vpc-host | net-host | asia-northeast1 | セカンダリ(Pod) | 10.20.0.0/18 | 64ノード × 110 Pod | GKE Pod | (サブネットと同じ) | しない | 計算は「3. 大きさの決め方」. 足りなければ 10.20.64.0/18 を追加の Pod 範囲にする |
| snet-tyo-gke / services | vpc-host | net-host | asia-northeast1 | セカンダリ(Service) | 10.30.0.0/20 | 4,096 | GKE Service(ClusterIP) | (サブネットと同じ) | しない | |
| snet-tyo-dataflow | vpc-host | net-host | asia-northeast1 | プライマリ | 10.10.4.0/22 | 1,020 | Dataflow ワーカー | data-proc の Dataflow サービスエージェント, ワーカー SA | しない | |
| snet-tyo-general | vpc-host | net-host | asia-northeast1 | プライマリ | 10.10.8.0/24 | 252 | DNS の受信転送先, Datastream 用プロキシ VM, 検証用 VM, Cloud SQL の PSC エンドポイント(10.10.8.50) | 用途ごとの SA だけ | する | 擬似オンプレから DNS の受信転送先に届くように広告する(N5) |
| snet-tyo-proxy | vpc-host | net-host | asia-northeast1 | プロキシ専用 | 10.10.16.0/23 | 508 | 内部アプリケーション LB(Gateway API) | なし | しない | `purpose = REGIONAL_MANAGED_PROXY`. 推奨サイズの /23 |
| snet-tyo-psc-nat | vpc-host | net-host | asia-northeast1 | PSC NAT | 10.10.20.0/24 | 252 | 配信 API のサービスアタッチメント(N7) | なし | しない | `purpose = PRIVATE_SERVICE_CONNECT` |
| snet-tyo-netattach | vpc-host | net-host | asia-northeast1 | プライマリ | 10.10.21.0/28 | 12 | PSC インターフェースのネットワークアタッチメント | なし | しない | N8 で PSC インターフェースを選んだときだけ作る |
| gke-control-plane | vpc-host | net-host | asia-northeast1 | 予約 | 10.10.24.0/28 | 12 | GKE コントロールプレーン | なし | しない | P7 で DNS エンドポイントを使うなら不要. 必要になったときのために取っておく |
| snet-tyo-reserve | vpc-host | net-host | asia-northeast1 | 予約 | 10.10.28.0/22 | — | 東京の追加サブネット | — | — | Composer, Cloud Workstations(E17)などで要るときに使う |
| psc-googleapis | vpc-host | net-host | global | PSC エンドポイント | 10.255.255.10/32 | 1 | Google API 向けの PSC エンドポイント(N6) | なし | N6 の判断による | どのサブネットにも含まれない値にする(N1-R7) |
| snet-osk-general | vpc-host | net-host | asia-northeast2 | プライマリ | 10.11.0.0/22 | 1,020 | 副系の VM(D34) | 用途ごとの SA だけ | しない | |
| snet-osk-dataflow | vpc-host | net-host | asia-northeast2 | プライマリ | 10.11.4.0/22 | 1,020 | 副系の Dataflow | data-proc の Dataflow サービスエージェント, ワーカー SA | しない | |
| snet-osk-proxy | vpc-host | net-host | asia-northeast2 | プロキシ専用 | 10.11.16.0/23 | 508 | 副系の内部 LB | なし | しない | |
| host-reserve | vpc-host | net-host | — | 予約 | 10.12.0.0/14 | — | 将来の拡張 | — | — | 今は使わない |

### vpc-onprem / vpc-consumer(external, 独自 VPC)

| 名前 | VPC | プロジェクト | リージョン | 種別 | CIDR | 使える数 | 使うもの | 共有先 | BGP 広告 | 備考 |
|---|---|---|---|---|---|---|---|---|---|---|
| snet-onprem-tyo | vpc-onprem | external | asia-northeast1 | プライマリ | 192.168.1.0/24 | 252 | 擬似オンプレ VM, CoreDNS(192.168.1.10) | — | する(集約範囲として) | 限定公開の Google アクセスは無効(N2-R8) |
| onprem-aggregate | vpc-onprem | external | — | 予約 | 192.168.0.0/20 | — | 擬似オンプレ側が広告する集約範囲 | — | する | snet-onprem-tyo はこの中に置く(意図的な内包) |
| snet-consumer-tyo | vpc-consumer | external | asia-northeast1 | プライマリ | 172.20.0.0/24 | 252 | 外部利用者 VM, PSC エンドポイント(172.20.0.100) | — | しない | vpc-host とは経路を交換しない |

### vpc-devtools(devtools, 独自 VPC, 後半)

| 名前 | VPC | プロジェクト | リージョン | 種別 | CIDR | 使える数 | 使うもの | 共有先 | BGP 広告 | 備考 |
|---|---|---|---|---|---|---|---|---|---|---|
| snet-dev-tyo-gke | vpc-devtools | devtools | asia-northeast1 | プライマリ | 10.40.0.0/22 | 1,020 | エージェント用 GKE のノード | — | しない | 後半(第5部)で作る. 今は予約 |
| snet-dev-tyo-gke / pods | vpc-devtools | devtools | asia-northeast1 | セカンダリ(Pod) | 10.41.0.0/18 | 64ノード × 110 Pod | エージェントの Pod | — | しない | |
| snet-dev-tyo-gke / services | vpc-devtools | devtools | asia-northeast1 | セカンダリ(Service) | 10.42.0.0/20 | 4,096 | エージェントの Service | — | しない | |

- vpc-devtools はデータ基盤のネットワークとつながない(E14). それでも範囲を重ねないのは, 後から接続の方式を変えたくなったときに作り直さずに済むようにするため.

### GCP の外の範囲と特別な範囲

| 名前 | VPC | プロジェクト | リージョン | 種別 | CIDR | 使える数 | 使うもの | 共有先 | BGP 広告 | 備考 |
|---|---|---|---|---|---|---|---|---|---|---|
| restricted-vip | — | — | global | VIP | 199.36.153.4/30 | 4 | restricted.googleapis.com | — | する | 擬似オンプレから境界内の API に届く入口(N4) |
| private-vip | — | — | global | VIP | 199.36.153.8/30 | 4 | private.googleapis.com | — | しない | 比較のために載せる. 使わない |
| dns-forwarding-source | — | — | global | Google 予約 | 35.199.192.0/19 | — | Cloud DNS の転送クエリの送信元 | — | する | 擬似オンプレへ広告し, CoreDNS の応答が戻るようにする(N5) |
| bgp-tunnel0 | — | — | asia-northeast1 | BGP リンク | 169.254.0.0/30 | 2 | HA VPN トンネル0 | — | — | |
| bgp-tunnel1 | — | — | asia-northeast1 | BGP リンク | 169.254.0.4/30 | 2 | HA VPN トンネル1 | — | — | |

- ASN: net-host 側の Cloud Router は 64512, 擬似オンプレ側の Cloud Router は 64513(どちらもプライベート ASN).

## 3. 大きさの決め方

| 範囲 | 決め方 | 結果 |
|---|---|---|
| GKE の Pod(N1-R3) | ノード数の上限 × 1ノードあたりの Pod の範囲. 1ノードは最大 110 Pod で /24(256個)を使う. ノード数の上限は 64(費用を考えると十分に多い)とし, 64 × 256 = 16,384 個 = /18 | 10.20.0.0/18. 足りなくなったら, GKE の「追加の Pod 範囲」で 10.20.64.0/18 を足す. クラスタを作り直さずに増やせる |
| GKE の Service(N1-R4) | 配信 API, 推論サーバ, 再処理ワーカー, システム用で約 50. PR ごとの検証環境(E3)が同時に 20 個 × 約 10 で約 200. 合わせて約 250 | /20(4,096)にする. 必要量より十分に大きく, 作り直しを避けられる |
| GKE ノード | ノード 64 台と, 内部パススルー LB の IP | /22(1,020) |
| Dataflow(N1-R5) | 自動スケールの上限(X2 で決める. 目安は 20)に, 東京と大阪で同時に動くジョブと作り直し中の余裕を足す | /22(1,020). 上限を大きくしても足りる |
| プロキシ専用(N1-R6) | 内部アプリケーション LB の推奨は /23 以上 | 東京と大阪に /23 を1つずつ |
| PSC(N1-R7) | サービスアタッチメントの NAT と, Google API 向けのエンドポイントを別にする | NAT は 10.10.20.0/24. エンドポイントは, どのサブネットにも含まれない 10.255.255.10 |

## 4. 予約と拡張

- サブネットのプライマリ範囲は, 後から広げられる(縮められない). 広げる先に空きが要るので, 各サブネットの後ろに空きを残している.
- GKE の Pod 範囲は, 追加の Pod 範囲で増やせる. そのため, 最初から大きく取らずに /16 の箱の先頭だけを使う.
- 載せないもの: プライベートサービスアクセス(PSA)用の範囲と, Datastream のピアリング型プライベート接続の /29. どちらも VPC ピアリングを作るので, 合格条件 ac13「VPC ピアリングは1本もない」に反する.

## 5. 名前の付け方

- サブネットは `snet-<リージョン略>-<用途>` にする(tyo = 東京, osk = 大阪). 第2部の要件(N2, N9 など)がこの名前で書かれているため.
- `03-global-rules` の R8 には `sn-<用途>-<リージョン略>`(例: `sn-gke-an1`)とあるが, 第2部と合わせるほうを優先する.

## 6. 重なりの確認

- 意図して内側に置くもの: snet-tyo-general の中の Cloud SQL の PSC エンドポイント(10.10.8.50), onprem-aggregate の中の snet-onprem-tyo. これ以外は重ならない.
- 確認は `tools/` のスクリプトで機械的に行い, 出力を `docs/evidence/N1-ip-plan-overlap-check.txt` に残す.

## 変更履歴

| 日付 | 内容 |
|---|---|
| 2026-12-05 | 初版 |
