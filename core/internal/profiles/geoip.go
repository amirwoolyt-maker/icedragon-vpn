package profiles

import (
	"context"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/netip"
	"strings"
	"sync"
	"time"
)

var countryNames = map[string]string{
	"AE": "United Arab Emirates",
	"AM": "Armenia",
	"AT": "Austria",
	"AU": "Australia",
	"AZ": "Azerbaijan",
	"BE": "Belgium",
	"BG": "Bulgaria",
	"BR": "Brazil",
	"CA": "Canada",
	"CH": "Switzerland",
	"CZ": "Czechia",
	"DE": "Germany",
	"DK": "Denmark",
	"EE": "Estonia",
	"ES": "Spain",
	"FI": "Finland",
	"FR": "France",
	"GB": "United Kingdom",
	"GE": "Georgia",
	"GR": "Greece",
	"HK": "Hong Kong",
	"HU": "Hungary",
	"ID": "Indonesia",
	"IE": "Ireland",
	"IL": "Israel",
	"IN": "India",
	"IQ": "Iraq",
	"IR": "Iran",
	"IT": "Italy",
	"JP": "Japan",
	"KR": "South Korea",
	"KZ": "Kazakhstan",
	"LT": "Lithuania",
	"LU": "Luxembourg",
	"LV": "Latvia",
	"MD": "Moldova",
	"MX": "Mexico",
	"MY": "Malaysia",
	"NL": "Netherlands",
	"NO": "Norway",
	"NZ": "New Zealand",
	"PL": "Poland",
	"PT": "Portugal",
	"RO": "Romania",
	"RS": "Serbia",
	"RU": "Russia",
	"SA": "Saudi Arabia",
	"SE": "Sweden",
	"SG": "Singapore",
	"TH": "Thailand",
	"TR": "Turkey",
	"TW": "Taiwan",
	"UA": "Ukraine",
	"US": "United States",
	"UZ": "Uzbekistan",
	"VN": "Vietnam",
	"ZA": "South Africa",
}

var keywordCountryMap = []struct {
	keyword string
	code    string
}{
	{"germany", "DE"},
	{"frankfurt", "DE"},
	{"deutschland", "DE"},
	{"berlin", "DE"},
	{"munich", "DE"},
	{"آلمان", "DE"},
	{"netherlands", "NL"},
	{"amsterdam", "NL"},
	{"holland", "NL"},
	{"هلند", "NL"},
	{"united states", "US"},
	{"america", "US"},
	{"usa", "US"},
	{"new york", "US"},
	{"los angeles", "US"},
	{"dallas", "US"},
	{"chicago", "US"},
	{"miami", "US"},
	{"ashburn", "US"},
	{"آمریکا", "US"},
	{"امریکا", "US"},
	{"united kingdom", "GB"},
	{"london", "GB"},
	{"england", "GB"},
	{"britain", "GB"},
	{"انگلیس", "GB"},
	{"بریتانیا", "GB"},
	{"finland", "FI"},
	{"helsinki", "FI"},
	{"فنلاند", "FI"},
	{"france", "FR"},
	{"paris", "FR"},
	{"فرانسه", "FR"},
	{"turkey", "TR"},
	{"istanbul", "TR"},
	{"ankara", "TR"},
	{"ترکیه", "TR"},
	{"emirates", "AE"},
	{"dubai", "AE"},
	{"uae", "AE"},
	{"امارات", "AE"},
	{"دبی", "AE"},
	{"switzerland", "CH"},
	{"zurich", "CH"},
	{"سوئیس", "CH"},
	{"sweden", "SE"},
	{"stockholm", "SE"},
	{"سوئد", "SE"},
	{"singapore", "SG"},
	{"سنگاپور", "SG"},
	{"japan", "JP"},
	{"tokyo", "JP"},
	{"osaka", "JP"},
	{"ژاپن", "JP"},
	{"canada", "CA"},
	{"toronto", "CA"},
	{"montreal", "CA"},
	{"کانادا", "CA"},
	{"austria", "AT"},
	{"vienna", "AT"},
	{"اتریش", "AT"},
	{"poland", "PL"},
	{"warsaw", "PL"},
	{"لهستان", "PL"},
	{"russia", "RU"},
	{"moscow", "RU"},
	{"روسیه", "RU"},
	{"romania", "RO"},
	{"bucharest", "RO"},
	{"رومانی", "RO"},
	{"italy", "IT"},
	{"milan", "IT"},
	{"ایتالیا", "IT"},
	{"spain", "ES"},
	{"madrid", "ES"},
	{"اسپانیا", "ES"},
	{"hong kong", "HK"},
	{"هنگ کنگ", "HK"},
	{"korea", "KR"},
	{"seoul", "KR"},
	{"کره", "KR"},
	{"australia", "AU"},
	{"sydney", "AU"},
	{"استرالیا", "AU"},
	{"india", "IN"},
	{"mumbai", "IN"},
	{"هند", "IN"},
	{"norway", "NO"},
	{"oslo", "NO"},
	{"نروژ", "NO"},
	{"denmark", "DK"},
	{"copenhagen", "DK"},
	{"دانمارک", "DK"},
	{"belgium", "BE"},
	{"brussels", "BE"},
	{"بلژیک", "BE"},
	{"ireland", "IE"},
	{"dublin", "IE"},
	{"ایرلند", "IE"},
	{"czech", "CZ"},
	{"prague", "CZ"},
	{"چک", "CZ"},
	{"ukraine", "UA"},
	{"kyiv", "UA"},
	{"اوکراین", "UA"},
	{"armenia", "AM"},
	{"yerevan", "AM"},
	{"ارمنستان", "AM"},
	{"georgia", "GE"},
	{"tbilisi", "GE"},
	{"گرجستان", "GE"},
	{"iran", "IR"},
	{"tehran", "IR"},
	{"ایران", "IR"},
}

