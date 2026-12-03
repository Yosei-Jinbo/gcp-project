# 第6部 MLパイプライン / 監視と継続学習

> 出典: gcp-project-all.md 第6部「監視と継続学習」M11〜M14

## このセクションのゴール

全予測を記録し、あとから届く正解と結合して精度の推移を出す。入力分布のずれと学習時・配信時の特徴量の差を定期的に検査し、定期実行とずれの検知の両方で再学習を起動する。評価の関門を通ったモデルは、配信設定の版を書き換えるプルリクエストとして自動で提案され、マージするとカナリアから昇格まで進む。これらを ML の CI と、境界・専用サービスアカウント・CMEK の中で動かす。

## 対象要件

| ID | 名称 | 区分 | 想定工数 | 関門 | 依存 |
| --- | --- | --- | --- | --- | --- |
| M11 | 予測の記録と監視 | 必須 | 5h | 7(2027-03-15) | M9、M10、M1 |
| M12 | 継続学習 | 必須 | 5h | 7(2027-03-15) | M5、M8、M9、M11、E5、E8 |
| M13 | ML の CI | 必須 | 3h | 6(2027-02-15)で骨組み、7で完成 | E1、E2、E4、M5 |
| M14 | 権限と境界 | 必須 | 3h | 6(2027-02-15) | P5、P6、N11 |

## 前提

- 第5部の配送経路(E1〜E5)が動き、main への変更はすべてプルリクエスト経由になっている。
- 第5部の自動プルリクエストの仕組み(E8、E10 で使う GitHub App とトークン発行)が使える。
- 生成器で分布を変える設定(テナントの負荷、ECN の発生率、バーストの頻度を変える)が使える。

## M11 予測の記録と監視

- 区分: 必須
- 想定工数: 5h
- 関門: 7(2027-03-15)
- 依存: M9、M10、M1

### 目的

モデルが本番でどれだけ当たっているか、入力が学習時から変わっていないかを、人が見に行かなくても分かるようにする。M12 の再学習の契機になる。

### 作成するもの

| パス | 内容 |
| --- | --- |
| infra/data/ml_monitoring.tf | 予測ログの Pub/Sub トピック、BigQuery サブスクリプション、テーブル |
| dataform/definitions/ml/prediction_with_labels.sqlx | 予測と正解の結合(増分) |
| dataform/definitions/ml/accuracy_daily.sqlx | 日次の精度推移(全体、テナント別) |
| ml/monitoring/drift_check.py | 入力分布のずれと、学習時・配信時の差の検査 |
| ml/monitoring/thresholds.yaml | 検査の閾値 |
| dags/ml_monitoring_dag.py | 検査の定期実行 |
| infra/platform/monitoring_ml.tf | ダッシュボードとアラート(P10 の仕組み) |

### 予測ログのスキーマ(ml_predictions.prediction_log)

| 列 | 型 | 内容 |
| --- | --- | --- |
| prediction_id | STRING | 一意な ID(推論側で採番) |
| request_id | STRING | 呼び出し元の ID |
| path | STRING | online / batch / stream |
| model | STRING | a / b |
| model_version | STRING | Model Registry の版 |
| deployment | STRING | stable / canary(オンラインのみ) |
| entity_key | STRING | flow_key、または tenant_id:model_id |
| tenant_id | STRING | テナント |
| prediction_timestamp | TIMESTAMP | 予測時点 t |
| features | JSON | 推論に使った特徴量の値(配信時の値) |
| missing_features | ARRAY<STRING> | 取得できなかった特徴量 |
| prediction | FLOAT64 | 予測値 |
| latency_ms | FLOAT64 | 推論にかかった時間(オンライン) |
| logged_at | TIMESTAMP | 記録時刻 |

`DATE(prediction_timestamp)` でパーティション、`model, tenant_id` でクラスタする。テナント分離(D27)の行ポリシーと同じ考え方で、`tenant_id` に行レベルのアクセスポリシーを付ける。

### 詳細要件

