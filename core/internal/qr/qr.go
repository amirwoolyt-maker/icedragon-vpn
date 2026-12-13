// Package qr implements pure-Go ISO/IEC 18004 QR Code encoding (versions 1..20)
// and image decoding (PNG/JPEG/GIF) with Reed-Solomon error correction and zero
// external dependencies.
package qr

import (
	"bytes"
	"errors"
	"fmt"
	"image"
	"image/color"
	_ "image/gif"
	_ "image/jpeg"
	"image/png"
	"math"
	"sort"
	"strings"
)

// ECCLevel identifies a QR error correction level.
type ECCLevel int

const (
	ECCL ECCLevel = 0 // ~7% (format bits 01)
	ECCM ECCLevel = 1 // ~15% (format bits 00)
	ECCQ ECCLevel = 2 // ~25% (format bits 11)
	ECCH ECCLevel = 3 // ~30% (format bits 10)
)

// Format info 2-bit ECC indicators per ISO 18004: L=1, M=0, Q=3, H=2.
var eccToFormatBits = [4]int{1, 0, 3, 2}
var formatBitsToECC = [4]ECCLevel{ECCM, ECCL, ECCH, ECCQ}

// Matrix represents a rendered QR code grid (true = dark module).
type Matrix struct {
	Size    int
	Modules [][]bool
}

// ToPNG encodes the QR matrix into a crisp black-on-white PNG image with quiet zone.
func (m *Matrix) ToPNG(scale, quiet int) ([]byte, error) {
	if m == nil || m.Size <= 0 {
		return nil, errors.New("qr: empty matrix")
	}
	if scale <= 0 {
		scale = 6
	}
	if quiet < 0 {
		quiet = 4
	}
	total := (m.Size + 2*quiet) * scale
	img := image.NewGray(image.Rect(0, 0, total, total))
	for y := 0; y < total; y++ {
		for x := 0; x < total; x++ {
			img.SetGray(x, y, color.Gray{Y: 255})
		}
	}
	for r := 0; r < m.Size; r++ {
		for c := 0; c < m.Size; c++ {
			if !m.Modules[r][c] {
				continue
			}
			y0 := (r + quiet) * scale
			x0 := (c + quiet) * scale
			for dy := 0; dy < scale; dy++ {
				for dx := 0; dx < scale; dx++ {
					img.SetGray(x0+dx, y0+dy, color.Gray{Y: 0})
				}
			}
		}
	}
	var buf bytes.Buffer
	if err := png.Encode(&buf, img); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}

// ISO/IEC 18004 Table E.1 alignment pattern center coordinates (Versions 2..20).
var alignmentPositions = map[int][]int{
	1:  nil,
	2:  {6, 18},
	3:  {6, 22},
	4:  {6, 26},
	5:  {6, 30},
	6:  {6, 34},
	7:  {6, 22, 38},
	8:  {6, 24, 42},
	9:  {6, 26, 46},
	10: {6, 28, 50},
	11: {6, 30, 54},
	12: {6, 32, 58},
	13: {6, 34, 62},
	14: {6, 26, 46, 66},
	15: {6, 26, 48, 70},
	16: {6, 26, 50, 74},
	17: {6, 30, 54, 78},
	18: {6, 30, 56, 82},
	19: {6, 30, 58, 86},
	20: {6, 34, 62, 90},
}

type rsSpec struct {
	ecPerBlock int
	g1Blocks   int
	g1Data     int
	g2Blocks   int
	g2Data     int
}

func (s rsSpec) totalDataBytes() int {
	return s.g1Blocks*s.g1Data + s.g2Blocks*s.g2Data
}

func (s rsSpec) totalBlocks() int {
	return s.g1Blocks + s.g2Blocks
}

