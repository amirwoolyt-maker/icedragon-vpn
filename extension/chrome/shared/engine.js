import { ALWAYS_DIRECT_HOSTS, CORE, DEFAULT_SETTINGS, MODES, eventsUrlForStatusUrl } from "./constants.js";
import { discoverCore, fetchCore, mapStatus } from "./core.js";
import { buildRouteConfig, hostOf, normalizeEntry, normalizeList } from "./routing.js";

const KEYS = ["settings", "conn"];

export class EngineError extends Error {
  constructor(message, code) {
    super(message);
    this.code = code;
  }
}

/**
 * Single-source-of-truth proxy state machine shared by Chrome and Firefox.
 *
 * Every connect, disconnect, worker wake-up, Core SSE push, popup refresh, and
 * periodic alarm reconciles `this.s.conn` against BOTH Core's `proxy_ready` /
 * `browser_proxy_armed` state AND the browser's live `proxy.settings`.
 *
 * When Core disconnects, exits, switches to `tg_proxy` or DNS-only, or
 * becomes unreachable, browser proxy settings are cleared immediately and
 * verified via `proxy.disable()` so browser traffic never deadlocks.
 */
export class Engine {
  constructor(adapters, deps = {}) {
    this.a = adapters;
    this.fetchImpl = deps.fetch || adapters.fetch || globalThis.fetch?.bind(globalThis);
    this.onChange = deps.onChange || (() => {});
    this.activeStatusUrl = deps.statusUrl || CORE.statusUrl;
    this.apiPorts = deps.apiPortCandidates || CORE.apiPortCandidates;
    this.s = {
      settings: { ...DEFAULT_SETTINGS },
      conn: {
        status: "disconnected",
        desired: false,
        appArmed: false,
        suppressedSeq: 0,
        browserControlled: false,
        since: 0,
        error: "",
        errorCode: "",
      },
      core: {
        kind: "offline",
        proxyReady: false,
        browserProxyArmed: false,
        browserProxySeq: 0,
      },
    };
    this._q = Promise.resolve();
    this.ready = this._run(() => this._load());
  }

  _run(fn) {
    const p = this._q.then(fn, fn);
    this._q = p.catch(() => {});
    return p;
  }

  eventsUrl() {
    return eventsUrlForStatusUrl(this.activeStatusUrl);
  }

  async _fetchLiveCore() {
    const first = await fetchCore(this.activeStatusUrl, this.fetchImpl);
    if (first.kind !== "offline") {
      if (first.statusUrl) this.activeStatusUrl = first.statusUrl;
      return first;
    }
    const fallbacks = (this.apiPorts || []).filter(
      (p) => `http://${CORE.host}:${p}/api/status` !== this.activeStatusUrl,
    );
    if (fallbacks.length > 0) {
      const found = await discoverCore(this.fetchImpl, `http://${CORE.host}:${fallbacks[0]}/api/status`, fallbacks, 1200);
      if (found.kind !== "offline" && found.statusUrl) {
        this.activeStatusUrl = found.statusUrl;
        return found;
      }
    }
    return first;
  }

  _hostPort() {
    return { host: CORE.host, port: this.s.core.port || CORE.proxyPort };
  }

  routeConfig() {
    return buildRouteConfig(this.s.settings, [...ALWAYS_DIRECT_HOSTS]);
  }

  async _isBrowserProxyControlled() {
    if (typeof this.a.proxy?.isControlled === "function") {
      try {
        const res = await this.a.proxy.isControlled();
        return Boolean(res?.controlled && res?.mode !== "direct" && res?.mode !== "system");
      } catch {
        // Fail-safe: if proxy state cannot be read, assume controlled rather than silently clearing state.
        return true;
      }
    }
    return false;
  }

  async _syncPrivacy(connected) {
    const protectOn = Boolean(connected && this.s.settings.webrtcProtect);
    if (protectOn) {
      await this.a.privacy?.apply?.({ webrtcProtect: true });
      await this.a.privacy?.protect?.(true);
    } else {
      await this.a.privacy?.restore?.();
      await this.a.privacy?.protect?.(false);
    }
  }

