package truth

import (
	"bufio"
	"cmp"
	"encoding/json"
	"maps"
	"os"
	"slices"
	"time"

	s1 "github.com/Yosei-Jinbo/gcp-project/generator/internal/pb/s1"
)

const tsLayout = "2006-01-02T15:04:05.000000Z" // BigQuery に読み込める形

// Fixed10s は truth/s1_fixed10s.jsonl の 1 行. キーは (window_start, flow_id).
type Fixed10s struct {
	WindowStart string `json:"window_start"`
	FlowID      string `json:"flow_id"`
	BytesSum    int64  `json:"bytes_sum"`
	Records     int64  `json:"records"`
}

func ComputeFixed10s(recs []*s1.FlowRecord) []Fixed10s {
	type key struct {
		w    int64
		flow string
	}
	type acc struct{ bytes, n int64 }

	wUs := (10 * time.Second).Microseconds()
	m := map[key]*acc{}
	for _, r := range recs {
		t := r.GetEventTime()
		k := key{t - t%wUs, r.GetFlowId()} // 属する 10 秒窓の開始時刻
		a := m[k]
		if a == nil {
			a = &acc{}
			m[k] = a
		}
		a.bytes += r.GetBytes()
		a.n++
	}

	// map の順は毎回変わるので, キーで並べてから出す
	keys := slices.Collect(maps.Keys(m))
	slices.SortFunc(keys, func(a, b key) int {
		return cmp.Or(cmp.Compare(a.w, b.w), cmp.Compare(a.flow, b.flow))
	})
	out := make([]Fixed10s, 0, len(keys))
	for _, k := range keys {
		out = append(out, Fixed10s{
			WindowStart: time.UnixMicro(k.w).UTC().Format(tsLayout),
			FlowID:      k.flow,
			BytesSum:    m[k].bytes,
			Records:     m[k].n,
		})
	}
	return out
}

// Manifest は truth/manifest.json(G7-R3).
type Manifest struct {
	Seed            uint64 `json:"seed"`
	Scenario        string `json:"scenario"`
	SchemaVersion   int    `json:"schema_version"`
	Start           string `json:"start"`
	Duration        string `json:"duration"`
	GeneratorCommit string `json:"generator_commit"`
	Events          int    `json:"events"`
	EventsDigest    string `json:"events_digest"`
}

// WriteJSONL は, 1 行に 1 件ずつ JSON を書く. encoding/json は項目の順が固定なので, 出力は毎回同じになる.
func WriteJSONL[T any](path string, rows []T) error {
	f, err := os.Create(path)
	if err != nil {
		return err
	}
	w := bufio.NewWriter(f)
	enc := json.NewEncoder(w)
	for _, r := range rows {
		if err := enc.Encode(r); err != nil {
			f.Close()
			return err
		}
	}
	if err := w.Flush(); err != nil {
		f.Close()
		return err
	}
	return f.Close()
}

func WriteManifest(path string, m Manifest) error {
	b, err := json.MarshalIndent(m, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(path, append(b, '\n'), 0o644)
}
