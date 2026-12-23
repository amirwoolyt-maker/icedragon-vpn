// Firefox background (MV2, persistent page). proxy.onRequest routes requests to
// the local IceDragon Core proxy (SOCKS5 first, HTTP as failover).

import { Engine } from "../shared/engine.js";
import { createMessageHandler } from "../shared/messages.js";
import { decideRoute, hostOf } from "../shared/routing.js";
import { CORE } from "../shared/constants.js";

const api = browser;

function setIcon(on) {
  const s = on ? "" : "-off";
  (api.action || api.browserAction)?.setIcon?.({
    path: {
      16: `assets/icons/icon${s}16.png`,
      32: `assets/icons/icon${s}32.png`,
      48: `assets/icons/icon${s}48.png`,
    },
  });
}

let active = false;
let current = { host: CORE.host, port: CORE.proxyPort, routeCfg: null };

function onRequest(details) {
  if (!active || !current.routeCfg) return { type: "direct" };
  if (decideRoute(hostOf(details.url), current.routeCfg) !== "proxy") return { type: "direct" };
  return [
    { type: "socks", host: current.host, port: current.port, proxyDNS: true, failoverTimeout: 5 },
    { type: "http", host: current.host, port: current.port, failoverTimeout: 5 },
  ];
}

api.proxy.onRequest.addListener(onRequest, { urls: ["<all_urls>"] });
let onErrTimer = null;
api.proxy.onError?.addListener((e) => {
  console.warn("[IceDragon] proxy error:", e.message);
  if (onErrTimer) return;
  onErrTimer = setTimeout(() => {
    onErrTimer = null;
    engine.refresh();
    ensureEventStream();
  }, 1000);
});

const proxy = {
  async isControlled() {
    return { controlled: active, mode: active ? "onRequest" : "direct" };
  },
  async enable({ host, port, routeCfg }) {
    current = { host, port, routeCfg };
    active = true;
    setIcon(true);
    return { controlled: true, mode: "onRequest" };
  },
  async disable() {
    active = false;
    current.routeCfg = null;
    if (api.proxy?.settings?.clear) {
      await api.proxy.settings.clear({}).catch(() => {});
    }
    setIcon(false);
    return { cleared: !active, controlled: active, mode: "direct" };
  },
};

const storage = {
  get: (keys) => api.storage.local.get(keys),
  set: (obj) => api.storage.local.set(obj),
};

const privacy = {
  async apply(cfg) {
    try {
      const p = api.privacy?.network?.webRTCIPHandlingPolicy;
      if (!p || !cfg?.webrtcProtect) return;
      await p.set({ value: "disable_non_proxied_udp" });
    } catch {
      /* optional permission */
    }
  },
  async restore() {
    try {
      const p = api.privacy?.network?.webRTCIPHandlingPolicy;
      if (!p) return;
      await p.clear({});
    } catch {
      /* optional permission */
    }
  },
};

const engine = new Engine({ storage, proxy, privacy }, {
  onChange: (state) => {
    setIcon(
      (state.conn.status === "connected" && state.core.kind === "ready") ||
      Boolean(state.conn.browserControlled)
    );
  },
});
const handle = createMessageHandler(engine);

api.runtime.onMessage.addListener((msg) => handle(msg));

api.alarms.create("icedragon-tick", { periodInMinutes: 0.5 });
api.alarms.onAlarm.addListener((a) => {
  if (a.name === "icedragon-tick") {
    engine.tick();
    ensureEventStream();
  }
});
api.runtime.onStartup.addListener(() => {
  engine.maybeAutoConnect();
  ensureEventStream();
});
api.runtime.onInstalled?.addListener(() => {
  engine.refresh();
  ensureEventStream();
});

let sseRunning = false;
let sseRetryDelay = 1500;

async function ensureEventStream() {
  if (sseRunning) return;
  if (engine.s.core?.kind === "login") return;
  sseRunning = true;
  try {
    while (true) {
      if (engine.s.core?.kind === "login") return;
      const ctrl = new AbortController();
      let idleTimer = null;
      const resetIdle = () => {
        if (idleTimer) clearTimeout(idleTimer);
        idleTimer = setTimeout(() => {
          try { ctrl.abort(); } catch {}
        }, 45000);
      };
      try {
        resetIdle();
        const res = await fetch(engine.eventsUrl(), {
          cache: "no-store",
          credentials: "omit",
          headers: { Accept: "text/event-stream" },
          signal: ctrl.signal,
        });
        if (res.status === 401 || res.status === 403) {
          await engine.refresh();
          return;
        }
        if (!res.ok || !res.body) {
          await engine.refresh();
          if (engine.s.core?.kind === "login") return;
          throw new Error(`sse status ${res.status}`);
        }
        sseRetryDelay = 1500;
        const reader = res.body.getReader();
        const decoder = new TextDecoder();
        let buf = "";
        while (true) {
          const { done, value } = await reader.read();
          if (done) break;
          resetIdle();
          buf += decoder.decode(value, { stream: true });
          const frames = buf.split(/\r?\n\r?\n/);
          buf = frames.pop() || "";
          for (const frame of frames) {
            for (const line of frame.split(/\r?\n/)) {
              if (line.startsWith("data: ")) {
                try {
                  const json = JSON.parse(line.slice(6));
                  await engine.applyCoreSnapshot(json);
                } catch {}
              }
            }
          }
        }
        await engine.refresh();
      } catch {
        await engine.refresh();
      } finally {
        if (idleTimer) clearTimeout(idleTimer);
      }
      await new Promise((r) => setTimeout(r, sseRetryDelay));
      sseRetryDelay = Math.min(sseRetryDelay * 2, 15000);
    }
  } finally {
    sseRunning = false;
  }
}

engine.ready.then(() => {
  setIcon(
    (engine.s.conn.status === "connected" && engine.s.core.kind === "ready") ||
    Boolean(engine.s.conn.browserControlled)
  );
  ensureEventStream();
});
