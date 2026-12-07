package sink

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"os"
	"path/filepath"

	"google.golang.org/protobuf/encoding/protojson"

	s1 "github.com/Yosei-Jinbo/gcp-project/generator/internal/pb/s1"
)

// Sink は出力先. ③ のあとで Pub/Sub 用を足す(G9).
type Sink interface {
	Write(ctx context.Context, r *s1.FlowRecord) error
	Close() error
}

// File は JSON Lines で書く. path が "-" なら標準出力.
type File struct {
	w   *bufio.Writer
	f   *os.File
	opt protojson.MarshalOptions
}

func NewFile(path string) (*File, error) {
	s := &File{opt: protojson.MarshalOptions{UseProtoNames: true}} // 項目名を event_id のような snake_case にする
	if path == "-" {
		s.w = bufio.NewWriter(os.Stdout)
		return s, nil
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return nil, err
	}
	f, err := os.Create(path)
	if err != nil {
		return nil, err
	}
	s.f, s.w = f, bufio.NewWriter(f)
	return s, nil
}

func (s *File) Write(_ context.Context, r *s1.FlowRecord) error {
	b, err := s.opt.Marshal(r)
	if err != nil {
		return err
	}
	// protojson は出力にわざと空白をランダムに入れる. Compact で取り除き, 毎回同じバイト列にする.
	var buf bytes.Buffer
	if err := json.Compact(&buf, b); err != nil {
		return err
	}
	buf.WriteByte('\n')
	_, err = s.w.Write(buf.Bytes())
	return err
}

func (s *File) Close() error {
	if err := s.w.Flush(); err != nil {
		return err
	}
	if s.f != nil {
		return s.f.Close()
	}
	return nil
}
