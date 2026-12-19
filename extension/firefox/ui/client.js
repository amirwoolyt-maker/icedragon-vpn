// UI -> background transport (works with Chrome callbacks and Firefox promises).

const rt = globalThis.browser?.runtime || globalThis.chrome?.runtime;

export function send(msg) {
  return new Promise((resolve, reject) => {
    const done = (res) => {
      const lastErr = globalThis.chrome?.runtime?.lastError;
      if (lastErr) return reject(new Error(lastErr.message));
      if (!res) return reject(new Error("Background not responding."));
      if (!res.ok) return reject(Object.assign(new Error(res.error), { code: res.code }));
      resolve(res.data);
    };
    try {
      if (globalThis.browser?.runtime?.sendMessage) {
        globalThis.browser.runtime.sendMessage(msg).then(done, reject);
      } else {
        rt.sendMessage(msg, done);
      }
    } catch (e) {
      reject(e);
    }
  });
}

export const isFirefox = typeof globalThis.browser !== "undefined" && !!globalThis.browser.runtime?.getBrowserInfo;

export async function activeTabUrl() {
  const res = globalThis.browser?.tabs?.query
    ? await globalThis.browser.tabs.query({ active: true, currentWindow: true })
    : await new Promise((resolve) => globalThis.chrome.tabs.query({ active: true, currentWindow: true }, resolve));
  return res?.[0]?.url || "";
}

export function openOptions() {
  const r = globalThis.browser?.runtime || globalThis.chrome.runtime;
  r.openOptionsPage();
}
