//go:build windows

package profiles

import (
	"testing"
)

func TestCopyRASString(t *testing.T) {
	t.Run("copies strings with a terminating NUL", func(t *testing.T) {
		var dst [8]uint16
		if err := copyRASString(dst[:], "vpn-1", "test"); err != nil {
			t.Fatal(err)
		}
		want := []uint16{'v', 'p', 'n', '-', '1', 0}
		for i, r := range want {
			if dst[i] != r {
				t.Fatalf("UTF-16[%d] = %#x, want %#x", i, dst[i], r)
			}
		}
	})
	t.Run("rejects truncation", func(t *testing.T) {
		if err := copyRASString(make([]uint16, 3), "long", "test"); err == nil {
			t.Fatal("expected error for a string that does not fit")
		}
	})
	t.Run("accepts maximum non-terminator length", func(t *testing.T) {
		dst := make([]uint16, 4)
		if err := copyRASString(dst, "abc", "test"); err != nil {
			t.Fatal(err)
		}
		if dst[3] != 0 {
			t.Fatalf("string terminator = %#x, want NUL", dst[3])
		}
	})
}
