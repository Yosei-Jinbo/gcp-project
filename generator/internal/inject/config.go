package inject

import "time"

// Config は乱れの注入の設定. 今日は項目の定義だけで, 実装は Day 08(G6).
// 注入は名前空間 "inject/..." の乱数を使い, 元のイベント列を変えない(G1-R1).
type Config struct {
	DuplicateRate float64       // 同じ event_id で再送する割合
	ReorderWindow time.Duration // この幅の中で送る順番を入れ替える
	LateRate      float64       // 遅れて送る割合
	LateMax       time.Duration // 遅れの最大(課題では 10 分)
	SkewHotFlows  int           // 偏らせるフローの数
	SkewShare     float64       // そのフローが全体に占める割合
	InvalidRate   float64       // 不正なレコードの割合
	Bursts        []Burst       // マイクロバーストを起こす区間
}

type Burst struct {
	SwitchID   string
	Offset     time.Duration // --start からの経過時間
	Length     time.Duration
	QueueDepth int64 // バースト中のキュー長
}

// Baseline は乱れなし. 今日はこれだけを使う.
func Baseline() Config { return Config{} }
