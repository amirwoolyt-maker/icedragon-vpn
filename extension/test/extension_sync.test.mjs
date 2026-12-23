import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { mapStatus } from "../chrome/shared/core.js";
import { Engine } from "../chrome/shared/engine.js";
import { createChromeProxyAdapter } from "../chrome/shared/chrome_proxy.js";

function createFakeChromeProxy({ stickOnClear = false } = {}) {
  const calls = [];
  const icons = [];
  let state = { levelOfControl: "controllable_by_this_extension", value: { mode: "system" } };
  const fakeSettingsApi = {
    async get() {
      calls.push({ op: "get" });
      return structuredClone(state);
    },
    async set(details) {
      calls.push({ op: "set", mode: details?.value?.mode || "", details });
      state = {
        levelOfControl: "controlled_by_this_extension",
        value: structuredClone(details.value),
      };
    },
    async clear() {
      calls.push({ op: "clear" });
      if (!stickOnClear) {
        state = { levelOfControl: "controllable_by_this_extension", value: { mode: "system" } };
      }
    },
  };
  return {
    calls,
    icons,
    getState: () => structuredClone(state),
    forceStalePac: () => {
      state = {
        levelOfControl: "controlled_by_this_extension",
        value: { mode: "pac_script", pacScript: { data: "stale", mandatory: true } },
      };
    },
    adapter: createChromeProxyAdapter(fakeSettingsApi, (on) => icons.push(on)),
  };
}

function createMemoryStorage(initial = {}) {
  const data = structuredClone(initial);
  return {
    get: async (keys) => {
      const out = {};
      for (const k of keys) if (k in data) out[k] = structuredClone(data[k]);
      return out;
    },
    set: async (obj) => {
      Object.assign(data, structuredClone(obj));
    },
    dump: () => structuredClone(data),
  };
}

describe("mapStatus", () => {
  it("reports kind=off for tg_proxy and DNS-only even if running", () => {
    const tg = mapStatus({
      state: { phase: "running" },
      engine_mode: "tg_proxy",
      proxy: null,
      proxy_ready: false,
    });
    assert.equal(tg.kind, "off");
    assert.equal(tg.proxyReady, false);

    const dnsOnly = mapStatus({
      state: { phase: "off" },
      engine_mode: "mozilla",
      system_dns: { active: true, scope: "os_system" },
      proxy_ready: false,
    });
    assert.equal(dnsOnly.kind, "off");
    assert.equal(dnsOnly.sysDnsActive, true);
  });

  it("reports ready only when proxy listener is up and armed matches", () => {
    const ready = mapStatus({
      state: { phase: "running" },
      engine_mode: "mozilla",
      proxy: { listen: "127.0.0.1:10810", country_code: "NL" },
      proxy_ready: true,
      browser_proxy_armed: true,
      browser_proxy_seq: 3,
    });
    assert.equal(ready.kind, "ready");
    assert.equal(ready.browserProxyArmed, true);
    assert.equal(ready.browserProxySeq, 3);
  });
});