// ISO/IEC 18004 Table 9 Error Correction Characteristics for Versions 1..20 (L, M, Q, H).
var rsTable = [21][4]rsSpec{
	{}, // 0 unused
	{ // V1 (26)
		{7, 1, 19, 0, 0}, {10, 1, 16, 0, 0}, {13, 1, 13, 0, 0}, {17, 1, 9, 0, 0},
	},
	{ // V2 (44)
		{10, 1, 34, 0, 0}, {16, 1, 28, 0, 0}, {22, 1, 22, 0, 0}, {28, 1, 16, 0, 0},
	},
	{ // V3 (70)
		{15, 1, 55, 0, 0}, {26, 1, 44, 0, 0}, {18, 2, 17, 0, 0}, {22, 2, 13, 0, 0},
	},
	{ // V4 (100)
		{20, 1, 80, 0, 0}, {18, 2, 32, 0, 0}, {26, 2, 24, 0, 0}, {16, 4, 9, 0, 0},
	},
	{ // V5 (134)
		{26, 1, 108, 0, 0}, {24, 2, 43, 0, 0}, {18, 2, 15, 2, 16}, {22, 2, 11, 2, 12},
	},
	{ // V6 (172)
		{18, 2, 68, 0, 0}, {16, 4, 27, 0, 0}, {24, 4, 19, 0, 0}, {28, 4, 15, 0, 0},
	},
	{ // V7 (196)
		{20, 2, 78, 0, 0}, {18, 4, 31, 0, 0}, {18, 2, 14, 4, 15}, {26, 4, 13, 1, 14},
	},
	{ // V8 (242)
		{24, 2, 97, 0, 0}, {22, 2, 38, 2, 39}, {22, 4, 18, 2, 19}, {26, 4, 14, 2, 15},
	},
	{ // V9 (292)
		{30, 2, 116, 0, 0}, {22, 3, 36, 2, 37}, {20, 4, 16, 4, 17}, {24, 4, 12, 4, 13},
	},
	{ // V10 (346)
		{18, 2, 68, 2, 69}, {26, 4, 43, 1, 44}, {24, 6, 19, 2, 20}, {28, 6, 15, 2, 16},
	},
	{ // V11 (404)
		{20, 4, 81, 0, 0}, {30, 1, 50, 4, 51}, {28, 4, 22, 4, 23}, {24, 3, 12, 8, 13},
	},
	{ // V12 (466)
		{24, 2, 92, 2, 93}, {22, 6, 36, 2, 37}, {26, 4, 20, 6, 21}, {28, 7, 14, 4, 15},
	},
	{ // V13 (532)
		{26, 4, 107, 0, 0}, {22, 8, 37, 1, 38}, {24, 8, 20, 4, 21}, {22, 12, 11, 4, 12},
	},
	{ // V14 (581)
		{30, 3, 115, 1, 116}, {24, 4, 40, 5, 41}, {20, 11, 16, 5, 17}, {24, 11, 12, 5, 13},
	},
	{ // V15 (655)
		{22, 5, 87, 1, 88}, {24, 5, 41, 5, 42}, {30, 5, 24, 7, 25}, {24, 11, 12, 7, 13},
	},
	{ // V16 (733)
		{24, 5, 98, 1, 99}, {28, 7, 45, 3, 46}, {24, 15, 19, 2, 20}, {30, 3, 15, 13, 16},
	},
	{ // V17 (815)
		{28, 1, 107, 5, 108}, {28, 10, 46, 1, 47}, {28, 1, 22, 15, 23}, {28, 2, 14, 17, 15},
	},
	{ // V18 (901)
		{30, 5, 120, 1, 121}, {26, 9, 43, 4, 44}, {28, 17, 22, 1, 23}, {28, 2, 14, 19, 15},
	},
	{ // V19 (991)
		{28, 3, 113, 4, 114}, {26, 3, 44, 11, 45}, {26, 17, 21, 4, 22}, {26, 9, 13, 16, 14},
	},
	{ // V20 (1085)
		{28, 3, 107, 5, 108}, {26, 3, 41, 13, 42}, {30, 15, 24, 5, 25}, {28, 15, 15, 10, 16},
	},
}

// --- GF(256) with primitive polynomial x^8 + x^4 + x^3 + x^2 + 1 (0x11d) ---
var gfExp [512]byte
var gfLog [256]int

func init() {
	x := 1
	for i := 0; i < 255; i++ {
		gfExp[i] = byte(x)
		gfExp[i+255] = byte(x)
		gfLog[x] = i
		x <<= 1
		if x >= 256 {
			x ^= 0x11d
		}
	}
}

func gfMul(a, b byte) byte {
	if a == 0 || b == 0 {
		return 0
	}
	return gfExp[gfLog[a]+gfLog[b]]
}

func gfDiv(a, b byte) byte {
	if a == 0 || b == 0 {
		return 0
	}
	return gfExp[(gfLog[a]+255-gfLog[b])%255]
}

func gfPow(a byte, n int) byte {
	if a == 0 {
		return 0
	}
	if n == 0 {
		return 1
	}
	return gfExp[(gfLog[a]*n)%255]
}

func gfInv(a byte) byte {
	if a == 0 {
		return 0
	}
	return gfExp[255-gfLog[a]]
}

func rsEncode(data []byte, ecLen int) []byte {
	gen := []byte{1}
	for i := 0; i < ecLen; i++ {
		next := make([]byte, len(gen)+1)
		root := gfExp[i]
		for j, g := range gen {
			next[j] ^= g
			next[j+1] ^= gfMul(g, root)
		}
		gen = next
	}
	rem := make([]byte, len(data)+ecLen)
	copy(rem, data)
	for i := 0; i < len(data); i++ {
		coef := rem[i]
		if coef == 0 {
			continue
		}
		for j := 0; j < len(gen); j++ {
			rem[i+j] ^= gfMul(gen[j], coef)
		}
	}
	return rem[len(data):]
}

