import { CORE, statusUrlForPort } from "./constants.js";

/**
 * Normalizes Core's `/api/status` or `/api/events` JSON snapshot into the
 * single source of truth used by Chrome & Firefox background workers and popup UI.
 *
 * `kind` is `"ready"` ONLY when a browser proxy listener is genuinely up and
 * serving browser traffic (never in `tg_proxy` or standalone DNS-only mode).
 */
export function mapStatus(json) {
  const st = json?.state || {};
  const phase = st.phase || "";
  const proxy = json?.proxy || null;
  const usage = json?.active_account?.usage || null;
  const engineMode = json?.engine_mode || "mozilla";
  const sysDns = json?.system_dns || null;

  const hasProxyListener = Boolean(proxy && proxy.listen);
  const proxyReady = json?.proxy_ready !== undefined
    ? Boolean(json.proxy_ready)
    : (phase === "running" && hasProxyListener && engineMode !== "tg_proxy" && !sysDns?.active);

  let kind = "ready";
  if (phase === "off") kind = "off";
  else if (phase === "starting" || phase === "waiting") kind = "starting";
  else if (phase === "error") kind = "error";
  else if (phase !== "running") kind = "starting";
  else if (!proxyReady) kind = "off";

  const port = Number(String(proxy?.listen || "").match(/:(\d+)$/)?.[1]) || CORE.proxyPort;
  return {
    kind,
    phase,
    engineMode,
    proxyReady,
    browserProxyArmed: Boolean(json?.browser_proxy_armed) && proxyReady,
    browserProxySeq: Number(json?.browser_proxy_seq || 0),
    sysDnsActive: Boolean(sysDns?.active),
    code: st.code || "",
    message: st.message || "",
    version: json?.version || "",
    port,
    country: {
      code: proxy?.country_code || json?.exit?.country_code || "",
      name: proxy?.country_name || json?.exit?.country_name || "",
      city: proxy?.city_name || json?.exit?.city || "",
    },
    transport: proxy?.transport || "",
    ip: json?.exit?.ipv4 || json?.exit?.ipv6 || "",
    quota: usage
      ? {
          unlimited: Boolean(usage.unlimited),
          limit: usage.limit_bytes || 0,
          remaining: usage.remaining_bytes || 0,
          reset: usage.reset_at ? Date.parse(usage.reset_at) || 0 : 0,
        }
      : null,
  };
}

export function buildStatusCandidates(preferredUrl = CORE.statusUrl, ports = CORE.apiPortCandidates) {
  const seen = new Set();
  const out = [];
  const add = (u) => {
    if (!u || seen.has(u)) return;
    seen.add(u);
    out.push(u);
  };
  add(preferredUrl);
  for (const p of ports || []) add(statusUrlForPort(p));
  return out;
}

export async function discoverCore(
  fetchImpl = globalThis.fetch,
  preferredUrl = CORE.statusUrl,
  ports = CORE.apiPortCandidates,
  timeoutMs = 1500,
) {
  const urls = buildStatusCandidates(preferredUrl, ports);
  let last = { kind: "offline", code: "offline", statusUrl: preferredUrl, proxyReady: false, browserProxyArmed: false, browserProxySeq: 0 };
  for (const url of urls) {
    const res = await fetchCore(url, fetchImpl, timeoutMs);
    if (res.kind !== "offline") return res;
    last = res;
  }
  return { ...last, statusUrl: preferredUrl };
}

export async function fetchCore(urlOrFetch = CORE.statusUrl, fetchImplArg = globalThis.fetch, timeoutMs = 3500) {
  let url = CORE.statusUrl;
  let fetchImpl = globalThis.fetch;
  if (typeof urlOrFetch === "function") {
    fetchImpl = urlOrFetch;
  } else if (typeof urlOrFetch === "string" && urlOrFetch) {
    url = urlOrFetch;
    if (typeof fetchImplArg === "function") fetchImpl = fetchImplArg;
  }

  const ctrl = new AbortController();
  const t = setTimeout(() => ctrl.abort(), timeoutMs);
  try {
    const res = await fetchImpl(url, { cache: "no-store", credentials: "omit", signal: ctrl.signal });
    if (res.status === 401 || res.status === 403) {
      return {
        kind: "login",
        code: "login",
        statusUrl: url,
        authRequired: true,
        message: "Dashboard password is enabled; sign in or disable dashboard password for extension sync.",
        proxyReady: false,
        browserProxyArmed: false,
        browserProxySeq: 0,
      };
    }
    if (!res.ok) {
      return { kind: "error", code: `http_${res.status}`, statusUrl: url, proxyReady: false, browserProxyArmed: false, browserProxySeq: 0 };
    }
    return { ...mapStatus(await res.json()), statusUrl: url };
  } catch (e) {
    const code = e?.name === "AbortError" ? "timeout" : "offline";
    return { kind: "offline", code, statusUrl: url, proxyReady: false, browserProxyArmed: false, browserProxySeq: 0 };
  } finally {
    clearTimeout(t);
  }
}
