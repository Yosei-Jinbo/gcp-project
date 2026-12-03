# 共通 / データ生成器と正解データ

> 出典: gcp-project-all.md「題材と前提条件」>「扱うデータ」「生成器の要件」

## このセクションのゴール

シードを固定すれば同じイベント列と、その正解集計を必ず出す生成器を Go で作る。前半の合格条件のうち「集計の正しさ」「無停止の入れ替え」「検出の一致」「スキーマ進化」「品質と来歴」と、後半の「継続学習の一周」は、すべてこの生成器の正解との比較で判定する。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| G1 | 決定的なイベント生成(シード固定) | 必須 | 2h | 1 | なし |
| G2 | S1 フロー計測レコード | 必須 | 2h | 1 | G1 |
| G3 | S2 推論トレース | 必須 | 1.5h | 2 | G1 |
| G4 | S3 ジョブ台帳とテナント台帳 | 必須 | 1.5h | 2 | G1 |
| G5 | S5 過去90日分の Parquet | 必須 | 1h | 3 | G2 |
| G6 | 乱れの注入(重複、順序、遅延、偏り、不正、バースト) | 必須 | 3h | 2 | G2、G3 |
| G7 | 正解集計の出力 | 必須 | 4h | 2 | G2、G3、G4、G6 |
| G8 | スキーマ版の切り替え | 必須 | 1h | 4 | G2 |
| G9 | 送信先アダプタ(ファイル、Pub/Sub、Kafka、PostgreSQL、GCS) | 必須 | 2.5h | 2 | G2〜G5 |
| G10 | 正解との比較ツール | 必須 | 2h | 2 | G7 |
| G11 | 分布の変化(ドリフト)シナリオ | 必須 | 1h | 7 | G6 |
| G12 | 生成器のテストとコンテナ化 | 必須 | 1.5h | 2 | G1〜G10 |

工数は第3部の65hと前半の予備から捻出する。

## 前提

- 言語は Go。出力スキーマの正本は D1 で定義する Protocol Buffers または Avro のファイルとし、生成器はそこから生成した型を使う(E8 のスキーマ起点生成にそのまま乗る)。
- 送信量は毎秒数百件で十分。大量データは要らない。

## 作成するもの

