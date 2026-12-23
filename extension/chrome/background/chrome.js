// Chromium background (MV3 service worker). A PAC script points the browser at
// the local IceDragon Core proxy; no proxy authentication is involved.

import { Engine } from "../shared/engine.js";
import { createMessageHandler } from "../shared/messages.js";
import { createChromeProxyAdapter } from "../shared/chrome_proxy.js";

const api = chrome;

function setIcon(on) {
  const s = on ? "" : "-off";
  api.action?.setIcon?.({
    path: {
      16: `assets/icons/icon${s}16.png`,
      32: `assets/icons/icon${s}32.png`,
      48: `assets/icons/icon${s}48.png`,
    },
  });
}

const proxy = createChromeProxyAdapter(api.proxy.settings, setIcon);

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
      /* optional */
    }
  },
  async restore() {
    try {
      const p = api.privacy?.network?.webRTCIPHandlingPolicy;
      if (!p) return;
      await p.clear({});
    } catch {
      /* optional */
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

api.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
  handle(msg).then(sendResponse);
  return true;
});

if (api.proxy?.settings?.onChange) {
  api.proxy.settings.onChange.addListener(() => {
    engine.reconcileProxyState();
  });
}

let proxyErrTimer = null;
if (api.proxy?.onProxyError) {
  api.proxy.onProxyError.addListener(() => {
    // Immediately wake & reconcile against Core whenever Chrome hits a dead
    // local proxy, clearing stale PAC rules without waiting for the alarm.
    if (proxyErrTimer) return;
    proxyErrTimer = setTimeout(() => {
      proxyErrTimer = null;
      engine.refresh();
      ensureEventStream();
    }, 300);
  });
}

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

let sseAbort = null;
let sseRunning = false;
let sseRetryDelay = 1500;

async function ensureEventStream() {
  if (sseRunning) return;
  if (engine.s.core?.kind === "login") return;
  sseRunning = true;
  try {
    while (true) {
      if (engine.s.core?.kind === "login") return;
      sseAbort = new AbortController();
      let idleTimer = null;
      const resetIdle = () => {
        if (idleTimer) clearTimeout(idleTimer);
        idleTimer = setTimeout(() => {
          try { sseAbort?.abort(); } catch {}
        }, 45000);
      };
      try {
        resetIdle();
        const res = await fetch(engine.eventsUrl(), {
          cache: "no-store",
          credentials: "omit",
          headers: { Accept: "text/event-stream" },
          signal: sseAbort.signal,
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
                } catch {
                  // ignore malformed event frame
                }
              }
            }
          }
        }
        // Stream ended (Core stopped or restarted) -> immediately clear proxy if down.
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