// CountryNameForCode returns a readable country name for a 2-letter ISO code.
func CountryNameForCode(code string) string {
	code = strings.ToUpper(strings.TrimSpace(code))
	if name, ok := countryNames[code]; ok {
		return name
	}
	return code
}

// InferCountryFromName inspects a server label for Unicode regional indicator
// flag emojis, delimited ISO-2 tokens (e.g. "[DE]", "US-1", "(NL)"), or country/city keywords.
func InferCountryFromName(name string) (code, cname string) {
	runes := []rune(name)
	for i := 0; i+1 < len(runes); i++ {
		r1, r2 := runes[i], runes[i+1]
		if r1 >= 0x1F1E6 && r1 <= 0x1F1FF && r2 >= 0x1F1E6 && r2 <= 0x1F1FF {
			code = string([]rune{'A' + (r1 - 0x1F1E6), 'A' + (r2 - 0x1F1E6)})
			return code, CountryNameForCode(code)
		}
	}

	lower := strings.ToLower(name)
	for _, entry := range keywordCountryMap {
		if strings.Contains(lower, entry.keyword) {
			return entry.code, CountryNameForCode(entry.code)
		}
	}

	// Tokenized uppercase ISO code check (e.g., "DE-Frankfurt", "[NL] Fast", "(US) Node 1")
	tokens := strings.FieldsFunc(name, func(r rune) bool {
		return !(r >= 'A' && r <= 'Z') && !(r >= 'a' && r <= 'z')
	})
	for _, tok := range tokens {
		if len(tok) != 2 {
			continue
		}
		upper := strings.ToUpper(tok)
		// Avoid ambiguous protocol tokens like "SS", "IN", "ID", "AT" when lowercase.
		if tok != upper && upper != "DE" && upper != "NL" && upper != "US" && upper != "GB" && upper != "FR" && upper != "TR" && upper != "FI" && upper != "AE" {
			continue
		}
		if nameFound, ok := countryNames[upper]; ok {
			// Guard against "AT" / "IN" / "ID" common English words inside mixed labels unless uppercase.
			if (upper == "AT" || upper == "IN" || upper == "ID") && tok != upper {
				continue
			}
			return upper, nameFound
		}
	}
	return "", ""
}

type geoCacheEntry struct {
	code string
	name string
	at   time.Time
}

var (
	geoMu    sync.RWMutex
	geoCache = make(map[string]geoCacheEntry)
)

func isReservedOrPrivateHost(host string) bool {
	h := strings.TrimSpace(strings.Trim(strings.ToLower(host), "[]"))
	if h == "" || h == "localhost" {
		return true
	}
	for _, suffix := range []string{".localhost", ".example", ".test", ".invalid", ".local", ".internal"} {
		if strings.HasSuffix(h, suffix) || h == strings.TrimPrefix(suffix, ".") {
			return true
		}
	}
	if addr, err := netip.ParseAddr(h); err == nil {
		return !addr.IsGlobalUnicast() || addr.IsPrivate() || addr.IsLoopback() || addr.IsLinkLocalUnicast() || addr.IsUnspecified()
	}
	return false
}

