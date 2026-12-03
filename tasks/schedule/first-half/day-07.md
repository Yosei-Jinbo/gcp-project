# Day 07 — Google API への閉域到達と双方向の名前解決

- 目安日: 2026-12-12(土) / 第2週 / 約5h
- 系統: B(第2部)・C(第3部)
- 次の関門: 関門2(2026-12-23)まで今日を含めて8作業日

## 今日のゴール

擬似オンプレの VM が restricted.googleapis.com の VIP を通って Pub/Sub に S1 を送れる。擬似オンプレと GCP 側で互いのゾーンの名前を引ける。

## 作業

### 準備
- [ ] network 層を apply して HA VPN を戻す

### 系統B: N4 Google API への閉域到達(参照: ../../part2-network/02-hybrid-vpn-dns.md)
- [ ] N4-R* net-host の Cloud Router から 199.36.153.4/30 をカスタムルート広告する
- [ ] 擬似オンプレ VPC のルートで VIP を VPN 側へ向ける(既定のインターネット経路を使わない)

### 系統B: N5 DNS(参照: ../../part2-network/02-hybrid-vpn-dns.md)
- [ ] N5-R* net-host に googleapis.com の限定公開ゾーンを作り、restricted.googleapis.com と `*.googleapis.com` を VIP に向ける
- [ ] 擬似オンプレに CoreDNS か BIND の VM を立て、オンプレ用ゾーン(例: onprem.internal)を持たせる
- [ ] net-host に受信サーバーポリシーを作り、擬似オンプレの DNS から GCP のゾーンを条件付き転送させる
- [ ] net-host に転送ゾーンを作り、onprem.internal を擬似オンプレの DNS へ転送する

### 系統C: S1 を擬似オンプレから送る(参照: ../../00-common/02-generator.md、../../part3-data/01-ingestion.md)
- [ ] 生成器を擬似オンプレの VM で動かし、VIP 経由で S1 トピックに publish する
- [ ] raw テーブルの件数が送信件数と一致することを Day 05 のスクリプトで確かめる

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| infra/network/dns.tf | 限定公開ゾーン、受信ポリシー、転送ゾーン |
| 擬似オンプレの DNS VM | CoreDNS か BIND の設定ファイルを k8s/ ではなく infra/ 配下で管理 |
| カスタムルート広告(VIP) | net-host の Cloud Router |

## 完了条件

- [ ] 擬似オンプレの VM で `dig pubsub.googleapis.com` が 199.36.153.4〜7 を返す
- [ ] GCP 側の VM で `dig <host>.onprem.internal` が擬似オンプレのアドレスを返す
- [ ] 擬似オンプレの VM に外部IPがなく、NAT もない状態で publish が成功する

## 終了時の片付け

- HA VPN、擬似オンプレの VM と DNS VM を破棄する

## 詰まったとき

- 条件付き転送で止まったら、系統C の生成器の注入機能(Day 08 の作業)に移る
