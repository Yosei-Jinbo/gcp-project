# 第3部 データ分析基盤 / 記録する設計判断

> 出典: gcp-project-all.md 第3部「記録する設計判断」(7件)、「PDE試験範囲との対応」

## このセクションのゴール

第3部の設計判断7件について、ADR を書くための材料をそろえる。ここには結論を書かない。各判断で、比べる選択肢、確かめる事実と確かめ方、判断の観点、ADR のファイル名、見直す条件の例を並べる。ADR 本体は提出リポジトリの docs/adr/ に、背景、選択肢、決定、理由、捨てた案とその理由、見直す条件の6項目で書く(00-common/05-deliverables.md)。

課題で実際には触らない PDE の出題範囲(Cloud Data Fusion、BigQuery Data Transfer Service、Database Migration Service、Transfer Appliance、Spanner、AlloyDB、Firestore、Memorystore)は、関係する判断の「捨てた案」に必ず入れ、なぜ選ばないかを自分の言葉で書く。

## 対象

| # | 判断 | ADR | 関係する要件 | 触らない製品で押さえるもの |
| --- | --- | --- | --- | --- |
| 1 | Pub/Sub と Kafka の使い分け | docs/adr/0302-pubsub-vs-kafka.md | D2、D3 | Data Fusion |
| 2 | exactly-once と at-least-once+下流の重複排除 | docs/adr/0315-delivery-semantics.md | D9、D12、X2 | なし |
| 3 | Dataflow、BigQuery サブスクリプション、継続的クエリ | docs/adr/0306-stream-processing-options.md | D6、D7、D32、X11 | Data Fusion、DTS |
| 4 | BigQuery ネイティブテーブルと Iceberg テーブル | docs/adr/0360-native-vs-iceberg.md | D14、D16、D17 | Transfer Appliance、DTS |
| 5 | 配信用ストアに Bigtable を選ぶ理由 | docs/adr/0326-serving-store-choice.md | D18、D23 | Spanner、AlloyDB、Firestore、Memorystore(と Cloud SQL) |
| 6 | Dataform、Airflow、Workflows の役割 | docs/adr/0356-orchestration-roles.md | D19、D22 | Data Fusion |
| 7 | BigQuery の課金モデル | docs/adr/0357-bigquery-pricing-model.md | D17、D24、D32、X5 | なし |

CDC の方式(Datastream)を選んだ理由は、判断の対象には挙がっていないが、DMS を押さえるために判断1か第2部 N8 の ADR の「捨てた案」に入れる。

---

## 1. Pub/Sub と Kafka をどう使い分けるか

### 比べる選択肢

- S1、S2 の両方を Pub/Sub にする。
- S1、S2 の両方を Managed Service for Apache Kafka にする。
- 課題書の構成どおり、S1 を Pub/Sub、S2 を Kafka にする(用途で分ける)。
- (捨てた案の候補)Cloud Data Fusion のリアルタイムパイプラインで取り込む。

### 確かめる事実と確かめ方

- 順序の保証: Pub/Sub の順序指定キーと、Kafka のパーティション内の順序の違い。D2 で順序指定キーを付けた購読と付けない購読でスループットと遅延を比べる。
- 再読み込み: Pub/Sub のシーク(スナップショット、時刻指定)と保持期間、Kafka のオフセット指定と保持期間。D13 の入れ替えで実際に使った方を記録する。
- キーの偏り: Kafka のパーティション数とキーの決め方(D3)で、大口テナントのパーティションに偏ったときの消費者の遅れ。Pub/Sub ではどう現れるか。
- 費用の形: Pub/Sub は通信量の従量課金、Kafka はクラスタの容量の時間課金。毎秒数百件のときと、その100倍のときの見積もりを料金計算ツールで出す。
- 運用: 認証(Kafka の鍵なし認証、D3)、スキーマ(Pub/Sub スキーマと Kafka 側のスキーマの扱い)、VPC Service Controls の対応。
- 既存の生態系: 既存の Kafka クライアントやコネクタを持ち込む必要があるか。

### 判断の観点

