package model

import (
	"cmp"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"fmt"
	"slices"
	"time"

	"github.com/google/uuid"
	"google.golang.org/protobuf/proto"

	s1 "github.com/Yosei-Jinbo/gcp-project/generator/internal/pb/s1"
	"github.com/Yosei-Jinbo/gcp-project/generator/internal/rng"
)

const SchemaVersion = 1

// event_id を作る UUIDv5 の名前空間. 固定の値(変えると全部の event_id が変わる).
var eventNS = uuid.MustParse("6f1c2a52-6b0e-4d3c-9a57-3c1e0f8b2d10")

type Config struct {
	Seed           uint64
	Start          time.Time     // 論理時計の開始. 実時間は使わない(G1-R2)
	Duration       time.Duration // 生成する範囲
	Hosts          int
	Switches       int
	FlowsPerMinute int
	MinFlowLen     time.Duration
	MaxFlowLen     time.Duration
	MinGap         time.Duration // フロー内のレコード間隔. セッションのしきい値(30 秒)より短くする
	MaxGap         time.Duration
}

func DefaultConfig(seed uint64, start time.Time, d time.Duration) Config {
	return Config{
		Seed: seed, Start: start, Duration: d,
		Hosts: 16, Switches: 4, FlowsPerMinute: 6,
		MinFlowLen: 30 * time.Second, MaxFlowLen: 3 * time.Minute,
		MinGap: 1 * time.Second, MaxGap: 5 * time.Second,
	}
}

type flow struct {
	id         string
	src, dst   int // ホストの番号
	sw         int
	srcPort    int32
	start, end int64 // マイクロ秒
}

func hostID(i int) string   { return fmt.Sprintf("host-%02d", i+1) }
func hostIP(i int) string   { return fmt.Sprintf("192.168.1.%d", 101+i) } // 擬似オンプレの範囲(N1)
func switchID(i int) string { return fmt.Sprintf("sw-%02d", i+1) }

// Generate は, 設定から決まる S1 のイベント列を, 時刻順に返す.
func Generate(cfg Config) []*s1.FlowRecord {
	startUs := cfg.Start.UnixMicro()
	endUs := startUs + cfg.Duration.Microseconds()

	// 1. フローの計画(名前空間 "flow")
	rf := rng.New(cfg.Seed, "flow")
	n := int(cfg.Duration.Minutes() * float64(cfg.FlowsPerMinute))
	flows := make([]flow, n)
	for i := range flows {
		src := rf.IntN(cfg.Hosts)
		dst := rf.IntN(cfg.Hosts - 1)
		if dst >= src {
			dst++ // 送信元と別のホストにする
		}
		start := startUs + rf.Int64N(cfg.Duration.Microseconds())
		length := cfg.MinFlowLen.Microseconds() +
			rf.Int64N((cfg.MaxFlowLen-cfg.MinFlowLen).Microseconds()+1)
		flows[i] = flow{
			id:      fmt.Sprintf("f-%05d", i+1),
			src:     src,
			dst:     dst,
			sw:      rf.IntN(cfg.Switches),
			srcPort: int32(49152 + rf.IntN(16384)),
			start:   start,
			end:     min(start+length, endUs),
		}
	}

	// 2. フローごとのレコード(名前空間 "record/<flow_id>". フローごとに乱数列を分ける)
	var recs []*s1.FlowRecord
	gapMin := cfg.MinGap.Microseconds()
	gapSpan := (cfg.MaxGap - cfg.MinGap).Microseconds()
	for _, f := range flows {
		rr := rng.New(cfg.Seed, "record/"+f.id)
		for t := f.start; t < f.end; t += gapMin + rr.Int64N(gapSpan+1) {
			q := rr.Int64N(512 << 10) // キュー長 0〜512 KiB
			var ecn int64
			if q > 256<<10 {
				ecn = rr.Int64N(50) + 1 // キューが半分を超えたら ECN のマークが付く
			}
			recs = append(recs, &s1.FlowRecord{
				EventTime:     proto.Int64(t),
				SrcIp:         proto.String(hostIP(f.src)),
				DstIp:         proto.String(hostIP(f.dst)),
				SrcPort:       proto.Int32(f.srcPort),
				DstPort:       proto.Int32(4791),
				Protocol:      proto.Int32(17),
				Bytes:         proto.Int64(1<<20 + rr.Int64N(63<<20)), // 1〜64 MiB
				EcnMarked:     proto.Int64(ecn),
				CnpCount:      proto.Int64(rr.Int64N(ecn + 1)),
				QueueDepth:    proto.Int64(q),
				HostId:        proto.String(hostID(f.src)),
				SwitchId:      proto.String(switchID(f.sw)),
				FlowId:        proto.String(f.id),
				SchemaVersion: proto.Int32(SchemaVersion),
			})
		}
	}

	// 3. 時刻順に並べ(同じ時刻は flow_id 順), 連番から event_id を決める(G1-R3)
	slices.SortFunc(recs, func(a, b *s1.FlowRecord) int {
		return cmp.Or(
			cmp.Compare(a.GetEventTime(), b.GetEventTime()),
			cmp.Compare(a.GetFlowId(), b.GetFlowId()),
		)
	})
	for i, r := range recs {
		r.EventId = proto.String(uuid.NewSHA1(eventNS, fmt.Appendf(nil, "%d/%d", cfg.Seed, i)).String())
	}
	return recs
}

// Digest は, イベント列の SHA-256 を返す(G1-R4).
// protojson ではなく, 決定的なバイナリ表現から計算する.
func Digest(recs []*s1.FlowRecord) string {
	h := sha256.New()
	opt := proto.MarshalOptions{Deterministic: true}
	var n [8]byte
	for _, r := range recs {
		b, err := opt.Marshal(r)
		if err != nil {
			panic(err) // 自分で作った値なので, 失敗するならコードの誤り
		}
		binary.BigEndian.PutUint64(n[:], uint64(len(b))) // 長さを先に書き, 区切りをはっきりさせる
		h.Write(n[:])
		h.Write(b)
	}
	return hex.EncodeToString(h.Sum(nil))
}
