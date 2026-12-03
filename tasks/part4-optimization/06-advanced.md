# 第4部 統合と最適化 / 発展

> 出典: gcp-project-all.md 第4部「発展」X11

## このセクションのゴール

任意項目。D8 と同じ集計を、Dataflow を使わずに直行経路(D6)の raw テーブルと増分変換だけで実装し、Dataflow 版と結果、費用、鮮度を比べる。第4部の工数25hには含めない。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| X11 | SQL だけの実装 | 発展 | 4h | なし(取り組むなら関門4まで) | D6、D8、D9、D19、X8 |

## 前提

- D6 の BigQuery サブスクリプションで、S1 の生レコードが raw テーブルに入っている。
- D8 の Dataflow 版の集計が正解と一致している。
- X8 で鮮度の測り方が決まっている(同じ測り方で比べる)。

## X11 SQL だけの実装

- 区分: 発展
- 想定工数: 4h
- 関門: なし
- 依存: D6、D8、D9、D19、X8

### 目的

ストリーム処理の主要な要素(イベント時刻のウィンドウ、重複排除、遅延データによる訂正)を、バッチの増分変換で再現するとどうなるかを確かめる。第3部の設計判断「Dataflow、BigQuery サブスクリプション、継続的クエリの使い分け」の根拠を、実装で裏づける。

### 作成するもの

| パス(リポジトリ内) | 内容 |
| --- | --- |
| dataform/definitions/sql_only/stg_s1_dedup.sqlx | イベントIDによる重複排除(増分) |
| dataform/definitions/sql_only/agg_flow_10s.sqlx | 10秒固定ウィンドウのフロー別転送量 |
| dataform/definitions/sql_only/agg_ecn_sliding_1m.sqlx | 1分幅・10秒ずつ滑るウィンドウの ECN マーク率と CNP 率 |
| dataform/definitions/sql_only/agg_flow_session.sqlx | セッションウィンドウ(フローの開始から終了まで) |
| dataform/definitions/sql_only/assertions/*.sqlx | 正解との一致を確かめるアサーション |
| docs/evidence/X11-sql-only-comparison.md | 比較表と考察 |
| docs/adr/0411-x11-sql-only.md | 結果の記録(任意) |

### 詳細要件

- [ ] X11-R1 重複排除: イベントIDで `QUALIFY ROW_NUMBER() OVER (PARTITION BY event_id ORDER BY publish_time) = 1`。増分実行では、対象範囲を「前回の実行時点 − 遅延の上限(10分)」から取り直す(遅延データと重複が前回の範囲にまたがるため)。
- [ ] X11-R2 固定ウィンドウ: `TIMESTAMP_BUCKET(event_time, INTERVAL 10 SECOND)`(または `TIMESTAMP_SECONDS(DIV(UNIX_SECONDS(event_time), 10) * 10)`)でまとめる。
- [ ] X11-R3 滑るウィンドウ: 10秒バケットの集計を作り、`WINDOW` 句の `ROWS BETWEEN 5 PRECEDING AND CURRENT ROW`(バケットの欠けに注意して `RANGE` か生成した時刻系列との結合を使う)で1分幅にする。
- [ ] X11-R4 セッションウィンドウ: フローごとに event_time で並べ、前のレコードとの間隔がギャップを超えたら新セッションとする(`LAG` と累積和でセッションIDを振る)。ギャップの値は D8 と同じにする。
- [ ] X11-R5 遅延データによる訂正: 増分の再計算範囲を遅延の上限ぶん遡り、`MERGE` で上書きする。Dataflow 版の遅延トリガーによる訂正と、最終結果が一致することを確かめる。
- [ ] X11-R6 実行間隔を2通り(例: 15分ごとと1時間ごと)で動かし、鮮度と費用を比べる。
- [ ] X11-R7 Dataflow 版と次の3点で比べる: 結果(正解との一致、確定前の暫定値の扱い)、費用(Dataform のクエリ費用 + BigQuery サブスクリプションの費用 vs Dataflow の費用)、鮮度(X8 と同じ測り方)。
- [ ] X11-R8 SQL では難しい、またはできなかったこと(状態を持つ検出 D10 のマイクロバースト、早期トリガーによる暫定値など)を書く。

### 受け入れ基準

- [ ] SQL 版の4つの集計が、正解と完全に一致する(確定後の値で比べる)。
- [ ] 比較表に、結果、費用、鮮度の3観点がある。

### 証拠

- docs/evidence/X11-sql-only-comparison.md: 比較表(形式は下記)、アサーションの実行結果

| 実装 | 実行間隔 | 正解との一致 | 鮮度(中央値/p95) | 月額費用の見積もり | できなかったこと |
| --- | --- | --- | --- | --- | --- |

### 関連する設計判断

- 第3部の設計判断「Dataflow、BigQuery サブスクリプション、継続的クエリの使い分け」への追記として結果を反映する。

### 注意点

- 増分で遡って再計算する範囲が広いと、実行ごとの走査量が増える。raw テーブルのパーティション(取り込み時刻か event_time か)を、遡り方に合わせて選ぶ。
- BigQuery サブスクリプションの書き込みは at-least-once なので、重複排除は必須になる。