  async _applyProxy() {
    const { host, port } = this._hostPort();
    const res = await this.a.proxy.enable({ host, port, routeCfg: this.routeConfig() });
    const controlled = res?.controlled !== undefined ? Boolean(res.controlled) : true;
    this.s.conn.browserControlled = controlled;
    if (!controlled) {
      throw new EngineError("Browser refused or cleared the proxy setting.", "proxy_not_controlled");
    }
    this.s.conn.endpoint = `${host}:${port}`;
    await this._syncPrivacy(true).catch(() => {});
    return res;
  }

  async _clearProxyVerified() {
    const res = await this.a.proxy.disable();
    const stillProxied = Boolean(
      res?.controlled && res?.mode !== "direct" && res?.mode !== "system"
    );
    this.s.conn.browserControlled = stillProxied;
    if (!stillProxied) this.s.conn.endpoint = "";
    await this._syncPrivacy(false).catch(() => {});
    return res;
  }

  async _load() {
    const saved = await this.a.storage.get(KEYS);
    if (saved.settings) this.s.settings = { ...DEFAULT_SETTINGS, ...saved.settings };
    if (saved.conn) this.s.conn = { ...this.s.conn, ...saved.conn };

    // On service worker cold-start, ALWAYS query live Core & reconcile before
    // keeping or applying any proxy configuration. Never blindly re-apply stale
    // PAC settings after a crash or closed app.
    if (!this.s.conn.desired) {
      this.s.conn.status = "disconnected";
      this.s.conn.appArmed = false;
      await this._clearProxyVerified().catch(() => {});
      await this._save("conn");
    }
    await this._syncWithCoreInternal();
  }

  async _save(...keys) {
    const obj = {};
    for (const k of keys.length ? keys : KEYS) obj[k] = this.s[k];
    await this.a.storage.set(obj);
  }

  getState() {
    return {
      settings: structuredClone(this.s.settings),
      conn: structuredClone(this.s.conn),
      core: structuredClone(this.s.core),
    };
  }