- [ ] M11-R1 3経路すべてが prediction_log に同じスキーマで書く。オンラインは Pub/Sub → BigQuery サブスクリプション、バッチとストリームは直接書く。
- [ ] M11-R2 正解との結合は、M1 のラベルテーブルと `(entity_key, prediction_timestamp = label_timestamp)` で結合する。正解が確定するまで待つため、結合は確定時刻(label_finalized_at)を過ぎた予測だけを対象にした増分で行う。
- [ ] M11-R3 精度の推移を日次で出す。モデル A は PR-AUC、適合率、再現率(閾値0.5)、モデル B は MAE、p90 絶対誤差。全体とテナント別、版別、経路別に出す。
- [ ] M11-R4 入力分布のずれ(ドリフト)の検査: 学習データ(現行モデルのスナップショット)と直近24時間の配信時の特徴量を比べる。数値は PSI(Population Stability Index)か Jensen-Shannon 距離、カテゴリは出現比率の差で測る。特徴量ごとの閾値を thresholds.yaml に書く。
- [ ] M11-R5 学習時と配信時の差(スキュー)の検査: 同じ `(entity_key, prediction_timestamp)` について、配信時に使った特徴量(prediction_log.features)と、あとから確定したオフライン特徴量(M1)を比べ、差の分布と一致率を出す。M2 の一致とは別物(暫定値と確定値の差)であることを docs に明記する。
- [ ] M11-R6 検査の実装は、自作(drift_check.py)と Vertex AI Model Monitoring のどちらかを選ぶ。Model Monitoring を使う場合も、閾値と結果を BigQuery に残す。
- [ ] M11-R7 検査結果を `ml_predictions.drift_results` に書き、閾値を超えたら Pub/Sub トピック `ml-drift-detected` にメッセージを出す(M12 が受け取る)。精度の低下もアラートにする。

### 受け入れ基準

- [ ] 3経路の予測が prediction_log に入り、正解の確定後に prediction_with_labels に結合される。
- [ ] 精度の推移がダッシュボードにテナント別・版別で出る。
- [ ] 生成器で分布を変えると、次の検査で drift_results に閾値超えが記録され、`ml-drift-detected` にメッセージが出る。
- [ ] 分布を変えない日は閾値を超えない(誤検知しない)。

### 証拠

- docs/evidence/M11-prediction-log.txt: 予測ログと正解結合の件数
- docs/evidence/M11-accuracy-dashboard.png: 精度の推移
- docs/evidence/M11-drift-detected.txt: ずれの検知の記録

### 関連する設計判断

- docs/adr/0604-retraining-triggers.md

### 注意点

- features を JSON で丸ごと残すと容量が増える。生成器の量(毎秒数百件)なら問題ないが、パーティションの有効期限を決める。
- ずれの検査は、学習データの分布を毎回計算し直さず、学習時に統計(ヒストグラムの境界と比率)を成果物として保存しておく。

## M12 継続学習

- 区分: 必須
- 想定工数: 5h
- 関門: 7(2027-03-15)
- 依存: M5、M8、M9、M11、E5、E8

### 目的

再学習から本番の昇格までを、人の操作が承認だけになるように自動化する。合格条件「継続学習の一周」の本体。

### 作成するもの

| パス | 内容 |
| --- | --- |
| infra/data/ml_retrain_triggers.tf | Cloud Scheduler(定期)、Pub/Sub トピックとサブスクリプション(ずれの検知)、起動用の Cloud Run 関数か Workflows |
| ml/retrain/trigger.py | 契機を受けて M5 のパイプラインを起動する処理(重複起動の抑止つき) |
| ml/retrain/open_promotion_pr.py | 評価の関門を通ったときに、配信設定の版を書き換えるプルリクエストを開く処理 |
| .github/workflows/ml-promotion.yml | 昇格プルリクエストの検査(3経路の一致、カナリアの設定) |
| docs/ml/promotion-flow.md | 昇格の流れ(下表)と人が承認する箇所 |

### 昇格の流れ

| 段階 | 起きること | 人の操作 |
| --- | --- | --- |
| 1 契機 | Cloud Scheduler(例: 週1回)、または `ml-drift-detected` のメッセージ | なし |
| 2 再学習 | trigger.py が M5 のパイプラインを起動(同じモデルの実行中パイプラインがあれば起動しない) | なし |
| 3 評価の関門 | M8 で現行モデルと比べる。不合格なら終わり(通知のみ、プルリクエストは作らない) | なし |
| 4 登録 | Model Registry に版を登録 | なし |
| 5 プルリクエスト | open_promotion_pr.py が model-version.yaml の canary の版を新しい版に書き換え、HTTPRoute の重みを 90 / 10 にするプルリクエストを開く。本文に評価結果、データの版、イメージのダイジェストを書く | なし |
| 6 承認とマージ | 必須チェック(E2、M13、3経路の一致)が通る | 承認 |
| 7 カナリア | GitOps(E5)で反映。カナリアの指標を一定時間観察 | なし(自動判定にする場合)/ 承認(手動にする場合) |
| 8 昇格 | stable の版を新しい版に書き換え、重みを 0 / 100 にする。Model Registry の別名 `production` を付け替える | 承認 |

### 詳細要件