func resolvePublicIP(ctx context.Context, host string) string {
	h := strings.TrimSpace(strings.Trim(host, "[]"))
	if isReservedOrPrivateHost(h) {
		return ""
	}
	if addr, err := netip.ParseAddr(h); err == nil {
		return addr.String()
	}
	resolveCtx, cancel := context.WithTimeout(ctx, 1800*time.Millisecond)
	defer cancel()
	ips, err := net.DefaultResolver.LookupNetIP(resolveCtx, "ip4", h)
	if err != nil || len(ips) == 0 {
		ips, err = net.DefaultResolver.LookupNetIP(resolveCtx, "ip", h)
	}
	if err != nil {
		return ""
	}
	for _, ip := range ips {
		if ip.IsGlobalUnicast() && !ip.IsPrivate() && !ip.IsLoopback() && !ip.IsLinkLocalUnicast() {
			return ip.String()
		}
	}
	return ""
}

// EnrichProfilesGeoIP populates CountryCode/CountryName on profiles missing a
// country flag, first from their label and then via bounded cached GeoIP lookups
// on public server IPs. Offline or mock test targets fail closed gracefully.
func EnrichProfilesGeoIP(ctx context.Context, list []Profile, client *http.Client) []Profile {
	out := append([]Profile(nil), list...)
	if len(out) == 0 {
		return out
	}
	if client == nil {
		client = &http.Client{Timeout: 2500 * time.Millisecond}
	}

	// Pass 1: offline name inference
	needLookup := make([]int, 0, len(out))
	for i := range out {
		if out[i].CountryCode != "" {
			if out[i].CountryName == "" {
				out[i].CountryName = CountryNameForCode(out[i].CountryCode)
			}
			continue
		}
		if code, cname := InferCountryFromName(out[i].Name); code != "" {
			out[i].CountryCode = code
			out[i].CountryName = cname
			continue
		}
		if !isReservedOrPrivateHost(out[i].Server) {
			needLookup = append(needLookup, i)
		}
	}
	if len(needLookup) == 0 {
		return out
	}

	lookupCtx, cancel := context.WithTimeout(ctx, 4500*time.Millisecond)
	defer cancel()

	var wg sync.WaitGroup
	sem := make(chan struct{}, 6)
	for _, idx := range needLookup {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			select {
			case sem <- struct{}{}:
			case <-lookupCtx.Done():
				return
			}
			defer func() { <-sem }()
			ip := resolvePublicIP(lookupCtx, out[i].Server)
			if ip == "" {
				return
			}
			code, cname := lookupGeoIP(lookupCtx, client, ip)
			if code != "" {
				out[i].CountryCode = code
				out[i].CountryName = cname
			}
		}(idx)
	}
	wg.Wait()
	return out
}

func lookupGeoIP(ctx context.Context, client *http.Client, ip string) (string, string) {
	geoMu.RLock()
	cached, ok := geoCache[ip]
	geoMu.RUnlock()
	if ok && time.Since(cached.at) < 24*time.Hour {
		return cached.code, cached.name
	}

	code, cname := queryGeoIPAPI(ctx, client, "https://ipwho.is/"+ip)
	if code == "" {
		code, cname = queryGeoIPAPI(ctx, client, "http://ip-api.com/json/"+ip+"?fields=status,countryCode,country")
	}
	if code != "" {
		if cname == "" {
			cname = CountryNameForCode(code)
		}
		geoMu.Lock()
		geoCache[ip] = geoCacheEntry{code: code, name: cname, at: time.Now()}
		geoMu.Unlock()
	}
	return code, cname
}

func queryGeoIPAPI(ctx context.Context, client *http.Client, endpoint string) (string, string) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return "", ""
	}
	req.Header.Set("User-Agent", "IceDragonVPN/1.0")
	resp, err := client.Do(req)
	if err != nil {
		return "", ""
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return "", ""
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, 16*1024))
	if err != nil {
		return "", ""
	}
	var payload struct {
		Success     *bool  `json:"success"`
		Status      string `json:"status"`
		CountryCode string `json:"country_code"`
		CountryAlt  string `json:"countryCode"`
		Country     string `json:"country"`
	}
	if err := json.Unmarshal(body, &payload); err != nil {
		return "", ""
	}
	if payload.Success != nil && !*payload.Success {
		return "", ""
	}
	if payload.Status != "" && !strings.EqualFold(payload.Status, "success") {
		return "", ""
	}
	code := strings.ToUpper(strings.TrimSpace(payload.CountryCode))
	if code == "" {
		code = strings.ToUpper(strings.TrimSpace(payload.CountryAlt))
	}
	if len(code) != 2 {
		return "", ""
	}
	return code, strings.TrimSpace(payload.Country)
}