| パス | 内容 |
| --- | --- |
| generator/cmd/gen/ | CLI 本体(`gen run`、`gen truth`、`gen backfill`、`gen ledger`) |
| generator/cmd/verify/ | 正解との比較ツール(G10) |
| generator/internal/model/ | フロー、テナント、ジョブ、モデルの世界モデル |
| generator/internal/inject/ | 乱れの注入 |
| generator/internal/truth/ | 正解集計の計算 |
| generator/internal/sink/ | 送信先アダプタ |
| generator/schemas/ → ../schemas/ | スキーマ正本への参照(正本はリポジトリ直下 `schemas/s1/v1.proto` など) |
| generator/scenarios/*.yaml | シナリオ設定(baseline、skew、late、burst、invalid、drift、schema-v2) |
| generator/Dockerfile | GKE(S2)と擬似オンプレVM(S1、S5)で動かすイメージ |
| generator/testdata/golden/ | 固定シードの期待出力(回帰テスト用) |

## G1 決定的なイベント生成

- [ ] G1-R1 乱数源はシード1つから派生させる。テナント、フロー、ジョブ、注入ごとに別の部分乱数列を `seed + 名前空間` で作り、注入設定を変えても基底のイベント列が変わらないようにする。
- [ ] G1-R2 イベント時刻は論理時計で決め、実時間に依存させない。`--start` と `--duration` で生成範囲を指定する。送信時の壁時計は「送信タイミング」にだけ使う。
- [ ] G1-R3 すべてのイベントに一意の `event_id`(シードと連番から決まる UUIDv5 など)を付ける。重複注入では同じ `event_id` を再送する(D9 の前提)。
- [ ] G1-R4 同じシード・同じシナリオで2回実行したとき、イベント列のハッシュ(SHA-256)が一致することを `gen run --dry-run --digest` で出力できる。

## G2 S1 フロー計測レコード

- [ ] G2-R1 項目: `event_id`、`event_time`、`src_ip`、`dst_ip`、`src_port`、`dst_port`、`protocol`(5タプル)、`bytes`、`ecn_marked`、`cnp_count`、`queue_depth`、`switch_id`、`flow_id`、`schema_version`。
- [ ] G2-R2 フローには開始と終了がある(D8 のセッションウィンドウの正解を作るため)。フロー内のレコード間隔はセッションの間隔しきい値より短く、フロー間は長くする。しきい値は設定値(既定30秒)。
- [ ] G2-R3 フローは S3 のジョブに紐づく。紐づけは `src_ip` / `dst_ip` からジョブ台帳のノード割り当てで引けるようにする(D11 の結合の正解)。
- [ ] G2-R4 IP アドレスは擬似オンプレ側の計画範囲(N1)から振る。D28 のマスキング対象になる。

## G3 S2 推論トレース

- [ ] G3-R1 項目: `event_id`、`event_time`、`tenant_id`、`model_id`、`request_id`、`input_tokens`、`output_tokens`、`ttft_ms`(初回トークンまでの時間)、`node_id`、`schema_version`。
- [ ] G3-R2 テナントの件数分布はジップ則などで偏らせ、上位2テナントで全体の60%以上を占める設定を既定にする(D3 のパーティション設計、X1)。
- [ ] G3-R3 `ttft_ms` は負荷と、同じノードの輻輳(S1 のバースト区間)に連動して悪化させる。マート (c) と M1 のモデル B が学習できる関係を仕込む。関係式はシナリオ設定に書く。

## G4 S3 ジョブ台帳とテナント台帳

- [ ] G4-R1 テーブル: `tenants(tenant_id, name, plan, updated_at, deleted_at)`、`jobs(job_id, tenant_id, kind[train|infer], node_ids, started_at, ended_at, updated_at)`。
- [ ] G4-R2 `gen ledger` で PostgreSQL に初期データを投入し、時刻表に従って INSERT / UPDATE / DELETE を発行する(D4 の CDC 検証)。どの時刻にどの行が変わったかを変更ログとして出力する。
- [ ] G4-R3 ジョブのテナント付け替え(UPDATE)と削除(DELETE)を最低1回ずつ含むシナリオを用意する。合格条件「CDC」で、変更後の S1 / S2 の結合結果(D11)が変わることを確かめるため。

## G5 S5 過去90日分の Parquet

- [ ] G5-R1 S1 と同じ世界モデルで、過去90日分を Parquet で出力する。ファイルは1時間単位など小さめに分け、D15 の小さいファイルの統合を試せるようにする。
- [ ] G5-R2 ファイルは擬似オンプレVMのローカルに置き、そこから Cloud Storage へ VIP 経由でアップロードする(N4)。
- [ ] G5-R3 S5 の正解として、日別・フロー別の集計も出す(D15 の取り込み結果の検証用)。

## G6 乱れの注入

すべてシナリオ YAML で指定する。値ごとに既定値を決め、合格条件の証拠を取るシナリオは固定して testdata に置く。

| 設定 | 内容 | 使う要件 |
| --- | --- | --- |
| `duplicate.rate` | 同じ `event_id` を再送する割合(例 0.05) | D9、合格条件「集計の正しさ」 |
| `duplicate.max_gap` | 再送までの最大の遅れ | D9 の状態保持期間の決定 |
| `reorder.window` | 送信順をシャッフルする窓幅 | D8 |
| `lateness.distribution` | 遅延の分布(指数、一様、固定)とパラメータ。上限10分 | D8 の許容遅延とトリガー |
| `lateness.beyond_limit_rate` | 10分を超えて遅れるレコードの割合(既定0。破棄されることの確認用) | D8 |
| `skew.hot_flows` / `skew.hot_tenants` | 巨大フロー、大口テナントの数と比率 | D3、X1 |
| `invalid.rate` / `invalid.kinds` | 不正レコードの割合と種類(必須項目の欠落、型違い、負のバイト数、未来の時刻、スキーマ違反) | D1、D12、D30、合格条件「品質と来歴」 |
| `burst.intervals` | マイクロバースト区間(スイッチ、開始、長さ、強度)。キュー長と ECN マーク数を区間内で跳ね上げる | D10、D25、M1 のモデル A |
| `schema.version` | 出力スキーマの版(G8) | X6、E8 |
| `drift` | G11 | M11、M12 |

- [ ] G6-R1 `invalid.kinds` のうち「スキーマ違反」は Pub/Sub スキーマで publish 時に拒否される種類、「値の不正」は publish は通ってパイプラインか品質スキャンで捕まる種類に分ける。どちらがどこで捕まるべきかを正解ファイルに書く。
- [ ] G6-R2 注入の有無に関係なく、正解は「重複を除き、遅延上限内のレコードをすべて含み、不正レコードを除いた」集計とする。不正レコードの件数と `event_id` の一覧も正解として出す。

## G7 正解集計の出力

`gen truth --scenario X --seed N` で、Beam や SQL と同じ定義の集計を Go で直接計算して出力する。出力は JSON Lines(1行1集計キー)とし、BigQuery に読み込める形にする。

| 正解ファイル | 粒度とキー | 値 | 照合先 |
| --- | --- | --- | --- |
| `truth/s1_fixed10s.jsonl` | 10秒固定ウィンドウ × `flow_id` | `bytes_sum`、`records` | D8 固定ウィンドウ |
| `truth/s1_sliding1m.jsonl` | 1分幅・10秒刻み × `switch_id`(または `flow_id`) | `ecn_rate`、`cnp_rate` | D8 スライディング |
| `truth/s1_sessions.jsonl` | セッション × `flow_id` | `session_start`、`session_end`、`bytes_sum` | D8 セッション |
| `truth/s1_bursts.jsonl` | `switch_id` | 注入したバースト区間の開始・終了 | D10、D25 |
| `truth/s2_ttft.jsonl` | 時間帯 × `tenant_id` × `model_id` | `ttft_p50`、`p90`、`p99`、件数 | マート (a) |
| `truth/job_congestion.jsonl` | `job_id` | 輻輳指標、バースト回数 | マート (b) |
| `truth/latency_vs_congestion.jsonl` | 時間帯 × `tenant_id` × `job_id` | TTFT と輻輳指標の組 | マート (c) |
| `truth/invalid.jsonl` | `event_id` | 不正の種類、捕まるべき段 | D12、D30 |
| `truth/ledger_changes.jsonl` | 時刻 × 行 | 変更内容 | D4、D11 |

- [ ] G7-R1 分位点は定義を固定する(例: 最近接順位法)。BigQuery の `APPROX_QUANTILES` と比較する場合は許容誤差を正解ファイルのメタデータに書き、`PERCENTILE_CONT` と比較する場合は完全一致にする。どちらを使うかを ADR に残す。
- [ ] G7-R2 浮動小数点の比率(ECN マーク率など)は分子と分母の整数も一緒に出し、比較は整数で行う(「完全一致」の判定を可能にする)。
- [ ] G7-R3 正解ファイルには `seed`、`scenario`、`schema_version`、生成器のコミットハッシュ、イベント列のダイジェストを記録したヘッダ(`truth/manifest.json`)を付ける。

## G8 スキーマ版の切り替え

- [ ] G8-R1 `schema.version: v1 | v2` で切り替える。v2 は S1 に列を1つ足す(例: `pfc_pause_count`、NULL 許容、既定値あり)。X6 で端から端まで通す列はこれにする。
- [ ] G8-R2 実行中に版を切り替えられる(`--switch-at <論理時刻>`)。切り替え前後で v1 と v2 が混在するストリームを作り、X6 の無停止検証に使う。
- [ ] G8-R3 v1 の消費者が v2 のレコードを読んでも壊れない(後方互換)ことを、生成器の単体テストで確かめる。

## G9 送信先アダプタ

| アダプタ | 使う場所 | 認証 |
| --- | --- | --- |
| `file` | ローカル検証、CI | なし |
| `pubsub` | 擬似オンプレVM(S1)。`pubsub.googleapis.com` を restricted VIP で解決 | VM のサービスアカウント(メタデータサーバ)。鍵なし |
| `kafka` | GKE(S2)。Managed Kafka の SASL/OAUTHBEARER | Workload Identity 連携。鍵なし(D3) |
| `postgres` | S3。Cloud SQL へ限定公開IPで接続 | IAM データベース認証 |
| `gcs` | S5。擬似オンプレVM から | VM のサービスアカウント |

- [ ] G9-R1 送信速度は `rate.per_second` で指定し、既定は 300。
- [ ] G9-R2 送信失敗は再試行し、再試行で生じた重複は正解計算に影響しないことを確かめる(重複は `event_id` で吸収される)。
- [ ] G9-R3 送信済み件数、注入件数、失敗件数を標準出力と Cloud Logging に出す。

## G10 正解との比較ツール

- [ ] G10-R1 `verify --truth truth/ --bq project.dataset.table --kind fixed10s` で、BigQuery の結果と正解を突き合わせ、「一致件数、正解にのみある行、BigQuery にのみある行、値が違う行」を出す。
- [ ] G10-R2 終了コードは完全一致で0、不一致で1。CI(E2、E3)と合格条件の証拠取得で使う。
- [ ] G10-R3 比較結果を Markdown で出力し、そのまま docs/evidence/ に保存できるようにする。
- [ ] G10-R4 ウォーターマークが進みきる前に比較しないよう、`--wait-until-watermark <時刻>` で Dataflow のウォーターマーク(Cloud Monitoring の指標)を待つ。

## G11 分布の変化(ドリフト)シナリオ

- [ ] G11-R1 論理時刻 T 以降に、ECN マーク率の分布、大口テナントの比率、TTFT と輻輳の関係式のいずれかを変える設定を持つ。M11 のずれ検知と M12 の再学習の契機に使う。
- [ ] G11-R2 「わざと劣化させたモデル」を作るためのラベル反転や特徴量の破壊を設定で入れられる(合格条件「関門の働き」)。

## G12 生成器のテストとコンテナ化

- [ ] G12-R1 固定シードで testdata/golden と一致することを確かめる回帰テストを書く。
- [ ] G12-R2 注入ごとの単体テスト(重複率が設定値に近い、遅延が上限を超えない、など)を書く。
- [ ] G12-R3 Dockerfile は distroless 系のベースにし、後半は E4 の供給網(SBOM、署名)を通す。

## 受け入れ基準

- [ ] `gen run --seed 42 --scenario baseline --dry-run --digest` を2回実行し、ダイジェストが一致する。
- [ ] 同じシードで `--scenario late` と `--scenario baseline` の正解集計が一致する(遅延が上限内なら正解は変わらない)。
- [ ] `verify` をファイル出力同士(生成器の集計と、生成器の出力を素朴に集計した結果)に対して実行し、終了コード0になる。
- [ ] スキーマ違反レコードが Pub/Sub の publish で拒否される(D1 の完成後に確認)。

## 証拠

- docs/evidence/generator-determinism.txt: ダイジェストの2回分の出力
- docs/evidence/generator-scenarios.md: シナリオごとの設定値と注入件数

## 関連する設計判断

- docs/adr/0010-generator-truth-definition.md: 分位点と比率の定義、完全一致の判定方法

## 注意点

- 正解計算を Beam と同じコードで書くと、両方が同じ間違いをしても一致してしまう。正解は Go で独立に、素朴な方法で計算する。
- 擬似オンプレVMには外部IPがないので、生成器のイメージは Artifact Registry から VIP 経由で取得するか、VM イメージに焼き込む。