- [ ] M12-R1 定期の契機は Cloud Scheduler で、ずれの契機は M11 の Pub/Sub で受ける。どちらも同じ trigger.py を通し、起動理由(scheduled / drift)をパイプラインのパラメータとラベルに残す。
- [ ] M12-R2 重複起動を防ぐ。同じモデルのパイプラインが実行中なら起動せず、ログに残す。ずれの検知が連続しても1日1回までにする。
- [ ] M12-R3 プルリクエストの作成は第5部の自動プルリクエストと同じ GitHub App(リポジトリ限定の短命トークン)で行い、個人のトークンや鍵を使わない。トークンの取得は Workload Identity 連携から Secret Manager か GitHub App のトークン交換で行う。
- [ ] M12-R4 プルリクエストのブランチ名とタイトルに規則を設ける(例: `ml/promote-a-<version>`)。同じモデルの未マージの昇格プルリクエストがあれば、新しく作らずに更新するか閉じる。
- [ ] M12-R5 カナリアから昇格への判定(段階7→8)を、自動にするか承認を残すかを決める。自動にする場合は、カナリアの指標(エラー率、遅延、予測分布の差)の条件を満たしたら、昇格のプルリクエストを自動で開く(マージは人)。
- [ ] M12-R6 `production` の別名の付け替えは、昇格のプルリクエストのマージ後に CI(E5)から行う。手元から付け替えない。
- [ ] M12-R7 元に戻す手順を docs/ml/promotion-flow.md に書く(model-version.yaml を前の版に戻すプルリクエスト)。

### 受け入れ基準

- [ ] 生成器で分布を変えると、ずれの検知 → 再学習 → 評価の関門 → 登録 → 昇格のプルリクエスト → カナリア → 昇格まで進み、人の操作は承認だけである(合格条件「継続学習の一周」)。
- [ ] わざと劣化させたモデルの設定で再学習を起動すると、評価の関門で止まり、プルリクエストが作られない(合格条件「関門の働き」)。
- [ ] 定期の契機でも同じ流れが起動する。
- [ ] 実行中に2回目の契機が来ても、パイプラインは1本しか動かない。

### 証拠

- docs/evidence/M12-ct-loop.md: 一周の記録(時刻つきで各段階のログ、プルリクエストの URL、カナリアの重み、昇格後の版)
- docs/evidence/M12-gate-blocked.txt: 関門で止まり、プルリクエストが作られなかった記録
- docs/evidence/M12-dedup.txt: 重複起動を抑止した記録

### 関連する設計判断

- docs/adr/0604-retraining-triggers.md
- docs/adr/0605-promotion-automation-boundary.md

### 注意点

- 再学習のパイプラインの起動にはモデル A と B を別々に扱う。片方のずれでもう片方を再学習しない。
- カナリアの観察時間を長く取ると費用がかさむ。生成器の量を増やして短時間で判定できるようにする。

## M13 ML の CI

- 区分: 必須
- 想定工数: 3h
- 関門: 6(2027-02-15)で骨組み、7(2027-03-15)で完成
- 依存: E1、E2、E4、M5

### 目的

ML のコードの変更も、他のコードと同じくプルリクエストで検査してから届ける。

### 作成するもの

| パス | 内容 |
| --- | --- |
| .github/workflows/ml-ci.yml | ml/、pipelines/inference/、pipelines/features/ の変更で動く CI |
| ml/**/tests/ | 各段の単体テスト |
| ml/pipeline/tests/test_compile.py | パイプライン定義のコンパイルテスト |

### 詳細要件

- [ ] M13-R1 E2 のパス別の検査に `ml/**` を足し、変更があったときだけ ML の CI を走らせる。
- [ ] M13-R2 パイプライン定義をコンパイルし、YAML が生成されることと、段の数・依存関係が想定どおりであることを検査する。
- [ ] M13-R3 各段(validate_data、split、train、evaluate、register の判定部分)の単体テストを、小さな固定データで実行する。外部サービスは呼ばない。
- [ ] M13-R4 学習の再現性テスト: 固定の小さなデータとシードで2回学習し、指標とモデルのハッシュが一致することを確かめる。
- [ ] M13-R5 判定ルール(M8)と特徴量の一致(M2 の Beam テスト)を必須チェックに入れる。
- [ ] M13-R6 学習用、推論用のイメージは E4 の供給網でビルドし、SBOM、来歴の証明、署名を付ける。脆弱性スキャンの結果を必須チェックにする。
- [ ] M13-R7 E3 の検証環境で、小さなデータに対してパイプラインを1回実行する結合テストを任意で入れる(費用と時間を見て判断)。

### 受け入れ基準

