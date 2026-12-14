package profiles

import (
	"context"
	"net/http"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/resolver"
)

// DNSProbeCandidate holds the measured health, protocol, latency, packet loss,
// and poisoning status of a single candidate DNS provider.
type DNSProbeCandidate struct {
	ID            string   `json:"id"`
	Name          string   `json:"name"`
	Category      string   `json:"category"`
	Protocol      string   `json:"protocol"`       // DoH | DoT | UDP
	Endpoint      string   `json:"endpoint"`       // Selected healthy endpoint
	ResolverSpecs []string `json:"resolver_specs"` // Specs usable by resolver.New / config.DNS.Servers
	UDPServers    []string `json:"udp_servers"`
	DoHURLs       []string `json:"doh_urls,omitempty"`
	DoTServers    []string `json:"dot_servers,omitempty"`
	Healthy       bool     `json:"healthy"`
	Poisoned      bool     `json:"poisoned,omitempty"`
	LatencyMs     int      `json:"latency_ms"`
	LossPercent   int      `json:"loss_percent"`
	SampleCount   int      `json:"sample_count"`
	SuccessCount  int      `json:"success_count"`
	Error         string   `json:"error,omitempty"`
	order         int
}

// SmartDNSAutoResult summarizes the deterministic ranking and selected primary
// plus ordered failover backups produced by ProbeAndRankDNS.
type SmartDNSAutoResult struct {
	SelectedID    string              `json:"selected_id"`
	SelectedName  string              `json:"selected_name"`
	Protocol      string              `json:"protocol"`
	Endpoint      string              `json:"endpoint"`
	LatencyMs     int                 `json:"latency_ms"`
	LossPercent   int                 `json:"loss_percent"`
	ResolverSpecs []string            `json:"resolver_specs"`
	UDPServers    []string            `json:"udp_servers"`
	FallbackIDs   []string            `json:"fallback_ids"`
	FallbackSpecs []string            `json:"fallback_specs"`
	Ranked        []DNSProbeCandidate `json:"ranked"`
	ProbedAt      time.Time           `json:"probed_at"`
	ProbeDomain   string              `json:"probe_domain"`
	HealthyCount  int                 `json:"healthy_count"`
}

// DNSProbeOptions configures ProbeAndRankDNS. Zero values select safe defaults.
type DNSProbeOptions struct {
	Presets       []SmartDNSPreset
	ProbeDomain   string
	Samples       int
	SampleTimeout time.Duration
	Concurrency   int
	HTTPClient    *http.Client
}

// ProbeAndRankDNS runs parallel latency, reachability, and anti-poisoning
// checks across candidate DNS providers and deterministically selects the
// fastest verified working server plus ordered failover backups.
func ProbeAndRankDNS(ctx context.Context, opts DNSProbeOptions) SmartDNSAutoResult {
	presets := opts.Presets
	if len(presets) == 0 {
		presets = BuiltinSmartDNSPresets()
	}
	domain := strings.TrimSpace(opts.ProbeDomain)
	if domain == "" {
		domain = "cloudflare.com."
	}
	samples := opts.Samples
	if samples <= 0 {
		samples = 2
	}
	if samples > 4 {
		samples = 4
	}
	sampleTimeout := opts.SampleTimeout
	if sampleTimeout <= 0 {
		sampleTimeout = 1800 * time.Millisecond
	}
	conc := opts.Concurrency
	if conc <= 0 {
		conc = 8
	}
	if conc > len(presets) && len(presets) > 0 {
		conc = len(presets)
	}

	results := make([]DNSProbeCandidate, len(presets))
	jobs := make(chan int, len(presets))
	for i := range presets {
		jobs <- i
	}
	close(jobs)

	var wg sync.WaitGroup
	for w := 0; w < conc; w++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for idx := range jobs {
				results[idx] = probeOnePreset(ctx, idx, presets[idx], domain, samples, sampleTimeout, opts.HTTPClient)
			}
		}()
	}
	wg.Wait()

	sort.SliceStable(results, func(i, j int) bool {
		a, b := results[i], results[j]
		if a.Healthy != b.Healthy {
			return a.Healthy
		}
		if a.Poisoned != b.Poisoned {
			return !a.Poisoned
		}
		if a.Healthy && b.Healthy {
			if a.LossPercent != b.LossPercent {
				return a.LossPercent < b.LossPercent
			}
			if a.LatencyMs != b.LatencyMs {
				return a.LatencyMs < b.LatencyMs
			}
		}
		if a.order != b.order {
			return a.order < b.order
		}
		return a.ID < b.ID
	})

	out := SmartDNSAutoResult{
		Ranked:      results,
		ProbedAt:    time.Now().UTC(),
		ProbeDomain: domain,
	}
	seenSpecs := make(map[string]bool)
	appendUniqueSpec := func(dst []string, spec string) []string {
		spec = strings.TrimSpace(spec)
		if spec == "" || seenSpecs[spec] {
			return dst
		}
		seenSpecs[spec] = true
		return append(dst, spec)
	}

	for _, c := range results {
		if !c.Healthy {
			continue
		}
		out.HealthyCount++
		if out.SelectedID == "" {
			out.SelectedID = c.ID
			out.SelectedName = c.Name
			out.Protocol = c.Protocol
			out.Endpoint = c.Endpoint
			out.LatencyMs = c.LatencyMs
			out.LossPercent = c.LossPercent
			out.UDPServers = append([]string(nil), c.UDPServers...)
			for _, sp := range c.ResolverSpecs {
				out.ResolverSpecs = appendUniqueSpec(out.ResolverSpecs, sp)
			}
		} else if len(out.FallbackIDs) < 3 {
			out.FallbackIDs = append(out.FallbackIDs, c.ID)
			for _, sp := range c.ResolverSpecs {
				out.FallbackSpecs = appendUniqueSpec(out.FallbackSpecs, sp)
			}
		}
	}
	return out
}