- 発生源の性質(VM からの publish か、GKE の既存アプリが Kafka クライアントを持つか)
- 順序と再処理の要件
- 費用がデータ量にどう比例するか
- 運用の手間と、課題で学ぶ価値(両方触るための意図的な分割であることも背景に書く)

### 見直す条件の例

- S2 の量が増え、Kafka の最小構成でも常時の費用が Pub/Sub の従量を上回り続けるとき。
- Pub/Sub で必要な順序や再読み込みの要件を満たせなくなったとき。

---

## 2. exactly-once と、at-least-once に下流の重複排除を足す方式を、どの経路でどちらにするか

### 比べる選択肢

- Dataflow の exactly-once モード+ Storage Write API の exactly-once(既定)。
- Dataflow の at-least-once モード+ Storage Write API の at-least-once(default stream)+下流(Dataform の増分 MERGE の `uniqueKey`)での重複排除。
- 経路ごとに使い分ける(集計は exactly-once、生レコードは at-least-once など)。

### 確かめる事実と確かめ方

- 重複の発生源の切り分け: 生成器が注入する重複(業務上の重複)と、配送の再試行による重複(基盤の重複)は別物である。D9 の自作の重複排除が前者を、exactly-once が後者を消すことを図にする。
- X2 で両モードを切り替え、同じ入力に対する重複件数、ジョブの費用(vCPU 時間、Streaming Engine の課金)、遅延を表にする。
- BigQuery サブスクリプション(D6)は at-least-once で書くこと。その raw を正解と一致させるために下流で何が要るか。
- Bigtable への書き込み(D12)は上書き(冪等)なので、重複の影響がどう現れるか。

### 判断の観点

- 正解と完全に一致させるという合格条件
- 費用と遅延
- 下流に重複排除を置いたときの複雑さ(Dataform の MERGE の範囲と updatePartitionFilter)
- 経路ごとの冪等性(上書きか追記か)

### 見直す条件の例

- 下流の MERGE の費用が、exactly-once モードの追加費用を上回るとき。
- 新しい書き込み先(冪等でないもの)が増えたとき。

---

## 3. Dataflow、BigQuery サブスクリプション、継続的クエリの3つをどう使い分けるか

### 比べる選択肢

- Dataflow(D7〜D12): 状態、タイマー、ウィンドウ、外部結合を持つ処理。
- BigQuery サブスクリプション(D6): 変換なしで raw に書く直行経路。
- 継続的クエリ(D32): BigQuery の中で SQL を継続実行し、結果を Pub/Sub などへ書く。
- (捨てた案の候補)Cloud Data Fusion、BigQuery Data Transfer Service(ストリームには使えない理由を書く)。

### 確かめる事実と確かめ方

- 機能の差: イベント時刻のウィンドウ、許容遅延と訂正のトリガー、状態つきの検出(D10)、サイド入力(D11)を、それぞれで書けるか。書けないものを表にする。
- 費用: Dataflow のワーカーの時間課金、BigQuery サブスクリプションの書き込みの課金、継続的クエリの予約の時間課金を、同じデータ量で見積もる(X11 の比較を使う)。
- 鮮度: それぞれの経路で、発生から BigQuery に現れるまでの遅れ(X8 の分解)。
- 運用: 無停止の入れ替え(D13)、スキーマ進化(X6)がそれぞれでどう行われるか。

### 判断の観点

- 必要な処理の複雑さ(状態、ウィンドウ、結合)
- 鮮度と費用
- 運用の手間(ジョブの入れ替え、スキーマの変更)
- SQL だけで済ませたときに失うもの

### 見直す条件の例

- 継続的クエリの SQL の制約が緩み、状態つきの検出が書けるようになったとき。
- データ量が小さく、Dataflow の常時のワーカー費用が見合わなくなったとき。

---

## 4. BigQuery のネイティブテーブルと Iceberg テーブルをどう使い分けるか

### 比べる選択肢