func rsDecode(block []byte, ecLen int) ([]byte, error) {
	n := len(block)
	synd := make([]byte, ecLen)
	hasErr := false
	for i := 0; i < ecLen; i++ {
		var s byte
		alpha := gfExp[i]
		for _, b := range block {
			s = gfMul(s, alpha) ^ b
		}
		synd[i] = s
		if s != 0 {
			hasErr = true
		}
	}
	if !hasErr {
		return block[:n-ecLen], nil
	}

	// Berlekamp-Massey for error locator polynomial C(x), L = degree
	C := make([]byte, ecLen+1)
	B := make([]byte, ecLen+1)
	C[0] = 1
	B[0] = 1
	L := 0
	m := 1
	bCoef := byte(1)
	for step := 0; step < ecLen; step++ {
		d := synd[step]
		for i := 1; i <= L; i++ {
			d ^= gfMul(C[i], synd[step-i])
		}
		if d == 0 {
			m++
			continue
		}
		T := make([]byte, len(C))
		copy(T, C)
		scale := gfDiv(d, bCoef)
		for i := 0; i+m <= ecLen; i++ {
			C[i+m] ^= gfMul(scale, B[i])
		}
		if 2*L <= step {
			L = step + 1 - L
			B = T
			bCoef = d
			m = 1
		} else {
			m++
		}
	}
	if L*2 > ecLen {
		return nil, errors.New("qr: uncorrectable RS errors")
	}

	// Chien search: find roots X_k^{-1} -> position idx = n - 1 - log(X_k)
	var errPos []int
	var errX []byte
	for i := 0; i < 255; i++ {
		invX := gfExp[i]
		val := C[0]
		for j := 1; j <= L; j++ {
			val ^= gfMul(C[j], gfPow(invX, j))
		}
		if val == 0 {
			pos := n - 1 - ((255 - i) % 255)
			if i == 0 {
				pos = n - 1
			}
			if pos < 0 || pos >= n {
				return nil, errors.New("qr: error locator out of block range")
			}
			errPos = append(errPos, pos)
			errX = append(errX, gfInv(invX))
		}
	}
	if len(errPos) != L {
		return nil, errors.New("qr: RS error count mismatch")
	}

	// Omega(x) = S(x) * C(x) mod x^ecLen
	omega := make([]byte, ecLen)
	for i := 0; i < ecLen; i++ {
		for j := 0; j <= L && i+j < ecLen; j++ {
			omega[i+j] ^= gfMul(synd[i], C[j])
		}
	}

	// Forney algorithm
	out := append([]byte(nil), block...)
	for idx, pos := range errPos {
		x := errX[idx]
		xInv := gfInv(x)
		// num = x * Omega(xInv) (actually since root index starts alpha^0: Y_k = X_k * Omega(X_k^-1) / C'(X_k^-1))
		var num byte
		pow := byte(1)
		for j := 0; j < ecLen; j++ {
			num ^= gfMul(omega[j], pow)
			pow = gfMul(pow, xInv)
		}
		var den byte
		for j := 1; j <= L; j += 2 {
			den ^= gfMul(C[j], gfPow(xInv, j-1))
		}
		if den == 0 {
			return nil, errors.New("qr: zero Forney denominator")
		}
		mag := gfMul(x, gfDiv(num, den))
		out[pos] ^= mag
	}

	// Re-verify syndromes == 0
	for i := 0; i < ecLen; i++ {
		var s byte
		alpha := gfExp[i]
		for _, b := range out {
			s = gfMul(s, alpha) ^ b
		}
		if s != 0 {
			return nil, errors.New("qr: RS correction verification failed")
		}
	}
	return out[:n-ecLen], nil
}

// --- Encoder ---

func charCountBitsByte(version int) int {
	if version <= 9 {
		return 8
	}
	return 16
}

func functionMask(version int) (dim int, isFunc [][]bool, base [][]bool) {
	dim = 17 + 4*version
	isFunc = make([][]bool, dim)
	base = make([][]bool, dim)
	for r := 0; r < dim; r++ {
		isFunc[r] = make([]bool, dim)
		base[r] = make([]bool, dim)
	}
	placeFinder := func(r0, c0 int) {
		for dr := -1; dr <= 7; dr++ {
			for dc := -1; dc <= 7; dc++ {
				r, c := r0+dr, c0+dc
				if r < 0 || r >= dim || c < 0 || c >= dim {
					continue
				}
				isFunc[r][c] = true
				if dr >= 0 && dr <= 6 && dc >= 0 && dc <= 6 {
					dark := dr == 0 || dr == 6 || dc == 0 || dc == 6 || (dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4)
					base[r][c] = dark
				}
			}
		}
	}
	placeFinder(0, 0)
	placeFinder(0, dim-7)
	placeFinder(dim-7, 0)

	// Timing patterns
	for i := 8; i < dim-8; i++ {
		isFunc[6][i] = true
		base[6][i] = i%2 == 0
		isFunc[i][6] = true
		base[i][6] = i%2 == 0
	}

	// Alignment patterns
	pos := alignmentPositions[version]
	for _, r := range pos {
		for _, c := range pos {
			if (r <= 8 && c <= 8) || (r <= 8 && c >= dim-9) || (r >= dim-9 && c <= 8) {
				continue
			}
			for dr := -2; dr <= 2; dr++ {
				for dc := -2; dc <= 2; dc++ {
					isFunc[r+dr][c+dc] = true
					ar, ac := dr, dc
					if ar < 0 {
						ar = -ar
					}
					if ac < 0 {
						ac = -ac
					}
					d := ar
					if ac > d {
						d = ac
					}
					base[r+dr][c+dc] = d == 0 || d == 2
				}
			}
		}
	}

	// Dark module + format reservation
	isFunc[4*version+9][8] = true
	base[4*version+9][8] = true
	for i := 0; i <= 8; i++ {
		if i != 6 {
			isFunc[8][i] = true
			isFunc[i][8] = true
		}
		if i < 8 {
			isFunc[8][dim-1-i] = true
			isFunc[dim-1-i][8] = true
		}
	}
	// Version info reservation (version >= 7)
	if version >= 7 {
		for i := 0; i < 6; i++ {
			for j := 0; j < 3; j++ {
				isFunc[i][dim-11+j] = true
				isFunc[dim-11+j][i] = true
			}
		}
	}
	return dim, isFunc, base
}

func formatBCH(ecc ECCLevel, mask int) int {
	data := (eccToFormatBits[ecc] << 3) | (mask & 7)
	rem := data << 10
	for i := 14; i >= 10; i-- {
		if (rem & (1 << i)) != 0 {
			rem ^= 0x537 << (i - 10)
		}
	}
	return ((data << 10) | rem) ^ 0x5412
}

func versionBCH(version int) int {
	rem := version << 12
	for i := 17; i >= 12; i-- {
		if (rem & (1 << i)) != 0 {
			rem ^= 0x1f25 << (i - 12)
		}
	}
	return (version << 12) | rem
}