  async _syncWithCoreInternal(preloadedCore = null) {
    const core = preloadedCore || (await this._fetchLiveCore());
    if (core.statusUrl && core.kind !== "offline") this.activeStatusUrl = core.statusUrl;
    this.s.core = core;

    let browserActive = await this._isBrowserProxyControlled();
    let changed = this.s.conn.browserControlled !== browserActive;
    this.s.conn.browserControlled = browserActive;

    const isLogin = core.kind === "login";
    if (Boolean(this.s.conn.authRequired) !== isLogin) {
      this.s.conn.authRequired = isLogin;
      changed = true;
    }

    if (core.kind !== "ready") {
      // Core is off, starting, tg_proxy, DNS-only, login, error, or offline.
      // Clear browser proxy immediately so browser traffic flows DIRECT.
      if (
        this.s.conn.desired ||
        this.s.conn.status !== "disconnected" ||
        this.s.conn.appArmed ||
        this.s.conn.suppressedSeq !== 0 ||
        browserActive
      ) {
        let clearErr = null;
        try {
          await this._clearProxyVerified();
          browserActive = await this._isBrowserProxyControlled();
          this.s.conn.browserControlled = browserActive;
          this.s.conn.error = browserActive
            ? "Proxy remained controlled by extension"
            : isLogin
              ? (core.message || "The core requires a dashboard login; the extension cannot read its status.")
              : "";
          this.s.conn.errorCode = browserActive ? "clear_failed" : (isLogin ? "core_login" : "");
        } catch (e) {
          clearErr = e;
          browserActive = await this._isBrowserProxyControlled();
          this.s.conn.browserControlled = browserActive;
          this.s.conn.error = String(e?.message || e);
          this.s.conn.errorCode = "clear_failed";
        }
        this.s.conn.desired = false;
        this.s.conn.appArmed = false;
        this.s.conn.suppressedSeq = 0;
        this.s.conn.status = (clearErr || browserActive) ? "error" : "disconnected";
        this.s.conn.since = 0;
        changed = true;
      } else if (isLogin && this.s.conn.errorCode !== "core_login") {
        this.s.conn.errorCode = "core_login";
        this.s.conn.error = core.message || "The core requires a dashboard login; the extension cannot read its status.";
        changed = true;
      } else if (!isLogin && this.s.conn.errorCode === "core_login") {
        this.s.conn.errorCode = "";
        this.s.conn.error = "";
        changed = true;
      }
      if (changed) await this._save("conn");
      this.onChange(this.getState());
      return this.getState();
    }
    if (this.s.conn.errorCode === "core_login") {
      this.s.conn.errorCode = "";
      this.s.conn.error = "";
      changed = true;
    }

    // Core is proxy-ready. Handle app-driven arming / disarming first.
    const desiredEndpoint = (() => {
      try {
        const { host, port } = this._hostPort();
        return `${host}:${port}`;
      } catch {
        return "";
      }
    })();
    const endpointChanged = Boolean(this.s.conn.endpoint && desiredEndpoint && this.s.conn.endpoint !== desiredEndpoint);
    if (core.browserProxyArmed) {
      const seq = Number(core.browserProxySeq || 0);
      const suppressed = seq > 0 && seq === this.s.conn.suppressedSeq;
      if (!suppressed && (!this.s.conn.desired || this.s.conn.status !== "connected" || !browserActive || endpointChanged)) {
        try {
          await this._applyProxy();
          this.s.conn.desired = true;
          this.s.conn.appArmed = true;
          this.s.conn.status = "connected";
          this.s.conn.since = this.s.conn.since || Date.now();
          this.s.conn.error = "";
          this.s.conn.errorCode = "";
          changed = true;
        } catch (e) {
          this.s.conn.status = "error";
          this.s.conn.error = String(e?.message || e);
          this.s.conn.errorCode = "proxy_apply_failed";
          changed = true;
        }
      } else if (!this.s.conn.appArmed && !suppressed) {
        this.s.conn.appArmed = true;
        changed = true;
      }
    } else {
      if (this.s.conn.suppressedSeq !== 0) {
        this.s.conn.suppressedSeq = 0;
        changed = true;
      }
      if (this.s.conn.appArmed) {
        // App explicitly disarmed browser proxy (e.g., toggled off / switched mode).
        let clearErr = null;
        try {
          await this._clearProxyVerified();
          browserActive = await this._isBrowserProxyControlled();
          this.s.conn.browserControlled = browserActive;
          this.s.conn.error = browserActive ? "Proxy remained controlled by extension" : "";
          this.s.conn.errorCode = browserActive ? "clear_failed" : "";
        } catch (e) {
          clearErr = e;
          browserActive = await this._isBrowserProxyControlled();
          this.s.conn.browserControlled = browserActive;
          this.s.conn.error = String(e?.message || e);
          this.s.conn.errorCode = "clear_failed";
        }
        this.s.conn.desired = false;
        this.s.conn.appArmed = false;
        this.s.conn.status = (clearErr || browserActive) ? "error" : "disconnected";
        this.s.conn.since = 0;
        changed = true;
      } else if (this.s.conn.desired) {
        // Manual popup toggle while Core was ready: verify proxy is actually applied and endpoint matches.
        if ((!browserActive && typeof this.a.proxy?.isControlled === "function") || endpointChanged) {
          try {
            await this._applyProxy();
            this.s.conn.status = "connected";
            this.s.conn.since = this.s.conn.since || Date.now();
            this.s.conn.error = "";
            this.s.conn.errorCode = "";
          } catch (e) {
            this.s.conn.desired = false;
            this.s.conn.status = "error";
            this.s.conn.since = 0;
            this.s.conn.error = String(e?.message || e);
            this.s.conn.errorCode = e?.code || "proxy_apply_failed";
          }
          changed = true;
        } else if (this.s.conn.status !== "connected") {
          this.s.conn.status = "connected";
          this.s.conn.since = this.s.conn.since || Date.now();
          changed = true;
        }
      } else if (browserActive) {
        // Extension shouldn't hold proxy settings when neither app nor user wants it.
        await this._clearProxyVerified().catch(() => {});
        this.s.conn.browserControlled = await this._isBrowserProxyControlled();
        changed = true;
      }
    }

    if (changed) await this._save("conn");
    this.onChange(this.getState());
    return this.getState();
  }

  refresh() {
    return this._run(() => this._syncWithCoreInternal());
  }

  refreshCore() {
    return this.refresh();
  }