- すべて BigQuery のネイティブテーブル(Capacitor 形式、BigQuery の管理ストレージ)。
- 生データの長期保管を Iceberg テーブル(Cloud Storage、Google Cloud Lakehouse のカタログ)にし、分析用の staging、mart をネイティブにする(課題書の構成)。
- すべて Iceberg テーブル(BigQuery の Iceberg 管理テーブルを含む)。
- (捨てた案の候補)過去分の取り込みに Transfer Appliance や BigQuery Data Transfer Service を使う。

### 確かめる事実と確かめ方

- 機能の差: ネイティブテーブルにあって Iceberg テーブルにない(または制限のある)機能。ストリーミングの書き込み、タイムトラベル、行アクセスポリシー、ポリシータグ、マテリアライズドビュー、検索インデックス、クラスタリング。D16、D27、D28 で実際に試した結果を表にする。
- 相互運用: Spark と BigQuery の両方から読み書きできるか(D16)。
- 費用: ストレージの単価(BigQuery の論理・物理課金と、Cloud Storage のクラス)、小さいファイルの統合(D15)の費用、読み取りの走査の課金。
- データの持ち出しやすさ: エンジンを替えるときの移行の手間。
- 過去分の取り込みの手段: 課題の S5(VM 上の Parquet、数 GB 程度)に、Transfer Appliance(物理アプライアンス、TB〜PB 規模)や DTS(SaaS や他クラウドからの定期転送)が合わない理由を、データ量と発生源から書く。

### 判断の観点

- 複数エンジンから使うか(開放性)
- ガバナンスの機能が要るか
- 保管期間と費用
- 書き込みの経路(ストリームかバッチか)

### 見直す条件の例

- Iceberg テーブルで行アクセスポリシーやポリシータグなどの機能差が解消されたとき。
- 他のエンジン(Spark 以外)から生データを読む利用者が現れなくなったとき。

---

## 5. 配信用のストアに Bigtable を選ぶ理由は何か(Spanner、AlloyDB、Cloud SQL、Firestore、Memorystore を選ばない理由と合わせて)

### 比べる選択肢

- Bigtable(D18、課題書の指定)
- Spanner
- AlloyDB for PostgreSQL
- Cloud SQL for PostgreSQL(S3 で使っているもの)
- Firestore
- Memorystore(Redis / Valkey)
- (参考)BigQuery を直接読む

### 確かめる事実と確かめ方

- アクセスパターン: 「あるテナントの直近 N 分のフロー」の範囲読み取り(D18)と、フローごとの最新状態の上書き(D12)。書き込みは毎秒数百件〜(本番想定ではその数桁上)、読み取りは低遅延。
- 各製品で同じパターンをどう表すかを1行ずつ書く。Bigtable は行キーの接頭辞の範囲読み取り、Spanner は主キーの範囲とインターリーブ、AlloyDB と Cloud SQL はインデックスつきの範囲検索、Firestore は複合インデックスのクエリ、Memorystore はソート済みセットなど。
- 書き込みの集中の避け方(Bigtable の行キーの設計、Spanner の主キーの単調増加の問題)。
- 古いデータの削除(Bigtable のガベージコレクションポリシー、Spanner の TTL、Firestore の TTL、Memorystore の有効期限)。
- 最小構成の費用(Bigtable 1ノード、Spanner の最小の処理ユニット、AlloyDB の最小インスタンス、Firestore の従量、Memorystore の最小容量)を料金計算ツールで出す。
- Dataflow からの書き込みのコネクタ(BigtableIO、SpannerIO など)の有無。
- トランザクションと整合性の要件があるか(このユースケースではキーごとの最新状態だけでよいこと)。
- 永続性(Memorystore はキャッシュで、ストアの正としないこと)。

### 判断の観点

- 読み書きのパターンと規模の伸び方
- 整合性とトランザクションの要否
- 費用の最小単位
- 第6部 M3 のオンライン特徴量ストアと共有できるか

### 見直す条件の例

- テナントをまたぐ強い整合性のトランザクションが要件に加わったとき(Spanner を再検討)。
- データ量がごく小さいまま、Bigtable の1ノードの費用が見合わないとき。

---

## 6. Dataform、Airflow、Workflows の役割をどう分けるか

### 比べる選択肢