func applyFormatAndVersion(mod [][]bool, version int, ecc ECCLevel, mask int) {
	dim := len(mod)
	fmtBits := formatBCH(ecc, mask)
	for i := 0; i <= 5; i++ {
		mod[8][i] = ((fmtBits >> i) & 1) != 0
	}
	for i := 0; i <= 6; i++ {
		mod[dim-1-i][8] = ((fmtBits >> i) & 1) != 0
	}
	mod[8][7] = ((fmtBits >> 6) & 1) != 0
	mod[8][8] = ((fmtBits >> 7) & 1) != 0
	mod[7][8] = ((fmtBits >> 8) & 1) != 0
	for i := 9; i < 15; i++ {
		mod[14-i][8] = ((fmtBits >> i) & 1) != 0
	}
	for i := 7; i < 15; i++ {
		mod[8][dim-15+i] = ((fmtBits >> i) & 1) != 0
	}
	if version >= 7 {
		vBits := versionBCH(version)
		for i := 0; i < 18; i++ {
			bit := ((vBits >> i) & 1) != 0
			r, c := i/3, dim-11+(i%3)
			mod[r][c] = bit
			mod[c][r] = bit
		}
	}
}

func maskBit(mask, r, c int) bool {
	switch mask {
	case 0:
		return (r+c)%2 == 0
	case 1:
		return r%2 == 0
	case 2:
		return c%3 == 0
	case 3:
		return (r+c)%3 == 0
	case 4:
		return (r/2+c/3)%2 == 0
	case 5:
		return (r*c)%2+(r*c)%3 == 0
	case 6:
		return ((r*c)%2+(r*c)%3)%2 == 0
	case 7:
		return ((r+c)%2+(r*c)%3)%2 == 0
	default:
		return false
	}
}

// Encode creates a Byte-mode QR Matrix for text at the given error correction level.
func Encode(text string, ecc ECCLevel) (*Matrix, error) {
	raw := []byte(text)
	var version int
	var spec rsSpec
	for v := 1; v <= 20; v++ {
		s := rsTable[v][ecc]
		neededBits := 4 + charCountBitsByte(v) + len(raw)*8
		if neededBits <= s.totalDataBytes()*8 {
			version = v
			spec = s
			break
		}
	}
	if version == 0 {
		return nil, fmt.Errorf("qr: payload too large (%d bytes)", len(raw))
	}

	// Build data bit stream
	capBits := spec.totalDataBytes() * 8
	bits := make([]bool, 0, capBits)
	appendBits := func(val, count int) {
		for i := count - 1; i >= 0; i-- {
			bits = append(bits, ((val>>i)&1) != 0)
		}
	}
	appendBits(0x4, 4) // Byte mode
	appendBits(len(raw), charCountBitsByte(version))
	for _, b := range raw {
		appendBits(int(b), 8)
	}
	termLen := 4
	if capBits-len(bits) < termLen {
		termLen = capBits - len(bits)
	}
	appendBits(0, termLen)
	for len(bits)%8 != 0 {
		bits = append(bits, false)
	}
	padBytes := [2]int{0xec, 0x11}
	for pIdx := 0; len(bits) < capBits; pIdx++ {
		appendBits(padBytes[pIdx%2], 8)
	}

	dataBytes := make([]byte, spec.totalDataBytes())
	for i := range dataBytes {
		var b byte
		for k := 0; k < 8; k++ {
			if bits[i*8+k] {
				b |= 1 << (7 - k)
			}
		}
		dataBytes[i] = b
	}

	// Split blocks & compute RS ECC
	totalBlocks := spec.totalBlocks()
	dataBlocks := make([][]byte, totalBlocks)
	ecBlocks := make([][]byte, totalBlocks)
	offset := 0
	for b := 0; b < totalBlocks; b++ {
		dLen := spec.g1Data
		if b >= spec.g1Blocks {
			dLen = spec.g2Data
		}
		chunk := dataBytes[offset : offset+dLen]
		offset += dLen
		dataBlocks[b] = chunk
		ecBlocks[b] = rsEncode(chunk, spec.ecPerBlock)
	}

	// Interleave data then ECC
	var finalBytes []byte
	maxDataLen := spec.g1Data
	if spec.g2Data > maxDataLen {
		maxDataLen = spec.g2Data
	}
	for i := 0; i < maxDataLen; i++ {
		for b := 0; b < totalBlocks; b++ {
			if i < len(dataBlocks[b]) {
				finalBytes = append(finalBytes, dataBlocks[b][i])
			}
		}
	}
	for i := 0; i < spec.ecPerBlock; i++ {
		for b := 0; b < totalBlocks; b++ {
			finalBytes = append(finalBytes, ecBlocks[b][i])
		}
	}

	dim, isFunc, base := functionMask(version)
	// Place data bits in zig-zag
	bitPos := 0
	totalCodeBits := len(finalBytes) * 8
	upward := true
	for col := dim - 1; col >= 1; col -= 2 {
		if col == 6 {
			col = 5
		}
		for step := 0; step < dim; step++ {
			r := step
			if upward {
				r = dim - 1 - step
			}
			for dx := 0; dx < 2; dx++ {
				c := col - dx
				if isFunc[r][c] {
					continue
				}
				bit := false
				if bitPos < totalCodeBits {
					bit = ((finalBytes[bitPos/8] >> (7 - (bitPos % 8))) & 1) != 0
				}
				base[r][c] = bit
				bitPos++
			}
		}
		upward = !upward
	}

	bestMask := 0
	bestScore := math.MaxInt
	var bestGrid [][]bool
	for mask := 0; mask < 8; mask++ {
		grid := make([][]bool, dim)
		for r := 0; r < dim; r++ {
			grid[r] = make([]bool, dim)
			for c := 0; c < dim; c++ {
				v := base[r][c]
				if !isFunc[r][c] && maskBit(mask, r, c) {
					v = !v
				}
				grid[r][c] = v
			}
		}
		applyFormatAndVersion(grid, version, ecc, mask)
		score := penaltyScore(grid)
		if score < bestScore {
			bestScore = score
			bestMask = mask
			bestGrid = grid
		}
	}
	_ = bestMask
	return &Matrix{Size: dim, Modules: bestGrid}, nil
}

