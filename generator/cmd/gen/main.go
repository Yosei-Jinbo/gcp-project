package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	"google.golang.org/protobuf/proto"

	"github.com/Yosei-Jinbo/gcp-project/generator/internal/model"
	"github.com/Yosei-Jinbo/gcp-project/generator/internal/sink"
	"github.com/Yosei-Jinbo/gcp-project/generator/internal/truth"
)

func main() {
	if len(os.Args) < 2 {
		fmt.Fprintln(os.Stderr, "usage: gen <run|truth|badmsg> [flags]")
		os.Exit(2)
	}
	var err error
	switch os.Args[1] {
	case "run":
		err = runCmd(os.Args[2:])
	case "truth":
		err = truthCmd(os.Args[2:])
	case "badmsg":
		err = badmsgCmd(os.Args[2:])
	default:
		err = fmt.Errorf("unknown subcommand %q", os.Args[1])
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "gen:", err)
		os.Exit(1)
	}
}

// run と truth に共通のフラグ. 同じ値を渡せば, 同じイベント列から計算される.
func commonFlags(fs *flag.FlagSet) func() (model.Config, error) {
	seed := fs.Uint64("seed", 42, "乱数のシード")
	start := fs.String("start", "2026-12-01T00:00:00Z", "イベント時刻の開始(RFC3339)")
	dur := fs.Duration("duration", 10*time.Minute, "生成する範囲")
	return func() (model.Config, error) {
		t, err := time.Parse(time.RFC3339, *start)
		if err != nil {
			return model.Config{}, fmt.Errorf("--start: %w", err)
		}
		if *dur <= 0 {
			return model.Config{}, errors.New("--duration は正の値にする")
		}
		return model.DefaultConfig(*seed, t.UTC(), *dur), nil
	}
}

func runCmd(args []string) error {
	fs := flag.NewFlagSet("run", flag.ExitOnError)
	cfgFn := commonFlags(fs)
	sinkKind := fs.String("sink", "file", "出力先: file か pubsub")
	psFn := pubsubFlags(fs)
	out := fs.String("out", "-", "file の出力先. - なら標準出力")
	dryRun := fs.Bool("dry-run", false, "出力しない")
	digest := fs.Bool("digest", false, "件数とダイジェストを標準エラーに出す")
	fs.Parse(args)

	cfg, err := cfgFn()
	if err != nil {
		return err
	}
	events := model.Generate(cfg)
	if *digest {
		fmt.Fprintf(os.Stderr, "events=%d digest=%s\n", len(events), model.Digest(events))
	}
	if *dryRun {
		return nil
	}

	var s sink.Sink
	switch *sinkKind {
	case "file":
		s, err = sink.NewFile(*out)
	case "pubsub":
		s, err = sink.NewPubSub(context.Background(), psFn())
	default:
		return fmt.Errorf("unknown sink %q", *sinkKind)
	}
	if err != nil {
		return err
	}
	ctx := context.Background()
	for _, e := range events {
		if err := s.Write(ctx, e); err != nil {
			s.Close()
			return err
		}
	}
	return s.Close()
}

func truthCmd(args []string) error {
	fs := flag.NewFlagSet("truth", flag.ExitOnError)
	cfgFn := commonFlags(fs)
	outDir := fs.String("out", "truth", "正解を書くディレクトリ")
	fs.Parse(args)

	cfg, err := cfgFn()
	if err != nil {
		return err
	}
	events := model.Generate(cfg)
	if err := os.MkdirAll(*outDir, 0o755); err != nil {
		return err
	}
	if err := truth.WriteJSONL(filepath.Join(*outDir, "s1_fixed10s.jsonl"), truth.ComputeFixed10s(events)); err != nil {
		return err
	}
	return truth.WriteManifest(filepath.Join(*outDir, "manifest.json"), truth.Manifest{
		Seed:            cfg.Seed,
		Scenario:        "baseline",
		SchemaVersion:   model.SchemaVersion,
		Start:           cfg.Start.Format(time.RFC3339),
		Duration:        cfg.Duration.String(),
		GeneratorCommit: gitCommit(),
		Events:          len(events),
		EventsDigest:    model.Digest(events),
	})
}

// 生成器のコミット. 取れなければ unknown.
func gitCommit() string {
	b, err := exec.Command("git", "rev-parse", "HEAD").Output()
	if err != nil {
		return "unknown"
	}
	return strings.TrimSpace(string(b))
}

// Pub/Sub の宛先のフラグ(run と badmsg で共通)
func pubsubFlags(fs *flag.FlagSet) func() sink.PubSubConfig {
	project := fs.String("project", "gtp-data-proc-aoyc", "トピックのあるプロジェクト")
	topic := fs.String("topic", "s1-flow-records", "トピック")
	sa := fs.String("impersonate", "sa-generator@gtp-data-proc-aoyc.iam.gserviceaccount.com",
		"借用する SA. 空にすると ADC のまま送る")
	return func() sink.PubSubConfig {
		return sink.PubSubConfig{Project: *project, Topic: *topic, Impersonate: *sa}
	}
}

// badmsgCmd は, スキーマに合わないメッセージを 1 件送り, 拒否されることを確かめる(Day 03 の完了条件 3).
func badmsgCmd(args []string) error {
	fs := flag.NewFlagSet("badmsg", flag.ExitOnError)
	psFn := pubsubFlags(fs)
	kind := fs.String("kind", "missing-field", "missing-field(必須の event_id を欠く) か garbage(protobuf でないバイト列)")
	fs.Parse(args)

	var data []byte
	switch *kind {
	case "missing-field":
		r := model.Generate(model.DefaultConfig(1, time.Unix(0, 0).UTC(), time.Minute))[0]
		r.EventId = nil
		b, err := proto.MarshalOptions{AllowPartial: true}.Marshal(r) // 必須の欠落を許して作る
		if err != nil {
			return err
		}
		data = b
	case "garbage":
		data = []byte("hello")
	default:
		return fmt.Errorf("unknown kind %q", *kind)
	}

	ctx := context.Background()
	s, err := sink.NewPubSub(ctx, psFn())
	if err != nil {
		return err
	}
	defer s.Close()
	if err := s.PublishBytes(ctx, data); err != nil {
		fmt.Printf("拒否された(期待どおり): %v\n", err)
		return nil
	}
	return errors.New("拒否されなかった. トピックのスキーマ設定を確かめる")
}
