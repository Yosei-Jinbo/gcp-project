# Day 18 — Dataform の3層変換と3つのマート

- 目安日: 2026-12-28(月) / 第4週 / 約5h
- 系統: C(第3部)
- 次の関門: 関門3(2027-01-06)まで今日を含めて8作業日

## 今日のゴール

Dataform が raw から staging、mart へ増分で変換し、アサーションで検査する。マート (a)(b)(c) ができている。

## 作業

### 系統C: D19 Dataform(参照: ../../part3-data/04-transform-orchestration.md)
- [ ] D19-R* dataform/ にリポジトリ構成(definitions/sources、staging、mart、includes)を作り、Dataform のリポジトリを Terraform で作って GitHub とつなぐ(鍵なしで接続できる方式を調べる)
- [ ] raw のソース宣言、staging の増分テーブル、アサーション(一意性、非 NULL、行の条件)を書く
- [ ] 開発用と本番用のリリース構成を分け、出力先のデータセットを変える

### 系統C: D20 マート(参照: ../../part3-data/04-transform-orchestration.md)
- [ ] D20-R* (a) テナント別・モデル別の初回トークンまでの時間の分位点
- [ ] (b) ジョブ別の輻輳指標とマイクロバースト回数
- [ ] (c) 推論の遅延とネットワーク輻輳の突き合わせ(S1、S2、S3 の結合)

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| dataform/ | ソース宣言、staging、mart、アサーション |
| infra/data/dataform.tf | リポジトリ、リリース構成、ワークフロー構成 |
| mart_a、mart_b、mart_c | mart データセットのテーブル |

## 完了条件

- [ ] `dataform compile` が通り、開発用の構成で実行すると3つのマートができる
- [ ] 2回目の実行で増分だけが処理される(ジョブ履歴の処理バイト数で確認)
- [ ] アサーションをわざと破るデータで実行が失敗する

## 終了時の片付け

- Dataform 自体は実行時だけ課金される。Dataflow や Bigtable を立てた場合は破棄する

## 詰まったとき

- GitHub 連携で止まったら、系統A の P8(配信API、Day 19 の作業)のマニフェストを先に書く