describe("Extension Engine Single-Source-of-Truth & Disconnect Sync", () => {
  it("clears stale Chrome PAC lock on cold start when Core is off or unreachable", async () => {
    const storage = createMemoryStorage({
      conn: { desired: true, status: "connected", appArmed: true, suppressedSeq: 0, since: 1000 },
    });
    const fakeProxy = createFakeChromeProxy();
    fakeProxy.forceStalePac();

    const engine = new Engine(
      { storage, proxy: fakeProxy.adapter },
      { fetch: async () => ({ ok: true, json: async () => ({ state: { phase: "off" }, proxy_ready: false }) }) },
    );
    await engine.ready;

    const st = engine.getState();
    assert.equal(st.conn.status, "disconnected");
    assert.equal(st.conn.desired, false);
    assert.equal(st.conn.appArmed, false);
    assert.equal(fakeProxy.getState().value.mode, "system");
  });

  it("auto-arms on SSE/status browser_proxy_armed=true and clears immediately on disconnect or tg_proxy switch", async () => {
    const storage = createMemoryStorage();
    const fakeProxy = createFakeChromeProxy();
    let coreJson = {
      state: { phase: "off" },
      proxy_ready: false,
      browser_proxy_armed: false,
      browser_proxy_seq: 0,
    };

    const engine = new Engine(
      { storage, proxy: fakeProxy.adapter },
      { fetch: async () => ({ ok: true, json: async () => coreJson }) },
    );
    await engine.ready;
    assert.equal(engine.getState().conn.status, "disconnected");

    // App turns Browser Proxy ON -> SSE snapshot arrives
    await engine.applyCoreSnapshot({
      state: { phase: "running" },
      engine_mode: "profiles",
      proxy: { listen: "127.0.0.1:10810" },
      proxy_ready: true,
      browser_proxy_armed: true,
      browser_proxy_seq: 1,
    });
    assert.equal(engine.getState().conn.status, "connected");
    assert.equal(fakeProxy.getState().value.mode, "pac_script");

    // App switches to Telegram Proxy (tg_proxy) -> must immediately clear Chrome proxy!
    await engine.applyCoreSnapshot({
      state: { phase: "running" },
      engine_mode: "tg_proxy",
      proxy: null,
      proxy_ready: false,
      browser_proxy_armed: false,
      browser_proxy_seq: 1,
    });
    assert.equal(engine.getState().conn.status, "disconnected");
    assert.equal(engine.getState().conn.desired, false);
    assert.equal(fakeProxy.getState().value.mode, "system");
  });

  it("uses direct mode fallback if chrome.proxy.settings.clear retains controlled_by_this_extension", async () => {
    const storage = createMemoryStorage();
    const fakeProxy = createFakeChromeProxy({ stickOnClear: true });

    const engine = new Engine(
      { storage, proxy: fakeProxy.adapter },
      { fetch: async () => ({
          ok: true,
          json: async () => ({
            state: { phase: "running" },
            proxy: { listen: "127.0.0.1:10810" },
            proxy_ready: true,
            browser_proxy_armed: true,
            browser_proxy_seq: 2,
          }),
        }) },
    );
    await engine.ready;
    assert.equal(fakeProxy.getState().value.mode, "pac_script");

    await engine.disconnect();
    assert.equal(engine.getState().conn.status, "disconnected");
    assert.equal(fakeProxy.getState().value.mode, "direct");
    assert.ok(fakeProxy.calls.some((c) => c.op === "set" && c.mode === "direct"));
  });

  it("clears browser proxy when Core crashes / becomes unreachable", async () => {
    const storage = createMemoryStorage();
    const fakeProxy = createFakeChromeProxy();
    let online = true;

    const engine = new Engine(
      { storage, proxy: fakeProxy.adapter },
      {
        fetch: async () => {
          if (!online) throw new Error("ECONNREFUSED");
          return {
            ok: true,
            json: async () => ({
              state: { phase: "running" },
              proxy: { listen: "127.0.0.1:10810" },
              proxy_ready: true,
              browser_proxy_armed: true,
              browser_proxy_seq: 1,
            }),
          };
        },
      },
    );
    await engine.ready;
    assert.equal(engine.getState().conn.status, "connected");
    assert.equal(fakeProxy.getState().value.mode, "pac_script");

    online = false;
    await engine.tick();
    assert.equal(engine.getState().conn.status, "disconnected");
    assert.equal(engine.getState().conn.desired, false);
    assert.equal(fakeProxy.getState().value.mode, "system");
  });

  it("does not re-arm after user manually disconnects in popup until next app activation seq", async () => {
    const storage = createMemoryStorage();
    const fakeProxy = createFakeChromeProxy();
    const snap = (seq) => ({
      state: { phase: "running" },
      proxy: { listen: "127.0.0.1:10810" },
      proxy_ready: true,
      browser_proxy_armed: true,
      browser_proxy_seq: seq,
    });

    const engine = new Engine(
      { storage, proxy: fakeProxy.adapter },
      { fetch: async () => ({ ok: true, json: async () => snap(5) }) },
    );
    await engine.ready;
    assert.equal(engine.getState().conn.status, "connected");

    // Manual popup toggle OFF sets suppressedSeq = 5
    await engine.disconnect();
    assert.equal(engine.getState().conn.status, "disconnected");
    assert.equal(engine.getState().conn.suppressedSeq, 5);

    // Next alarm tick with same seq=5 must respect user's manual disconnect
    await engine.tick();
    assert.equal(engine.getState().conn.status, "disconnected");

    // Fresh app activation increments seq=6 -> re-arms!
    await engine.applyCoreSnapshot(snap(6));
    assert.equal(engine.getState().conn.status, "connected");
  });
});


