package rng

import (
	"crypto/sha256"
	"encoding/binary"
	"math/rand/v2"
)

// New は, シードと名前空間から決まる乱数列を返す.
// 名前空間を分けると, 片方の使い方を変えても, もう片方の列は変わらない(G1-R1).
func New(seed uint64, namespace string) *rand.Rand {
	h := sha256.New()
	var b [8]byte
	binary.BigEndian.PutUint64(b[:], seed)
	h.Write(b[:])
	h.Write([]byte(namespace))
	sum := h.Sum(nil)
	return rand.New(rand.NewPCG(
		binary.BigEndian.Uint64(sum[0:8]),
		binary.BigEndian.Uint64(sum[8:16]),
	))
}
