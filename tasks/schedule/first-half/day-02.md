# Day 02 — 7プロジェクトと Shared VPC の最小構成

- 目安日: 2026-12-05(土) / 第1週 / 約5h
- 系統: A(第1部)・B(第2部)
- 次の関門: 関門1(2026-12-09)まで今日を含めて4作業日

## 今日のゴール

自作モジュールで7プロジェクトがそろい、net-host をホストにした Shared VPC に東京のサブネットが1本ある。IP 計画の文書の初版がある。

## 作業

### 系統A: P1 組織とフォルダ(参照: ../../part1-platform/01-org-folders-projects.md)
- [ ] P1-R* プロジェクト作成の自作モジュール infra/modules/project/ を書く(プロジェクトID、フォルダ、課金、有効化する API、ラベル、デフォルトネットワークを作らない設定を入力にする)
- [ ] seed 以外の6プロジェクト(net-host、platform、data-proc、data-lake、devtools、external)をモジュール1つで作る
- [ ] Day 01 で決めた BigQuery の走査上限を data-proc、data-lake にも入れる

### 系統B: N1 アドレス設計(参照: ../../part2-network/01-address-plan-shared-vpc.md)
- [ ] N1-R* 東京、大阪のサブネット、GKE の Pod 用と Service 用のセカンダリ範囲、プロキシ専用サブネット、PSC 用サブネット、擬似オンプレ側(external)、外部利用者 VPC の範囲を表にした docs/ip-plan.md を書く。重なりがないことを表で示す
- [ ] 後半のエージェント用 GKE(devtools)の範囲も予約しておく

### 系統B: N2 Shared VPC(最小)(参照: ../../part2-network/01-address-plan-shared-vpc.md)
- [ ] N2-R* infra/network/ 層を作り、net-host に VPC(カスタムモード)と東京のサブネットを1本作る。限定公開の Google アクセスを有効にする
- [ ] net-host を Shared VPC ホストにし、platform と data-proc をサービスプロジェクトとして関連付ける
- [ ] 状態は network のプレフィックスに置き、サブネットの ID を出力値にする(P2 の層間受け渡しの最初の例)

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| infra/modules/project/ | プロジェクト作成モジュール |
| 6プロジェクト | net-host、platform、data-proc、data-lake、devtools、external |
| docs/ip-plan.md | IP 計画の初版 |
| infra/network/ | VPC、東京サブネット、Shared VPC の関連付け |

## 完了条件

- [ ] `gcloud projects list --filter="parent.type=folder"` で7プロジェクトがそれぞれ正しいフォルダに出る
- [ ] `gcloud compute shared-vpc associated-projects list <net-host>` に platform と data-proc が出る
- [ ] どのプロジェクトにも `default` ネットワークがない

## 終了時の片付け

- VPC とサブネットは課金されないので残す。NAT や VPN はまだ作らない

## 詰まったとき

- API 有効化の待ちやプロジェクト上限で止まったら、系統C の生成器(Day 03 の作業)を先に進める