(await import("node:test")).test("mapStatus preserves country, ip, and quota fields and fetchCore maps 401/403 & network errors", async () => {
  const assertMod = (await import("node:assert/strict")).default;
  const { mapStatus, fetchCore } = await import("../chrome/shared/core.js");

  const mapped = mapStatus({
    state: { phase: "running" },
    proxy: {
      listen: "127.0.0.1:8118",
      country_code: "de",
      country_name: "Germany",
      city_name: "Frankfurt",
      transport: "socks",
    },
    exit: { ipv4: "198.51.100.42" },
    active_account: {
      usage: {
        unlimited: false,
        limit_bytes: 5000,
        remaining_bytes: 2500,
        reset_at: "2026-12-31T00:00:00Z",
      },
    },
    engine_mode: "mozilla",
    browser_proxy_armed: true,
    browser_proxy_seq: 9,
  });

  assertMod.equal(mapped.kind, "ready");
  assertMod.deepEqual(mapped.country, { code: "de", name: "Germany", city: "Frankfurt" });
  assertMod.equal(mapped.ip, "198.51.100.42");
  assertMod.equal(mapped.quota.limit, 5000);
  assertMod.equal(mapped.quota.remaining, 2500);
  assertMod.equal(mapped.quota.reset, Date.parse("2026-12-31T00:00:00Z"));

  const login401 = await fetchCore(async () => ({ status: 401, ok: false }));
  assertMod.equal(login401.kind, "login");
  assertMod.equal(login401.code, "login");

  const login403 = await fetchCore(async () => ({ status: 403, ok: false }));
  assertMod.equal(login403.kind, "login");

  const offline = await fetchCore(async () => {
    throw new Error("ECONNREFUSED");
  });
  assertMod.equal(offline.kind, "offline");
  assertMod.equal(offline.code, "offline");
});

(await import("node:test")).test("createMessageHandler handles refresh, state, setLists, addHost, setSettings(webrtcProtect), and suppressedSeq reset", async () => {
  const assertMod = (await import("node:assert/strict")).default;
  const { Engine } = await import("../chrome/shared/engine.js");
  const { createMessageHandler } = await import("../chrome/shared/messages.js");

  let store = {};
  let browserActive = false;
  let privacyEvents = [];
  let coreJson = {
    state: { phase: "running" },
    proxy: { listen: "127.0.0.1:8118" },
    engine_mode: "mozilla",
    browser_proxy_armed: true,
    browser_proxy_seq: 1,
  };

  const adapters = {
    storage: {
      async get(keys) {
        const out = {};
        for (const k of keys) if (k in store) out[k] = structuredClone(store[k]);
        return out;
      },
      async set(obj) {
        for (const [k, v] of Object.entries(obj)) store[k] = structuredClone(v);
      },
    },
    proxy: {
      async enable() {
        browserActive = true;
        return { controlled: true, mode: "pac_script" };
      },
      async disable() {
        browserActive = false;
        return { controlled: false, mode: "system" };
      },
      async isControlled() {
        return { controlled: browserActive, mode: browserActive ? "pac_script" : "system" };
      },
    },
    privacy: {
      async apply({ webrtcProtect }) {
        privacyEvents.push(`apply:${Boolean(webrtcProtect)}`);
      },
      async restore() {
        privacyEvents.push("restore");
      },
    },
  };

  const engine = new Engine(adapters, {
    fetch: async () => ({
      ok: true,
      status: 200,
      async json() {
        return coreJson;
      },
    }),
  });
  await engine.ready;
  const handle = createMessageHandler(engine);

  const refreshed = await handle({ t: "refresh" });
  assertMod.equal(refreshed.ok, true);
  assertMod.equal(refreshed.data.conn.status, "connected");
  assertMod.equal(refreshed.data.conn.browserControlled, true);

  const stateRes = await handle({ t: "state" });
  assertMod.equal(stateRes.ok, true);
  assertMod.equal(stateRes.data.conn.browserControlled, true);

  const listRes = await handle({ t: "setLists", whitelist: ["Example.com", "invalid host!"] });
  assertMod.equal(listRes.ok, true);
  assertMod.deepEqual(listRes.data.state.settings.whitelist, ["example.com"]);
  assertMod.deepEqual(listRes.data.invalid.whitelist, ["invalid host!"]);

  const hostRes = await handle({ t: "addHost", url: "https://app.sub.example.org/dashboard" });
  assertMod.equal(hostRes.ok, true);
  assertMod.equal(hostRes.data.host, "app.sub.example.org");
  assertMod.ok(hostRes.data.state.settings.whitelist.includes("app.sub.example.org"));

  const privOff = await handle({ t: "setSettings", patch: { webrtcProtect: false } });
  assertMod.equal(privOff.ok, true);
  assertMod.equal(privOff.data.settings.webrtcProtect, false);
  assertMod.ok(privacyEvents.includes("restore"));

  const privOn = await handle({ t: "setSettings", patch: { webrtcProtect: true } });
  assertMod.equal(privOn.ok, true);
  assertMod.ok(privacyEvents.includes("apply:true"));

  await handle({ t: "disconnect" });
  assertMod.equal(engine.getState().conn.suppressedSeq, 1);
  assertMod.equal(engine.getState().conn.status, "disconnected");

  coreJson = { state: { phase: "off" }, engine_mode: "mozilla", browser_proxy_armed: false, browser_proxy_seq: 0 };
  await handle({ t: "refresh" });
  assertMod.equal(engine.getState().conn.suppressedSeq, 0);

  coreJson = {
    state: { phase: "running" },
    proxy: { listen: "127.0.0.1:8118" },
    engine_mode: "mozilla",
    browser_proxy_armed: true,
    browser_proxy_seq: 1,
  };
  await handle({ t: "refresh" });
  assertMod.equal(engine.getState().conn.status, "connected");
  assertMod.equal(browserActive, true);

  const bad = await handle({ t: "unknown_cmd" });
  assertMod.equal(bad.ok, false);
  assertMod.equal(bad.code, "bad_action");
});