func penaltyScore(g [][]bool) int {
	n := len(g)
	score := 0
	// N1: 5+ consecutive same color
	for r := 0; r < n; r++ {
		run := 1
		for c := 1; c < n; c++ {
			if g[r][c] == g[r][c-1] {
				run++
				if run == 5 {
					score += 3
				} else if run > 5 {
					score++
				}
			} else {
				run = 1
			}
		}
	}
	for c := 0; c < n; c++ {
		run := 1
		for r := 1; r < n; r++ {
			if g[r][c] == g[r-1][c] {
				run++
				if run == 5 {
					score += 3
				} else if run > 5 {
					score++
				}
			} else {
				run = 1
			}
		}
	}
	// N2: 2x2 blocks
	for r := 0; r < n-1; r++ {
		for c := 0; c < n-1; c++ {
			v := g[r][c]
			if g[r][c+1] == v && g[r+1][c] == v && g[r+1][c+1] == v {
				score += 3
			}
		}
	}
	// N3 & N4 simplified penalty
	dark := 0
	for r := 0; r < n; r++ {
		for c := 0; c < n; c++ {
			if g[r][c] {
				dark++
			}
		}
	}
	pct := (dark * 100) / (n * n)
	diff := pct - 50
	if diff < 0 {
		diff = -diff
	}
	score += (diff / 5) * 10
	return score
}

// --- Decoder ---

// DecodeImage locates and decodes a QR code inside PNG/JPEG/GIF image bytes.
func DecodeImage(data []byte) (string, error) {
	if len(data) == 0 {
		return "", errors.New("qr: empty image data")
	}
	img, _, err := image.Decode(bytes.NewReader(data))
	if err != nil {
		return "", fmt.Errorf("qr: decode image: %w", err)
	}
	b := img.Bounds()
	w, h := b.Dx(), b.Dy()
	if w < 21 || h < 21 {
		return "", errors.New("qr: image too small")
	}
	// Downscale very large photos cleanly to keep scanning <50ms.
	step := 1
	maxSide := w
	if h > maxSide {
		maxSide = h
	}
	for maxSide/step > 1000 {
		step++
	}
	gw, gh := w/step, h/step
	gray := make([]uint8, gw*gh)
	for y := 0; y < gh; y++ {
		for x := 0; x < gw; x++ {
			r32, g32, b32, _ := img.At(b.Min.X+x*step, b.Min.Y+y*step).RGBA()
			lum := (299*(r32>>8) + 587*(g32>>8) + 114*(b32>>8)) / 1000
			if lum > 255 {
				lum = 255
			}
			gray[y*gw+x] = uint8(lum)
		}
	}

	// Try both Otsu global threshold (best for crisp generated screenshots) and
	// adaptive integral-image local threshold (best for real camera lighting).
	binOtsu := binarizeOtsu(gray, gw, gh)
	if out, err := decodeBinary(binOtsu, gw, gh); err == nil {
		return out, nil
	}
	binAdapt := binarizeAdaptive(gray, gw, gh)
	if out, err := decodeBinary(binAdapt, gw, gh); err == nil {
		return out, nil
	} else {
		return "", err
	}
}

func binarizeOtsu(gray []uint8, w, h int) []bool {
	var hist [256]int
	for _, v := range gray {
		hist[v]++
	}
	total := w * h
	var sum float64
	for i := 0; i < 256; i++ {
		sum += float64(i) * float64(hist[i])
	}
	var sumB, wB, wF, maxVar float64
	thresh := 127
	for t := 0; t < 256; t++ {
		wB += float64(hist[t])
		if wB == 0 {
			continue
		}
		wF = float64(total) - wB
		if wF == 0 {
			break
		}
		sumB += float64(t) * float64(hist[t])
		mB := sumB / wB
		mF := (sum - sumB) / wF
		varBetween := wB * wF * (mB - mF) * (mB - mF)
		if varBetween > maxVar {
			maxVar = varBetween
			thresh = t
		}
	}
	out := make([]bool, len(gray))
	for i, v := range gray {
		out[i] = int(v) <= thresh
	}
	return out
}

func binarizeAdaptive(gray []uint8, w, h int) []bool {
	integ := make([]uint64, (w+1)*(h+1))
	for y := 0; y < h; y++ {
		var rowSum uint64
		for x := 0; x < w; x++ {
			rowSum += uint64(gray[y*w+x])
			integ[(y+1)*(w+1)+(x+1)] = integ[y*(w+1)+(x+1)] + rowSum
		}
	}
	radius := w / 16
	if radius < 8 {
		radius = 8
	}
	out := make([]bool, w*h)
	for y := 0; y < h; y++ {
		y0 := y - radius
		if y0 < 0 {
			y0 = 0
		}
		y1 := y + radius
		if y1 >= h {
			y1 = h - 1
		}
		for x := 0; x < w; x++ {
			x0 := x - radius
			if x0 < 0 {
				x0 = 0
			}
			x1 := x + radius
			if x1 >= w {
				x1 = w - 1
			}
			area := uint64((x1 - x0 + 1) * (y1 - y0 + 1))
			sum := integ[(y1+1)*(w+1)+(x1+1)] - integ[y0*(w+1)+(x1+1)] - integ[(y1+1)*(w+1)+x0] + integ[y0*(w+1)+x0]
			out[y*w+x] = uint64(gray[y*w+x])*area*100 < sum*88
		}
	}
	return out
}

