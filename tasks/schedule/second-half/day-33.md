# Day 33 — Beam と Dataform の CI、特徴量の二重計算

- 目安日: 2027-01-23(土) / 後半第1週(区切り1) / 約5h
- 系統: D(第5部)約2.5h・E(第6部)約2.5h
- 次の関門: 関門6(2027-02-15)まであと10作業日(今日を含む)
- 配送ルール: 配送経路(E1〜E5)の開通前。手元からの apply は Day 38 までの暫定とし、変更はできるだけプルリクエストで入れる。

## 今日のゴール

Beam の単体テストで遅延と重複を再現し、Dataform のコンパイルとドライランを CI に入れる。ML 側は同じ特徴量を BigQuery と Dataflow の両方で計算し、一致を自動で検査する。

## 作業

### 系統D: E2 CI(参照: [01-repo-ci.md](../../part5-devops/01-repo-ci.md))

- [ ] Beam の単体テストを TestStream で書く。重複、順序の入れ替え、許容遅延内と許容遅延外の遅れを含め、D8 と D9 の集計が正しいことを確かめる
- [ ] Beam のテストを pipelines/ の変更で走るジョブにする
- [ ] Dataform: dataform compile と、プルリクエスト用データセットへのドライラン(--dry-run)をジョブにする
- [ ] 4種類の検査がすべて ci-gate に集約されていることを確かめ、必須チェックの一覧を docs/evidence/ に残す

### 系統E: M2 特徴量の二重計算の一致(参照: [01-features-data.md](../../part6-ml/01-features-data.md))

- [ ] 特徴量の計算をバッチ(BigQuery の SQL)とストリーム(Dataflow)で書く。窓の境界、遅延データの扱いを両方でそろえる
- [ ] 生成器のシードを固定した同じ入力で両方を計算し、キーと時刻で突き合わせる比較ジョブを書く
- [ ] 許容する差(浮動小数の誤差)を決め、超えたら失敗にする
- [ ] 比較ジョブを Dataform のアサーションか ml/tests/ の自動テストにする

## 今日作るもの

| パス / リソース | 内容 |
| --- | --- |
| pipelines/**/test_*.py または *Test.java | TestStream による遅延と重複のテスト |
| .github/workflows/ci.yml | Beam と Dataform のジョブ |
| ml/features/stream/ | Dataflow 側の特徴量計算 |
| ml/tests/test_feature_parity.py | バッチとストリームの一致検査 |

## 完了条件

- [ ] 集計を壊す変更(重複排除を外す)を入れると Beam のテストが落ちる
- [ ] Dataform の参照先を間違えるとドライランが落ちる
- [ ] バッチとストリームの特徴量が、固定シードの入力で許容差内に一致する

## 終了時の片付け

- Dataflow のストリーミングジョブをドレインし、GKE の各ノードプールを0台にする([費用の管理](../../00-common/04-cost-management.md))
- 特徴量比較で起動した Dataflow ジョブを止める

## 詰まったとき

- TestStream のウォーターマーク操作で詰まったら、系統E の比較ジョブに移る
- ストリーム側の特徴量が合わなければ、系統D の Dataform ジョブを先に仕上げる