(await import("node:test")).test("failed proxy disable leaves browserControlled=true and sets conn.status='error'", async () => {
  const assertMod = (await import("node:assert/strict")).default;
  const { Engine } = await import("../chrome/shared/engine.js");

  let store = {};
  let browserActive = true;
  const adapters = {
    storage: {
      async get(keys) {
        const out = {};
        for (const k of keys) if (k in store) out[k] = structuredClone(store[k]);
        return out;
      },
      async set(obj) {
        for (const [k, v] of Object.entries(obj)) store[k] = structuredClone(v);
      },
    },
    proxy: {
      async enable() {
        browserActive = true;
        return { controlled: true, mode: "pac_script" };
      },
      async disable() {
        browserActive = true;
        throw new Error("proxy locked by policy");
      },
      async isControlled() {
        return { controlled: browserActive, mode: "pac_script" };
      },
    },
    privacy: {
      async apply() {},
      async restore() {},
    },
  };

  let coreJson = {
    state: { phase: "running" },
    proxy: { listen: "127.0.0.1:8118" },
    engine_mode: "mozilla",
    browser_proxy_armed: true,
    browser_proxy_seq: 5,
  };

  const engine = new Engine(adapters, {
    fetch: async () => ({
      ok: true,
      status: 200,
      async json() {
        return coreJson;
      },
    }),
  });
  await engine.ready;
  assertMod.equal(engine.getState().conn.status, "connected");

  const st1 = await engine.disconnect();
  assertMod.equal(st1.conn.browserControlled, true);
  assertMod.equal(st1.conn.status, "error");
  assertMod.equal(st1.conn.errorCode, "clear_failed");

  coreJson = { state: { phase: "off" }, engine_mode: "mozilla", browser_proxy_armed: false, browser_proxy_seq: 0 };
  const st2 = await engine.applyCoreSnapshot(coreJson);
  assertMod.equal(st2.conn.browserControlled, true);
  assertMod.equal(st2.conn.status, "error");
  assertMod.equal(st2.conn.errorCode, "clear_failed");
});