type finderCluster struct {
	x, y    float64
	modSize float64
	count   int
}

func matchesFinderRatio(s [5]int) bool {
	total := s[0] + s[1] + s[2] + s[3] + s[4]
	if total < 7 {
		return false
	}
	mod := float64(total) / 7.0
	tol := mod * 0.55
	ok := func(val, expected float64) bool {
		return math.Abs(val-expected) <= tol
	}
	return ok(float64(s[0]), mod) &&
		ok(float64(s[1]), mod) &&
		ok(float64(s[2]), 3.0*mod) &&
		ok(float64(s[3]), mod) &&
		ok(float64(s[4]), mod)
}

func checkVerticalFinder(bin []bool, w, h int, cx, y int, estMod float64) (float64, bool) {
	maxRun := int(estMod*4) + 4
	runAt := func(px, py, dy int) int {
		want := bin[py*w+px]
		cnt := 0
		for py >= 0 && py < h && bin[py*w+px] == want && cnt <= maxRun {
			cnt++
			py += dy
		}
		return cnt
	}
	if !bin[y*w+cx] {
		return 0, false
	}
	// Walk center dark module up and down
	yTop := y
	for yTop > 0 && bin[(yTop-1)*w+cx] {
		yTop--
	}
	yBot := y
	for yBot+1 < h && bin[(yBot+1)*w+cx] {
		yBot++
	}
	c2 := yBot - yTop + 1
	if yTop == 0 || yBot+1 >= h {
		return 0, false
	}
	c1 := runAt(cx, yTop-1, -1)
	if yTop-1-c1 < 0 {
		return 0, false
	}
	c0 := runAt(cx, yTop-1-c1, -1)
	c3 := runAt(cx, yBot+1, 1)
	if yBot+1+c3 >= h {
		return 0, false
	}
	c4 := runAt(cx, yBot+1+c3, 1)
	s := [5]int{c0, c1, c2, c3, c4}
	if !matchesFinderRatio(s) {
		return 0, false
	}
	cy := float64(yBot+1+c3+c4) - float64(c4+c3) - float64(c2)/2.0
	return cy, true
}

func findFinderPatterns(bin []bool, w, h int) []finderCluster {
	var clusters []finderCluster
	stride := 2
	if h < 120 {
		stride = 1
	}
	for y := 0; y < h; y += stride {
		var s [5]int
		state := 0 // looking for dark runs at even indices 0,2,4
		for x := 0; x < w; x++ {
			dark := bin[y*w+x]
			if dark {
				if (state & 1) == 1 {
					state++
				}
				s[state]++
			} else {
				if (state & 1) == 0 {
					if state == 4 {
						if matchesFinderRatio(s) {
							total := s[0] + s[1] + s[2] + s[3] + s[4]
							mod := float64(total) / 7.0
							cx := float64(x) - float64(s[4]+s[3]) - float64(s[2])/2.0
							if cxi := int(math.Round(cx)); cxi >= 0 && cxi < w {
								if cy, ok := checkVerticalFinder(bin, w, h, cxi, y, mod); ok {
									merged := false
									for i := range clusters {
										dx := clusters[i].x - cx
										dy := clusters[i].y - cy
										if math.Hypot(dx, dy) < 3.5*mod {
											n := float64(clusters[i].count)
											clusters[i].x = (clusters[i].x*n + cx) / (n + 1)
											clusters[i].y = (clusters[i].y*n + cy) / (n + 1)
											clusters[i].modSize = (clusters[i].modSize*n + mod) / (n + 1)
											clusters[i].count++
											merged = true
											break
										}
									}
									if !merged {
										clusters = append(clusters, finderCluster{x: cx, y: cy, modSize: mod, count: 1})
									}
								}
							}
							state = 3
							s[0], s[1], s[2], s[3], s[4] = s[2], s[3], s[4], 1, 0
							continue
						} else {
							s[0], s[1], s[2], s[3], s[4] = s[2], s[3], s[4], 1, 0
							state = 3
							continue
						}
					}
					state++
				}
				s[state]++
			}
		}
	}
	sort.Slice(clusters, func(i, j int) bool {
		return clusters[i].count > clusters[j].count
	})
	return clusters
}

func orderFinders(p [3]finderCluster) (tl, tr, bl finderCluster) {
	// Side opposite TL has largest length^2 (or right angle closest to 90 deg at TL).
	d01 := (p[0].x-p[1].x)*(p[0].x-p[1].x) + (p[0].y-p[1].y)*(p[0].y-p[1].y)
	d12 := (p[1].x-p[2].x)*(p[1].x-p[2].x) + (p[1].y-p[2].y)*(p[1].y-p[2].y)
	d02 := (p[0].x-p[2].x)*(p[0].x-p[2].x) + (p[0].y-p[2].y)*(p[0].y-p[2].y)
	var a, b finderCluster
	if d12 >= d01 && d12 >= d02 {
		tl, a, b = p[0], p[1], p[2]
	} else if d02 >= d01 && d02 >= d12 {
		tl, a, b = p[1], p[0], p[2]
	} else {
		tl, a, b = p[2], p[0], p[1]
	}
	// Cross product (a-tl) x (b-tl) in Y-down screen coordinates: positive => a is TR, b is BL.
	cross := (a.x-tl.x)*(b.y-tl.y) - (a.y-tl.y)*(b.x-tl.x)
	if cross >= 0 {
		return tl, a, b
	}
	return tl, b, a
}