- [ ] ml/ を変えるプルリクエストで ML の CI が動き、関係ないパスの変更では動かない。
- [ ] 判定ルールをわざと壊すプルリクエストで、必須チェックが失敗してマージできない。
- [ ] 学習用イメージに署名が付き、署名なしのイメージで学習 Job を出すと GKE で拒否される。

### 証拠

- docs/evidence/M13-ml-ci-run.png: CI の実行結果
- docs/evidence/M13-ci-blocked.png: 失敗でマージできない画面

### 関連する設計判断

- なし(第5部の ADR を参照)

### 注意点

- KFP のコンパイルには SDK のバージョン固定が要る。requirements をロックする。

## M14 権限と境界

- 区分: 必須
- 想定工数: 3h
- 関門: 6(2027-02-15)
- 依存: P5、P6、N11

### 目的

学習と推論が、データ基盤と同じ境界と権限の規律の中で動くようにする。

### 作成するもの

| パス | 内容 |
| --- | --- |
| infra/data/ml_iam.tf | ML 用サービスアカウントとロールの付与 |
| infra/network/vpcsc.tf の変更 | aiplatform.googleapis.com などを境界の対象サービスに追加 |
| docs/ml/iam-matrix.md | サービスアカウントと権限の一覧 |

### サービスアカウント

| サービスアカウント | 使う場所 | 主な権限(付ける単位) |
| --- | --- | --- |
| sa-ml-pipeline | パイプラインの実行(data-proc) | パイプライン実行、学習データセットの読み取り(データセット単位)、パイプラインルートのバケット(バケット単位)、学習 SA の actAs |
| sa-ml-train | 学習 Job(GKE、カスタム学習) | スナップショットの読み取り、成果物バケットへの書き込み、Experiments への記録 |
| sa-ml-serving | オンライン推論(GKE) | 成果物バケットの読み取り、オンラインストアの読み取り、予測ログのトピックへの publish |
| sa-ml-batch | バッチ推論とストリーム推論(Dataflow) | 特徴量・予測データセットの読み書き、成果物の読み取り |
| sa-ml-monitor | 監視と再学習の契機 | 予測ログの読み取り、ドリフトのトピックへの publish、パイプラインの起動 |

### 詳細要件

- [ ] M14-R1 上表のサービスアカウントを作り、オーナー・編集者・`aiplatform.admin` のような広いロールを付けない。BigQuery はデータセット単位、Cloud Storage はバケット単位で付ける。
- [ ] M14-R2 学習と推論はすべて境界(data-proc、data-lake、platform)の中で動かす。`aiplatform.googleapis.com`、`notebooks.googleapis.com`(使う場合)、`artifactregistry.googleapis.com` の扱いを境界の設定に入れ、ドライランで違反を確かめてから強制する。
- [ ] M14-R3 モデルの成果物バケット、パイプラインルート、特徴量・予測データセット、パイプラインジョブ、カスタム学習ジョブ、エンドポイント(使う場合)を CMEK で暗号化する。Vertex AI のサービスエージェントに鍵の暗号化・復号の権限を付ける。
- [ ] M14-R4 Model Registry と Experiments のメタデータストアにも CMEK を指定できるか確かめ、指定する。できないものは docs/ml/iam-matrix.md に理由と代わりの対策を書く。
- [ ] M14-R5 サービスアカウント鍵を作らない。GKE は Workload Identity 連携、Vertex のジョブはサービスアカウントの指定で動かす。

### 受け入れ基準

- [ ] Cloud Asset Inventory で ML 関連のサービスアカウントに鍵が0件、オーナー・編集者のロールが0件。
- [ ] 境界の外(external の VM)からモデルの成果物バケットを読もうとすると拒否され、監査ログに違反が残る。
- [ ] 成果物バケットとデータセットの暗号化設定に、seed の KMS 鍵が表示される。
- [ ] sa-ml-serving で学習データセットに書き込もうとすると権限エラーになる。

### 証拠

- docs/evidence/M14-no-keys.txt: Asset Inventory の検索結果
- docs/evidence/M14-vpcsc-denied.txt: 境界の外からの拒否と監査ログ
- docs/evidence/M14-cmek.txt: 暗号化設定の出力

### 関連する設計判断

- なし(第1部・第2部の ADR を参照)

### 注意点

- Vertex AI のパイプラインやカスタム学習は、Google 管理のテナントプロジェクトで動く部分がある。境界と CMEK の対象になる範囲を公式文書で確かめる。

## セクション完了の定義

- 全予測が記録され、精度の推移とずれの検査が自動で回る。
- 分布の変化を契機に、再学習から昇格まで人の承認だけで進む。劣化したモデルはプルリクエストにならない。
- ML のコードとイメージが CI と供給網を通る。
- 学習と推論が境界の中で、専用サービスアカウントと CMEK で動く。
