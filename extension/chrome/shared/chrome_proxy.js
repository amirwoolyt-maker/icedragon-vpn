import { generatePac } from "./routing.js";

/**
 * Wraps `chrome.proxy.settings` with readback verification and an explicit
 * `{ mode: 'direct' }` fallback whenever `clear()` retains stale extension
 * control, preventing browser traffic from ever hanging after disconnect.
 */
export function createChromeProxyAdapter(proxySettingsApi, setIcon = () => {}) {
  return {
    async isControlled() {
      const info = await proxySettingsApi.get({ incognito: false });
      return {
        controlled: info?.levelOfControl === "controlled_by_this_extension",
        mode: info?.value?.mode || "",
        info,
      };
    },
    async enable({ host, port, routeCfg }) {
      const data = generatePac({ host, port }, routeCfg);
      await proxySettingsApi.set({
        value: { mode: "pac_script", pacScript: { data, mandatory: true } },
        scope: "regular",
      });
      const st = await this.isControlled().catch(() => ({ controlled: true, mode: "pac_script" }));
      setIcon(st.controlled);
      return st;
    },
    async disable() {
      let firstErr = null;
      try {
        await proxySettingsApi.clear({ scope: "regular" });
        await proxySettingsApi.clear({ scope: "incognito_persistent" }).catch(() => {});
      } catch (e) {
        firstErr = e;
      }
      let st = await this.isControlled().catch(() => ({ controlled: true, mode: "unknown" }));
      if (st.controlled && st.mode !== "direct" && st.mode !== "system") {
        try {
          await proxySettingsApi.set({ value: { mode: "direct" }, scope: "regular" });
          await proxySettingsApi.clear({ scope: "regular" }).catch(() => {});
        } catch (e) {
          if (!firstErr) firstErr = e;
        }
        st = await this.isControlled().catch(() => ({ controlled: true, mode: "unknown" }));
      }
      const stillProxied = st.controlled && st.mode !== "direct" && st.mode !== "system";
      setIcon(stillProxied);
      if (stillProxied && firstErr) throw firstErr;
      return { cleared: !stillProxied, ...st };
    },
  };
}
