//go:build windows

package profiles

import (
	"strings"
	"testing"
	"unsafe"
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

func TestRASDialParamsLayoutAndABI(t *testing.T) {
	ptrSize := unsafe.Sizeof(uintptr(0))
	wantSize := uintptr(2104) + 2*ptrSize // 2120 on amd64/arm64, 2112 on 386
	if got := unsafe.Sizeof(rasDialParams{}); got != wantSize {
		t.Fatalf("sizeof(rasDialParams) = %d, want %d (Windows pack(4))", got, wantSize)
	}
	if got := unsafe.Offsetof(rasDialParams{}.SubEntry); got != 2096 {
		t.Fatalf("offsetof(SubEntry) = %d, want 2096", got)
	}
	if got := unsafe.Offsetof(rasDialParams{}.CallbackID); got != 2100 {
		t.Fatalf("offsetof(CallbackID) = %d, want 2100", got)
	}
	if got := unsafe.Offsetof(rasDialParams{}.InterfaceIndex); got != 2100+ptrSize {
		t.Fatalf("offsetof(InterfaceIndex) = %d, want %d", got, 2100+ptrSize)
	}
	if got := unsafe.Offsetof(rasDialParams{}.EncryptedPassword); got != 2104+ptrSize {
		t.Fatalf("offsetof(EncryptedPassword) = %d, want %d", got, 2104+ptrSize)
	}

	// Real rasapi32.dll ABI check: a nonexistent entry must return error 623
	// (ERROR_CANNOT_FIND_PHONEBOOK_ENTRY), never 632 (ERROR_INVALID_SIZE).
	err := setWindowsRASEntryDialParams("IceDragon-NonExistent-ABI-Check-00000", "u", "p")
	if err == nil {
		t.Fatal("expected error for nonexistent RAS phonebook entry")
	}
	if !strings.Contains(err.Error(), "RAS error 623") {
		t.Fatalf("RasSetEntryDialParamsW returned %v, want RAS error 623 (not 632 ERROR_INVALID_SIZE)", err)
	}
}