func decodeBinary(bin []bool, w, h int) (string, error) {
	clusters := findFinderPatterns(bin, w, h)
	if len(clusters) < 3 {
		return "", errors.New("qr: finder patterns not found")
	}

	limit := len(clusters)
	if limit > 6 {
		limit = 6
	}
	// Try best top-count triples in case spurious patterns appeared
	var lastErr error
	for i := 0; i < limit-2; i++ {
		for j := i + 1; j < limit-1; j++ {
			for k := j + 1; k < limit; k++ {
				tl, tr, bl := orderFinders([3]finderCluster{clusters[i], clusters[j], clusters[k]})
				txt, err := tryDecodeTriplet(bin, w, h, tl, tr, bl)
				if err == nil {
					return txt, nil
				}
				lastErr = err
			}
		}
	}
	if lastErr == nil {
		lastErr = errors.New("qr: could not decode QR symbol")
	}
	return "", lastErr
}

func tryDecodeTriplet(bin []bool, w, h int, tl, tr, bl finderCluster) (string, error) {
	avgMod := (tl.modSize + tr.modSize + bl.modSize) / 3.0
	if avgMod <= 0.5 {
		return "", errors.New("qr: invalid module size")
	}
	distTop := math.Hypot(tr.x-tl.x, tr.y-tl.y)
	distLeft := math.Hypot(bl.x-tl.x, bl.y-tl.y)
	estDim := int(math.Round(((distTop+distLeft)/(2.0*avgMod)) + 7.0))
	baseV := (estDim - 17 + 2) / 4

	var lastErr error
	for _, vCand := range []int{baseV, baseV - 1, baseV + 1} {
		if vCand < 1 || vCand > 20 {
			continue
		}
		dim := 17 + 4*vCand
		grid := sampleAffineGrid(bin, w, h, tl, tr, bl, dim)
		if txt, err := decodeMatrix(grid, vCand); err == nil {
			return txt, nil
		} else {
			lastErr = err
		}
	}
	if lastErr == nil {
		lastErr = errors.New("qr: matrix decode failed")
	}
	return "", lastErr
}

func sampleAffineGrid(bin []bool, w, h int, tl, tr, bl finderCluster, dim int) [][]bool {
	// Finder centers sit at (3.5, 3.5), (dim-3.5, 3.5), (3.5, dim-3.5) in module space.
	span := float64(dim - 7)
	ux := (tr.x - tl.x) / span
	uy := (tr.y - tl.y) / span
	vx := (bl.x - tl.x) / span
	vy := (bl.y - tl.y) / span

	grid := make([][]bool, dim)
	for r := 0; r < dim; r++ {
		grid[r] = make([]bool, dim)
		dr := float64(r) + 0.5 - 3.5
		for c := 0; c < dim; c++ {
			dc := float64(c) + 0.5 - 3.5
			px := int(math.Round(tl.x + dc*ux + dr*vx))
			py := int(math.Round(tl.y + dc*uy + dr*vy))
			if px >= 0 && px < w && py >= 0 && py < h {
				grid[r][c] = bin[py*w+px]
			}
		}
	}
	return grid
}

func decodeFormatBits(rawBits int) (ECCLevel, int, bool) {
	bestDist := 16
	bestVal := 0
	for i := 0; i < 32; i++ {
		ecc := formatBitsToECC[i>>3]
		mask := i & 7
		candidate := formatBCH(ecc, mask)
		x := rawBits ^ candidate
		dist := 0
		for x != 0 {
			dist += x & 1
			x >>= 1
		}
		if dist < bestDist {
			bestDist = dist
			bestVal = i
		}
	}
	if bestDist > 3 {
		return ECCL, 0, false
	}
	return formatBitsToECC[bestVal>>3], bestVal & 7, true
}