(await import("node:test")).test("reconcileProxyState verifies live Core before re-applying proxy when browser drops control", async () => {
  const assertMod = (await import("node:assert/strict")).default;
  const storage = createMemoryStorage();
  const fakeProxy = createFakeChromeProxy();
  let coreOnline = true;
  let coreArmed = true;

  const engine = new Engine(
    { storage, proxy: fakeProxy.adapter },
    {
      fetch: async () => {
        if (!coreOnline) throw new Error("ECONNREFUSED");
        return {
          ok: true,
          json: async () => ({
            state: { phase: "running" },
            proxy: { listen: "127.0.0.1:10810" },
            proxy_ready: true,
            browser_proxy_armed: coreArmed,
            browser_proxy_seq: 9,
          }),
        };
      },
    },
  );
  await engine.ready;
  assertMod.equal(engine.getState().conn.status, "connected");
  assertMod.equal(fakeProxy.getState().value.mode, "pac_script");

  // External proxy clear while Core died (cached core.kind is still "ready"!)
  coreOnline = false;
  await fakeProxy.adapter.disable();
  const setCallsBefore = fakeProxy.calls.filter((c) => c.op === "set" && c.mode === "pac_script").length;

  const st = await engine.reconcileProxyState();
  const setCallsAfter = fakeProxy.calls.filter((c) => c.op === "set" && c.mode === "pac_script").length;

  assertMod.equal(setCallsAfter, setCallsBefore, "must NOT re-apply PAC when live Core is offline");
  assertMod.equal(st.conn.status, "disconnected");
  assertMod.equal(st.conn.desired, false);
  assertMod.equal(st.conn.appArmed, false);
});

(await import("node:test")).test("discovers Core API on fallback port and surfaces 401 dashboard login cleanly", async () => {
  const assertMod = (await import("node:assert/strict")).default;
  const { discoverCore } = await import("../chrome/shared/core.js");
  const { Engine } = await import("../chrome/shared/engine.js");
  const storage = createMemoryStorage();
  const fakeProxy = createFakeChromeProxy();
  const requestedUrls = [];

  // Core moved from 10820 to 10822 (matching CoreProcess._moveApi()).
  const discovered = await discoverCore(async (url) => {
    requestedUrls.push(url);
    if (url === "http://127.0.0.1:10822/api/status") {
      return {
        ok: true,
        status: 200,
        json: async () => ({
          state: { phase: "running" },
          proxy: { listen: "127.0.0.1:10810" },
          proxy_ready: true,
          browser_proxy_armed: true,
          browser_proxy_seq: 7,
        }),
      };
    }
    throw new Error("ECONNREFUSED");
  });
  assertMod.equal(discovered.kind, "ready");
  assertMod.equal(discovered.statusUrl, "http://127.0.0.1:10822/api/status");
  assertMod.deepEqual(requestedUrls, [
    "http://127.0.0.1:10820/api/status",
    "http://127.0.0.1:10821/api/status",
    "http://127.0.0.1:10822/api/status",
  ]);

  // Engine tracks discovered port and exposes matching SSE eventsUrl().
  const engineMoved = new Engine(
    { storage, proxy: fakeProxy.adapter },
    {
      fetch: async (url) => {
        if (url === "http://127.0.0.1:10822/api/status") {
          return {
            ok: true,
            status: 200,
            json: async () => ({
              state: { phase: "running" },
              proxy: { listen: "127.0.0.1:10810" },
              proxy_ready: true,
              browser_proxy_armed: true,
              browser_proxy_seq: 7,
            }),
          };
        }
        throw new Error("ECONNREFUSED");
      },
    },
  );
  await engineMoved.ready;
  assertMod.equal(engineMoved.activeStatusUrl, "http://127.0.0.1:10822/api/status");
  assertMod.equal(engineMoved.eventsUrl(), "http://127.0.0.1:10822/api/events");
  assertMod.equal(engineMoved.getState().conn.status, "connected");

  // HTTP 401 stops probing other ports and surfaces authRequired + core_login cleanly.
  const authUrls = [];
  const engineAuth = new Engine(
    { storage: createMemoryStorage(), proxy: createFakeChromeProxy().adapter },
    {
      fetch: async (url) => {
        authUrls.push(url);
        return { ok: false, status: 401 };
      },
    },
  );
  await engineAuth.ready;
  assertMod.deepEqual(authUrls, ["http://127.0.0.1:10820/api/status"]);
  assertMod.equal(engineAuth.getState().core.kind, "login");
  assertMod.equal(engineAuth.getState().core.authRequired, true);
  assertMod.equal(engineAuth.getState().conn.authRequired, true);
  assertMod.equal(engineAuth.getState().conn.errorCode, "core_login");
  assertMod.ok(engineAuth.getState().conn.error.length > 0);
});