  applyCoreSnapshot(statusJson) {
    const core = statusJson ? mapStatus(statusJson) : {
      kind: "offline",
      code: "offline",
      proxyReady: false,
      browserProxyArmed: false,
      browserProxySeq: 0,
    };
    return this._run(() => this._syncWithCoreInternal(core));
  }

  reconcileProxyState() {
    return this._run(async () => {
      let browserActive = await this._isBrowserProxyControlled();
      let changed = this.s.conn.browserControlled !== browserActive;
      this.s.conn.browserControlled = browserActive;

      if (!this.s.conn.desired && browserActive) {
        await this._clearProxyVerified().catch(() => {});
        browserActive = await this._isBrowserProxyControlled();
        this.s.conn.browserControlled = browserActive;
        this.s.conn.status = browserActive ? "error" : "disconnected";
        this.s.conn.since = 0;
        changed = true;
      } else if (this.s.conn.desired && this.s.core.kind !== "ready") {
        await this._clearProxyVerified().catch(() => {});
        browserActive = await this._isBrowserProxyControlled();
        this.s.conn.browserControlled = browserActive;
        this.s.conn.desired = false;
        this.s.conn.appArmed = false;
        this.s.conn.status = browserActive ? "error" : "disconnected";
        this.s.conn.since = 0;
        changed = true;
      } else if (this.s.conn.desired && this.s.core.kind === "ready" && !browserActive && typeof this.a.proxy?.isControlled === "function") {
        // Verify live Core before ever re-applying a proxy configuration:
        // a stale cached core.kind="ready" must never resurrect a dead PAC lock.
        const liveCore = await this._fetchLiveCore();
        this.s.core = liveCore;
        if (liveCore.kind !== "ready" || (this.s.conn.appArmed && !liveCore.browserProxyArmed)) {
          await this._clearProxyVerified().catch(() => {});
          this.s.conn.browserControlled = await this._isBrowserProxyControlled();
          this.s.conn.desired = false;
          this.s.conn.appArmed = false;
          if (liveCore.kind !== "ready") this.s.conn.suppressedSeq = 0;
          this.s.conn.status = this.s.conn.browserControlled ? "error" : "disconnected";
          this.s.conn.since = 0;
        } else {
          try {
            await this._applyProxy();
          } catch (e) {
            this.s.conn.desired = false;
            this.s.conn.status = "error";
            this.s.conn.error = String(e?.message || e);
            this.s.conn.errorCode = e?.code || "proxy_apply_failed";
          }
        }
        changed = true;
      }
      if (changed) await this._save("conn");
      this.onChange(this.getState());
      return this.getState();
    });
  }

  connect() {
    return this._run(async () => {
      const core = await this._fetchLiveCore();
      this.s.core = core;
      const fail = {
        offline: ["core_offline", "IceDragon core is not running."],
        login: ["core_login", "The core requires a dashboard login; the extension cannot read its status."],
        off: ["core_off", "The core's proxy is switched off. Turn it on in IceDragon."],
        starting: ["core_starting", "The core is still starting. Try again in a moment."],
        error: ["core_error", core.message || "The core reports an error."],
      }[core.kind];
      if (fail) {
        await this._clearProxyVerified().catch(() => {});
        this.s.conn.desired = false;
        this.s.conn.appArmed = false;
        this.s.conn.status = "error";
        this.s.conn.since = 0;
        this.s.conn.errorCode = fail[0];
        this.s.conn.error = fail[1];
        this.s.conn.browserControlled = await this._isBrowserProxyControlled();
        await this._save("conn");
        this.onChange(this.getState());
        return this.getState();
      }
      try {
        this.s.conn.desired = true;
        this.s.conn.appArmed = Boolean(core.browserProxyArmed);
        this.s.conn.suppressedSeq = 0;
        this.s.conn.status = "connected";
        this.s.conn.since = Date.now();
        this.s.conn.error = "";
        this.s.conn.errorCode = "";
        await this._applyProxy();
      } catch (e) {
        await this._clearProxyVerified().catch(() => {});
        this.s.conn.desired = false;
        this.s.conn.appArmed = false;
        this.s.conn.status = "error";
        this.s.conn.since = 0;
        this.s.conn.errorCode = "proxy_apply_failed";
        this.s.conn.error = String(e?.message || e);
      }
      await this._save("conn");
      this.onChange(this.getState());
      return this.getState();
    });
  }