- Dataform が BigQuery 内の変換の依存と実行、Airflow が全体の順序(Spark、品質スキャン、Dataform、通知)を受け持つ(D22 の構成)。
- Dataform の定期実行(ワークフロー構成の cron)だけで変換を回し、Airflow を使わない。
- Workflows で全体の順序を組む(Airflow の環境を持たない)。
- Airflow だけで変換も書く(`BigQueryInsertJobOperator` で SQL を並べる)。
- (捨てた案の候補)Cloud Data Fusion のパイプラインで ETL を組む。

### 確かめる事実と確かめ方

- 費用の形: Airflow の環境は常時課金、Workflows は手順数の従量、Dataform は実行のクエリの費用だけ。日次1回の DAG で月額を見積もる。
- 機能: 再試行、バックフィル(過去日の再実行)、センサー(到着待ち)、失敗時の分岐、可視化。Workflows で同じ DAG を書いたときの行数と、書けない機能を確かめる(短い試作をしてもよい)。
- 依存の表し方: Dataform の `ref()` による依存と、Airflow のタスク依存が二重にならない境界。
- E2 の CI との関係(Dataform のコンパイルとドライラン、DAG の単体テスト)。
- Data Fusion を選ばない理由: GUI 中心でコードのレビューと差分管理が課題の方針(Terraform とプルリクエスト)に合うか、インスタンスの常時課金、境界の扱い。

### 判断の観点

- どこに順序の正を置くか(1か所にする)
- 費用(常時課金を許すか)
- バックフィルと再実行のしやすさ
- コードとしてレビューできるか

### 見直す条件の例

- 日次の手順が少なく、Airflow の環境の常時費用が見合わないとき(Workflows に移す)。
- Dataform 以外の変換(Spark、外部 API)が増え、順序の管理が複雑になったとき。

---

## 7. BigQuery の課金を、オンデマンドと容量ベース(エディション)のどちらにするか

### 比べる選択肢

- オンデマンド(走査バイト数の従量)
- エディション(Standard、Enterprise、Enterprise Plus)のスロット予約(自動スケール、ベースライン、確約)
- 併用(通常はオンデマンド、継続的クエリなど予約が必須のものだけ予約)
- ストレージの課金モデル: 論理課金と物理課金(データセット単位)

### 確かめる事実と確かめ方

- 自分の利用量: `INFORMATION_SCHEMA.JOBS` から、日ごとの走査バイト数とスロット時間を集計する(X5 と共通)。
- 損益分岐点: オンデマンドの単価で払う額と、同じスロット時間をエディションの時間単価で払う額を比べる(X5)。
- 機能の差: エディションでしか使えない機能(継続的クエリ D32、一部のセキュリティ機能、BI Engine との関係、CMEK の要件など)を確かめる。
- ストレージ: データセットごとに論理バイトと物理バイト(圧縮後、タイムトラベルとフェイルセーフを含む)を `INFORMATION_SCHEMA.TABLE_STORAGE` で比べる。D17 のタイムトラベル期間の設定と合わせる。
- BI Engine の予約(D24)を足したときの費用。

### 判断の観点

- 利用量の規模とばらつき(課題の規模では小さく、波がある)
- 費用の予測しやすさ(1日の走査量の上限との関係)
- 予約が必須の機能を使うか
- テナント別の配賦(X5)のしやすさ

### 見直す条件の例

- 月の走査量が損益分岐点を超え続けるとき。
- 継続的クエリなど予約が必須の機能を常時使うことになったとき。
- 圧縮率が高く、物理課金のほうが安いデータセットが見つかったとき。

---

## 他のファイルで使う ADR 番号

このファイルの7件のほかに、第3部の要件ファイルで次の ADR を参照している。判断1、2、3、5 の番号(0302、0315、0306、0326)は 01〜03 の要件ファイルと共有している。それ以外は 0350〜0399 の範囲で重ならないように振る。

| ADR | 参照元 |
| --- | --- |
| 0350-dataform-layering-and-incremental.md | D19 |
| 0351-mart-grain-and-quantiles.md | D20 |
| 0352-materialized-view-vs-dataform-incremental.md | D21 |
| 0358-sharing-as-only-egress.md | D26 |