func decodeMatrix(grid [][]bool, version int) (string, error) {
	dim := len(grid)
	if dim != 17+4*version {
		return "", errors.New("qr: dimension mismatch")
	}

	// Extract format bits (copy 1: around top-left finder)
	raw1 := 0
	bit := func(b bool) int {
		if b {
			return 1
		}
		return 0
	}
	for i := 0; i <= 5; i++ {
		raw1 |= bit(grid[8][i]) << i
	}
	raw1 |= bit(grid[8][7]) << 6
	raw1 |= bit(grid[8][8]) << 7
	raw1 |= bit(grid[7][8]) << 8
	for i := 9; i < 15; i++ {
		raw1 |= bit(grid[14-i][8]) << i
	}

	// Copy 2: bottom-left + top-right
	raw2 := 0
	for i := 0; i < 7; i++ {
		raw2 |= bit(grid[dim-1-i][8]) << i
	}
	for i := 7; i < 15; i++ {
		raw2 |= bit(grid[8][dim-15+i]) << i
	}

	ecc, mask, ok := decodeFormatBits(raw1)
	if !ok {
		ecc, mask, ok = decodeFormatBits(raw2)
		if !ok {
			return "", errors.New("qr: invalid format BCH")
		}
	}

	_, isFunc, _ := functionMask(version)
	spec := rsTable[version][ecc]
	totalCodewords := spec.totalDataBytes() + spec.totalBlocks()*spec.ecPerBlock
	codewords := make([]byte, totalCodewords)
	bitIdx := 0
	upward := true
	for col := dim - 1; col >= 1; col -= 2 {
		if col == 6 {
			col = 5
		}
		for step := 0; step < dim; step++ {
			r := step
			if upward {
				r = dim - 1 - step
			}
			for dx := 0; dx < 2; dx++ {
				c := col - dx
				if isFunc[r][c] || bitIdx >= totalCodewords*8 {
					continue
				}
				v := grid[r][c]
				if maskBit(mask, r, c) {
					v = !v
				}
				if v {
					codewords[bitIdx/8] |= 1 << (7 - (bitIdx % 8))
				}
				bitIdx++
			}
		}
		upward = !upward
	}

	// De-interleave blocks & run RS error correction
	totalBlocks := spec.totalBlocks()
	blocks := make([][]byte, totalBlocks)
	for b := 0; b < totalBlocks; b++ {
		dLen := spec.g1Data
		if b >= spec.g1Blocks {
			dLen = spec.g2Data
		}
		blocks[b] = make([]byte, dLen+spec.ecPerBlock)
	}
	idx := 0
	maxData := spec.g1Data
	if spec.g2Data > maxData {
		maxData = spec.g2Data
	}
	for i := 0; i < maxData; i++ {
		for b := 0; b < totalBlocks; b++ {
			dLen := spec.g1Data
			if b >= spec.g1Blocks {
				dLen = spec.g2Data
			}
			if i < dLen {
				blocks[b][i] = codewords[idx]
				idx++
			}
		}
	}
	for i := 0; i < spec.ecPerBlock; i++ {
		for b := 0; b < totalBlocks; b++ {
			dLen := spec.g1Data
			if b >= spec.g1Blocks {
				dLen = spec.g2Data
			}
			blocks[b][dLen+i] = codewords[idx]
			idx++
		}
	}

	var dataStream []byte
	for b := 0; b < totalBlocks; b++ {
		decoded, err := rsDecode(blocks[b], spec.ecPerBlock)
		if err != nil {
			return "", err
		}
		dataStream = append(dataStream, decoded...)
	}

	return parseDataSegments(dataStream, version)
}

func parseDataSegments(data []byte, version int) (string, error) {
	bitOff := 0
	totalBits := len(data) * 8
	readBits := func(n int) (int, bool) {
		if bitOff+n > totalBits {
			return 0, false
		}
		val := 0
		for i := 0; i < n; i++ {
			b := data[bitOff/8]
			bit := (b >> (7 - (bitOff % 8))) & 1
			val = (val << 1) | int(bit)
			bitOff++
		}
		return val, true
	}

	const alphaChars = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:"
	var out strings.Builder
	for bitOff+4 <= totalBits {
		mode, _ := readBits(4)
		if mode == 0 {
			break
		}
		switch mode {
		case 1: // Numeric
			ccLen := 10
			if version >= 10 {
				ccLen = 12
			}
			count, ok := readBits(ccLen)
			if !ok {
				return "", errors.New("qr: truncated numeric segment")
			}
			for count >= 3 {
				v, ok := readBits(10)
				if !ok {
					return "", errors.New("qr: truncated numeric data")
				}
				fmt.Fprintf(&out, "%03d", v)
				count -= 3
			}
			if count == 2 {
				v, ok := readBits(7)
				if !ok {
					return "", errors.New("qr: truncated numeric data")
				}
				fmt.Fprintf(&out, "%02d", v)
			} else if count == 1 {
				v, ok := readBits(4)
				if !ok {
					return "", errors.New("qr: truncated numeric data")
				}
				fmt.Fprintf(&out, "%d", v)
			}
		case 2: // Alphanumeric
			ccLen := 9
			if version >= 10 {
				ccLen = 11
			}
			count, ok := readBits(ccLen)
			if !ok {
				return "", errors.New("qr: truncated alphanumeric segment")
			}
			for count >= 2 {
				v, ok := readBits(11)
				if !ok || v >= 45*45 {
					return "", errors.New("qr: invalid alphanumeric value")
				}
				out.WriteByte(alphaChars[v/45])
				out.WriteByte(alphaChars[v%45])
				count -= 2
			}
			if count == 1 {
				v, ok := readBits(6)
				if !ok || v >= 45 {
					return "", errors.New("qr: invalid alphanumeric value")
				}
				out.WriteByte(alphaChars[v])
			}
		case 4: // Byte (UTF-8)
			ccLen := charCountBitsByte(version)
			count, ok := readBits(ccLen)
			if !ok {
				return "", errors.New("qr: truncated byte length")
			}
			buf := make([]byte, count)
			for i := 0; i < count; i++ {
				v, ok := readBits(8)
				if !ok {
					return "", errors.New("qr: truncated byte payload")
				}
				buf[i] = byte(v)
			}
			out.Write(buf)
		case 7: // ECI assignment: skip 1-3 bytes
			first, ok := readBits(8)
			if !ok {
				return "", errors.New("qr: truncated ECI")
			}
			if (first & 0x80) != 0 {
				if (first & 0xc0) == 0x80 {
					_, _ = readBits(8)
				} else if (first & 0xe0) == 0xc0 {
					_, _ = readBits(16)
				}
			}
		default:
			return "", fmt.Errorf("qr: unsupported segment mode %d", mode)
		}
	}
	res := out.String()
	if res == "" {
		return "", errors.New("qr: empty QR payload")
	}
	return res, nil
}