  disconnect() {
    return this._run(async () => {
      if (this.s.core?.browserProxySeq) {
        this.s.conn.suppressedSeq = Number(this.s.core.browserProxySeq);
      } else {
        const live = await this._fetchLiveCore().catch(() => null);
        if (live?.browserProxySeq) {
          this.s.core = live;
          this.s.conn.suppressedSeq = Number(live.browserProxySeq);
        }
      }
      let clearErr = null;
      try {
        await this._clearProxyVerified();
      } catch (e) {
        clearErr = e;
      }
      const browserActive = await this._isBrowserProxyControlled();
      Object.assign(this.s.conn, {
        desired: false,
        appArmed: false,
        browserControlled: browserActive,
        status: (clearErr || browserActive) ? "error" : "disconnected",
        since: 0,
        error: clearErr ? String(clearErr?.message || clearErr) : (browserActive ? "Proxy remained controlled by extension" : ""),
        errorCode: (clearErr || browserActive) ? "clear_failed" : "",
      });
      await this._save("conn");
      this.onChange(this.getState());
      return this.getState();
    });
  }

  /** Periodic check (alarm): keeps Core state & browser proxy synchronized. */
  tick() {
    return this._run(() => this._syncWithCoreInternal());
  }

  async _reapply() {
    if (this.s.conn.status !== "connected" || this.s.core.kind !== "ready") return;
    await this._applyProxy();
  }

  maybeAutoConnect() {
    return this._run(async () => {
      await this._syncWithCoreInternal();
      if (this.s.settings.autoConnect && !this.s.conn.desired && this.s.core.kind === "ready") {
        const seq = Number(this.s.core.browserProxySeq || 0);
        const suppressed = seq > 0 && seq === this.s.conn.suppressedSeq;
        if (!suppressed) {
          try {
            await this._applyProxy();
            this.s.conn.desired = true;
            this.s.conn.status = "connected";
            this.s.conn.since = Date.now();
            this.s.conn.error = "";
            this.s.conn.errorCode = "";
          } catch (e) {
            this.s.conn.desired = false;
            this.s.conn.status = "error";
            this.s.conn.error = String(e?.message || e);
            this.s.conn.errorCode = e?.code || "proxy_apply_failed";
          }
          await this._save("conn");
        }
      }
      this.onChange(this.getState());
      return this.getState();
    });
  }

  setMode(mode) {
    return this._run(async () => {
      if (!Object.values(MODES).includes(mode)) throw new EngineError("Unknown mode.", "bad_mode");
      this.s.settings.mode = mode;
      await this._save("settings");
      await this._reapply();
      return this.getState();
    });
  }

  setLists({ whitelist, blacklist }) {
    return this._run(async () => {
      const res = {};
      for (const [key, val] of [["whitelist", whitelist], ["blacklist", blacklist]]) {
        if (val === undefined) continue;
        const { list, invalid } = normalizeList(val);
        this.s.settings[key] = list;
        res[key] = invalid;
      }
      await this._save("settings");
      await this._reapply();
      return { state: this.getState(), invalid: res };
    });
  }

  /** Add the active tab's host to the list the current mode uses. */
  addHost(url) {
    return this._run(async () => {
      const host = normalizeEntry(hostOf(url));
      if (!host) throw new EngineError("This page has no domain that can be added.", "bad_host");
      const key = this.s.settings.mode === MODES.BLACKLIST ? "blacklist" : "whitelist";
      const set = new Set(this.s.settings[key]);
      set.add(host);
      this.s.settings[key] = [...set];
      await this._save("settings");
      await this._reapply();
      return { host, list: key, state: this.getState() };
    });
  }

  setSettings(patch) {
    return this._run(async () => {
      for (const k of ["lang", "webrtcProtect", "autoConnect"]) {
        if (k in patch) this.s.settings[k] = patch[k];
      }
      await this._save("settings");
      if (this.s.conn.status === "connected" && this.s.core.kind === "ready") {
        await this._applyProxy();
      }
      return this.getState();
    });
  }
}
