package qr

import (
	"bytes"
	"image"
	"image/jpeg"
	"image/png"
	"testing"
)

func TestRSTableMatchesFreeModules(t *testing.T) {
	for v := 1; v <= 20; v++ {
		dim, isFunc, _ := functionMask(v)
		freeBits := 0
		for r := 0; r < dim; r++ {
			for c := 0; c < dim; c++ {
				if !isFunc[r][c] {
					freeBits++
				}
			}
		}
		wantCodewords := freeBits / 8
		for ecc := ECCL; ecc <= ECCH; ecc++ {
			spec := rsTable[v][ecc]
			gotCodewords := spec.totalDataBytes() + spec.totalBlocks()*spec.ecPerBlock
			if gotCodewords != wantCodewords {
				t.Fatalf("version %d ecc %d: rsTable codewords=%d, want %d (freeBits=%d)",
					v, ecc, gotCodewords, wantCodewords, freeBits)
			}
		}
	}
}

func TestEncodeAndDecodeRoundTripAllECCAndRotations(t *testing.T) {
	payloads := []string{
		"tg://proxy?server=127.0.0.1&port=1443&secret=ee000000000000000000000000000000007765622e74656c656772616d2e6f7267",
		"vless://11111111-1111-1111-1111-111111111111@vless.example.com:443?type=ws&security=reality&sni=google.com&fp=chrome&pbk=abc123&sid=deadbeef&path=%2Fws&host=cdn.example.com&flow=xtls-rprx-vision#%D8%B3%D8%B1%D9%88%D8%B1%20%D8%A7%DB%8C%D8%B1%D8%A7%D9%86",
		"vmess://eyJ2IjoiMiIsInBzIjoiSWNlRHJhZ29uLVZ0b3JheSIsImFkZCI6ImNkbi5leGFtcGxlLmNvbSIsInBvcnQiOiI0NDMiLCJpZCI6IjExMTExMTExLTExMTEtMTExMS0xMTExLTExMTExMTExMTExMSIsImFpZCI6IjAiLCJzY3kiOiJhdXRvIiwibmV0Ijoid3MiLCJob3N0IjoiY2RuLmV4YW1wbGUuY29tIiwicGF0aCI6Ii93cyIsInRscyI6InRscyJ9",
	}

	for _, payload := range payloads {
		for _, ecc := range []ECCLevel{ECCL, ECCM, ECCQ, ECCH} {
			mat, err := Encode(payload, ecc)
			if err != nil {
				t.Fatalf("Encode(%d chars, ecc=%d) failed: %v", len(payload), ecc, err)
			}
			pngData, err := mat.ToPNG(5, 4)
			if err != nil {
				t.Fatalf("ToPNG failed: %v", err)
			}
			got, err := DecodeImage(pngData)
			if err != nil || got != payload {
				t.Fatalf("DecodeImage PNG failed (ecc=%d len=%d): err=%v got=%q want=%q", ecc, len(payload), err, got, payload)
			}

			// Test rotated 90 degrees and JPEG compression on ECC M
			if ecc == ECCM {
				img, err := png.Decode(bytes.NewReader(pngData))
				if err != nil {
					t.Fatalf("png.Decode: %v", err)
				}
				b := img.Bounds()
				rot := image.NewGray(image.Rect(0, 0, b.Dy(), b.Dx()))
				for y := b.Min.Y; y < b.Max.Y; y++ {
					for x := b.Min.X; x < b.Max.X; x++ {
						rot.Set(b.Max.Y-1-y, x, img.At(x, y))
					}
				}
				var jpgBuf bytes.Buffer
				if err := jpeg.Encode(&jpgBuf, rot, &jpeg.Options{Quality: 85}); err != nil {
					t.Fatalf("jpeg.Encode: %v", err)
				}
				gotRot, err := DecodeImage(jpgBuf.Bytes())
				if err != nil || gotRot != payload {
					t.Fatalf("DecodeImage rotated JPEG failed: err=%v got=%q", err, gotRot)
				}
			}
		}
	}
}

func TestReedSolomonCorrectionOnMatrixNoise(t *testing.T) {
	payload := "ss://YWVzLTI1Ni1nY206dGVzdA==@198.51.100.1:8388#TestNode"
	mat, err := Encode(payload, ECCH)
	if err != nil {
		t.Fatalf("Encode: %v", err)
	}
	// Flip several data modules inside center area to exercise Berlekamp-Massey + Forney
	for _, rc := range [][2]int{{12, 12}, {13, 14}, {15, 16}, {18, 12}} {
		if rc[0] < mat.Size && rc[1] < mat.Size {
			mat.Modules[rc[0]][rc[1]] = !mat.Modules[rc[0]][rc[1]]
		}
	}
	pngData, err := mat.ToPNG(6, 4)
	if err != nil {
		t.Fatalf("ToPNG: %v", err)
	}
	got, err := DecodeImage(pngData)
	if err != nil || got != payload {
		t.Fatalf("RS correction failed: err=%v got=%q want=%q", err, got, payload)
	}
}