func probeOnePreset(
	ctx context.Context,
	order int,
	p SmartDNSPreset,
	domain string,
	samples int,
	sampleTimeout time.Duration,
	httpClient *http.Client,
) DNSProbeCandidate {
	cand := DNSProbeCandidate{
		ID:          p.ID,
		Name:        p.Name,
		Category:    p.Category,
		UDPServers:  append([]string(nil), p.UDPServers...),
		DoHURLs:     append([]string(nil), p.DoHURLs...),
		DoTServers:  append([]string(nil), p.DoTServers...),
		SampleCount: samples,
		LossPercent: 100,
		order:       order,
	}

	type target struct {
		proto string
		spec  string
	}
	var targets []target
	for _, u := range p.DoHURLs {
		if strings.TrimSpace(u) != "" {
			targets = append(targets, target{proto: "DoH", spec: strings.TrimSpace(u)})
		}
	}
	for _, t := range p.DoTServers {
		if strings.TrimSpace(t) != "" {
			targets = append(targets, target{proto: "DoT", spec: strings.TrimSpace(t)})
		}
	}
	for _, u := range p.UDPServers {
		u = strings.TrimSpace(u)
		if u == "" {
			continue
		}
		spec := u
		if !strings.Contains(spec, "://") {
			spec = "udp://" + spec
		}
		targets = append(targets, target{proto: "UDP", spec: spec})
	}
	if len(targets) == 0 {
		cand.Error = "no DNS endpoints configured"
		return cand
	}

	// Probe encrypted transports first (DoH, then DoT), falling back to UDP if
	// no encrypted endpoint is available or reachable.
	var lastErr string
	for _, tgt := range targets {
		if ctx.Err() != nil {
			cand.Error = ctx.Err().Error()
			return cand
		}
		var successes int
		var totalLatency time.Duration
		var poisoned bool
		var tgtErr string
		for s := 0; s < samples; s++ {
			attemptCtx, cancel := context.WithTimeout(ctx, sampleTimeout)
			dur, _, isPoisoned, err := resolver.ProbeSpec(attemptCtx, httpClient, tgt.spec, domain)
			cancel()
			if isPoisoned {
				poisoned = true
				tgtErr = "dns_poisoned_block_page"
				break
			}
			if err == nil {
				successes++
				totalLatency += dur
			} else {
				tgtErr = err.Error()
			}
		}
		if poisoned {
			cand.Poisoned = true
			lastErr = tgtErr
			continue
		}
		if successes > 0 {
			avgMs := int(totalLatency / time.Duration(successes) / time.Millisecond)
			if avgMs < 1 {
				avgMs = 1
			}
			cand.Protocol = tgt.proto
			cand.Endpoint = tgt.spec
			cand.Healthy = true
			cand.Poisoned = false
			cand.LatencyMs = avgMs
			cand.SuccessCount = successes
			cand.LossPercent = ((samples - successes) * 100) / samples
			cand.Error = ""
			cand.ResolverSpecs = buildCandidateSpecs(p, tgt.spec)
			return cand
		}
		if tgtErr != "" {
			lastErr = tgtErr
		}
	}
	if cand.Poisoned {
		cand.Error = "dns_poisoned_block_page"
	} else if lastErr != "" {
		cand.Error = lastErr
	} else {
		cand.Error = "all DNS probes timed out"
	}
	return cand
}

func buildCandidateSpecs(p SmartDNSPreset, primary string) []string {
	var out []string
	seen := map[string]bool{}
	add := func(s string) {
		s = strings.TrimSpace(s)
		if s == "" || seen[s] {
			return
		}
		seen[s] = true
		out = append(out, s)
	}
	add(primary)
	for _, u := range p.DoHURLs {
		add(u)
	}
	for _, t := range p.DoTServers {
		add(t)
	}
	for _, u := range p.UDPServers {
		add(u)
	}
	return out
}
