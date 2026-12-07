package sink

import (
	"context"
	"errors"
	"fmt"
	"os"

	"cloud.google.com/go/pubsub/v2"
	"google.golang.org/api/impersonate"
	"google.golang.org/api/option"
	"google.golang.org/protobuf/proto"

	s1 "github.com/Yosei-Jinbo/gcp-project/generator/internal/pb/s1"
)

type PubSubConfig struct {
	Project     string // トピックのあるプロジェクト
	Topic       string
	Impersonate string // 借用する SA. 空なら ADC のまま送る(VM では VM に付けた SA になる)
}

// PubSub は BINARY エンコードで publish する(トピックの schema_settings と合わせる).
type PubSub struct {
	client  *pubsub.Client
	pub     *pubsub.Publisher
	results []*pubsub.PublishResult
}

func NewPubSub(ctx context.Context, cfg PubSubConfig) (*PubSub, error) {
	var opts []option.ClientOption
	if cfg.Impersonate != "" {
		// 手元の ADC(ops@)を元に, SA の短命のトークンを発行してもらう. 鍵ファイルは使わない
		ts, err := impersonate.CredentialsTokenSource(ctx, impersonate.CredentialsConfig{
			TargetPrincipal: cfg.Impersonate,
			Scopes:          []string{"https://www.googleapis.com/auth/pubsub"},
		})
		if err != nil {
			return nil, fmt.Errorf("impersonate %s: %w", cfg.Impersonate, err)
		}
		opts = append(opts, option.WithTokenSource(ts))
	}
	c, err := pubsub.NewClient(ctx, cfg.Project, opts...)
	if err != nil {
		return nil, err
	}
	return &PubSub{client: c, pub: c.Publisher(cfg.Topic)}, nil
}

// Write は送信を予約するだけで, 結果は Close でまとめて待つ(1 件ずつ待つと遅い).
func (s *PubSub) Write(ctx context.Context, r *s1.FlowRecord) error {
	b, err := proto.Marshal(r)
	if err != nil {
		return err
	}
	s.results = append(s.results, s.pub.Publish(ctx, &pubsub.Message{Data: b}))
	return nil
}

// PublishBytes は 1 件を送り, 結果を待つ. 不正なメッセージの確認(badmsg)に使う.
func (s *PubSub) PublishBytes(ctx context.Context, b []byte) error {
	_, err := s.pub.Publish(ctx, &pubsub.Message{Data: b}).Get(ctx)
	return err
}

func (s *PubSub) Close() error {
	ctx := context.Background()
	ok, failed := 0, 0
	var firstErr error
	for _, res := range s.results {
		if _, err := res.Get(ctx); err != nil {
			failed++
			if firstErr == nil {
				firstErr = err
			}
			continue
		}
		ok++
	}
	s.pub.Stop()
	if len(s.results) > 0 {
		fmt.Fprintf(os.Stderr, "published=%d failed=%d\n", ok, failed) // raw テーブルの件数と比べる
	}
	return errors.Join(firstErr, s.client.Close())
}
