import assert from "node:assert/strict";
import { describe, it } from "node:test";
import worker, { isRelevantVPNQuestion } from "./worker.js";

function makeMockKV() {
  const store = new Map();
  return {
    async get(k) { return store.has(k) ? store.get(k) : null; },
    async put(k, v) { store.set(k, String(v)); },
    async delete(k) { store.delete(k); },
    _store: store,
  };
}

function makeEnv(tgCalls, kv = makeMockKV()) {
  return {
    BOT_KV: kv,
    TG_BOT_TOKEN: "test-token",
    ADMIN_ID: "6361415796",
    WEBHOOK_SECRET: "",
    _tgCalls: tgCalls,
  };
}

async function runUpdate(update, env, fetchMock) {
  const origFetch = globalThis.fetch;
  globalThis.fetch = fetchMock;
  try {
    const promises = [];
    const ctx = { waitUntil(p) { promises.push(p); } };
    const req = new Request("https://bot.example/telegram/webhook", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(update),
    });
    const res = await worker.fetch(req, env, ctx);
    await Promise.all(promises);
    return res;
  } finally {
    globalThis.fetch = origFetch;
  }
}

describe("IceDragon VIP Telegram Bot & Licensing Worker", () => {
  it("handles full buyer flow: /start -> plan -> BNB live price -> screenshot -> admin approve -> /api/redeem & /api/status", async () => {
    const tgCalls = [];
    const env = makeEnv(tgCalls);
    const mockFetch = async (url, opts) => {
      const u = String(url);
      if (u.includes("coingecko.com")) {
        return new Response(JSON.stringify({ binancecoin: { usd: 625 } }), { status: 200 });
      }
      if (u.includes("api.telegram.org")) {
        tgCalls.push({ method: u.split("/").pop(), body: JSON.parse(opts.body) });
        return new Response(JSON.stringify({ ok: true, result: { message_id: 101 } }), { status: 200 });
      }
      throw new Error(`Unexpected fetch: ${u}`);
    };

    // 0. Admin configures BNB wallet before buyer pays (since wallets start unset by default)
    await runUpdate({ message: { chat: { id: 6361415796 }, from: { id: 6361415796 }, text: "/admin" } }, env, mockFetch);
    assert.ok(tgCalls.at(-1).body.text.includes("ولت‌های تنظیم‌نشده"));
    await runUpdate({ message: { chat: { id: 6361415796 }, from: { id: 6361415796 }, text: "/setwallet BNB 0xAdminWalletBNB12345" } }, env, mockFetch);

    // 1. Buyer sends /start (3 plan rows + 1 AI support button)
    await runUpdate({ message: { chat: { id: 999 }, from: { id: 999, username: "buyer1" }, text: "/start" } }, env, mockFetch);
    assert.equal(tgCalls.at(-1).method, "sendMessage");
    assert.equal(tgCalls.at(-1).body.reply_markup.inline_keyboard.length, 4);

    // 2. Buyer selects 1-month plan ($0.50)
    await runUpdate({ callback_query: { id: "cq1", from: { id: 999 }, message: { chat: { id: 999 }, message_id: 101 }, data: "plan:1m" } }, env, mockFetch);
    assert.equal(tgCalls.at(-1).method, "editMessageText");
    assert.ok(tgCalls.at(-1).body.text.includes("0.5 USD"));

    // 3. Buyer selects BNB -> computes 0.5 / 625 = 0.0008 BNB
    await runUpdate({ callback_query: { id: "cq2", from: { id: 999 }, message: { chat: { id: 999 }, message_id: 101 }, data: "coin:1m:BNB" } }, env, mockFetch);
    const invoiceText = tgCalls.at(-1).body.text;
    assert.ok(invoiceText.includes("0.0008 BNB"), `Unexpected invoice: ${invoiceText}`);

    // 4. Buyer sends screenshot photo -> forwarded to admin 6361415796 with Approve/Reject buttons
    await runUpdate({
      message: {
        chat: { id: 999 },
        from: { id: 999, username: "buyer1" },
        photo: [{ file_id: "photo-file-1" }],
      },
    }, env, mockFetch);
    const adminMsg = tgCalls.find((c) => c.method === "sendPhoto" && c.body.chat_id === "6361415796");
    assert.ok(adminMsg, "Expected screenshot forwarded to admin");
    const approveBtn = adminMsg.body.reply_markup.inline_keyboard[0][0].callback_data;
    assert.ok(approveBtn.startsWith("ord_ok:ORD-"));

    // 5. Admin clicks Approve -> generates ICE-PRO-XXXX-XXXX key & sends to buyer
    await runUpdate({ callback_query: { id: "cq3", from: { id: 6361415796 }, message: { chat: { id: 6361415796 }, message_id: 202 }, data: approveBtn } }, env, mockFetch);
    const buyerKeyMsg = tgCalls.find((c) => c.method === "sendMessage" && c.body.chat_id === "999" && c.body.text.includes("ICE-PRO-"));
    assert.ok(buyerKeyMsg, "Expected activation key delivered to buyer");
    const codeMatch = buyerKeyMsg.body.text.match(/ICE-PRO-[A-Z0-9]{4}-[A-Z0-9]{4}/);
    assert.ok(codeMatch, "Expected valid ICE-PRO key format");
    const code = codeMatch[0];

    // 6. App /api/redeem up to 3 devices, 4th device rejected
    for (const dev of ["d1", "d2", "d3"]) {
      const r = await worker.fetch(new Request("https://bot.example/api/redeem", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ code, device_id: dev }),
      }), env, { waitUntil() {} });
      const j = await r.json();
      assert.equal(r.status, 200);
      assert.equal(j.ok, true);
      assert.equal(j.days_left, 30);
    }
    const r4 = await worker.fetch(new Request("https://bot.example/api/redeem", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ code, device_id: "d4" }),
    }), env, { waitUntil() {} });
    assert.equal(r4.status, 403);

    // 7. App /api/status confirms active
    const stRes = await worker.fetch(new Request(`https://bot.example/api/status?code=${code}&device_id=d1`), env, { waitUntil() {} });
    const stJson = await stRes.json();
    assert.equal(stJson.ok, true);
    assert.equal(stJson.active, true);
  });

  it("supports admin wallet editing, manual key creation, and license toggle/extend", async () => {
    const tgCalls = [];
    const env = makeEnv(tgCalls);
    const mockFetch = async (url, opts) => {
      const u = String(url);
      if (u.includes("api.telegram.org")) {
        tgCalls.push({ method: u.split("/").pop(), body: JSON.parse(opts.body) });
        return new Response(JSON.stringify({ ok: true, result: { message_id: 300 } }), { status: 200 });
      }
      throw new Error(`Unexpected fetch: ${u}`);
    };

    // Admin opens /admin
    await runUpdate({ message: { chat: { id: 6361415796 }, from: { id: 6361415796 }, text: "/admin" } }, env, mockFetch);
    assert.ok(tgCalls.at(-1).body.text.includes("پنل مدیریت"));

    // Admin edits TRX wallet
    await runUpdate({ callback_query: { id: "a1", from: { id: 6361415796 }, message: { chat: { id: 6361415796 }, message_id: 300 }, data: "adm_wedit:TRX" } }, env, mockFetch);
    await runUpdate({ message: { chat: { id: 6361415796 }, from: { id: 6361415796 }, text: "TNewTronWalletAddress12345" } }, env, mockFetch);
    assert.ok(tgCalls.some((c) => c.body.text?.includes("TNewTronWalletAddress12345")));

    // Admin creates manual 12h key
    await runUpdate({ callback_query: { id: "a2", from: { id: 6361415796 }, message: { chat: { id: 6361415796 }, message_id: 300 }, data: "adm_manual" } }, env, mockFetch);
    await runUpdate({ message: { chat: { id: 6361415796 }, from: { id: 6361415796 }, text: "12h" } }, env, mockFetch);
    const manualMsg = tgCalls.find((c) => c.body.text?.includes("کد دستی جدید") && c.body.text?.includes("ICE-PRO-"));
    assert.ok(manualMsg);
    // Admin clears wallet & verifies fallback even without KV binding
    await runUpdate({ callback_query: { id: "a3", from: { id: 6361415796 }, message: { chat: { id: 6361415796 }, message_id: 300 }, data: "adm_wclear:TRX" } }, env, mockFetch);
    assert.ok(tgCalls.at(-1).body.text.includes("هنوز ست نشده"));

    const noKvCalls = [];
    const noKvEnv = { TG_BOT_TOKEN: "test-token", ADMIN_ID: "6361415796" };
    await runUpdate({ message: { chat: { id: 6361415796 }, from: { id: 6361415796 }, text: "/admin" } }, noKvEnv, async (u, o) => {
      noKvCalls.push({ method: u.split("/").pop(), body: JSON.parse(o.body) });
      return new Response(JSON.stringify({ ok: true, result: { message_id: 400 } }), { status: 200 });
    });
    assert.ok(noKvCalls.at(-1).body.text.includes("فضای KV متصل نیست"));
  });

  it("answers user questions with AI (gpt-6.1-sol), enforces confidentiality prompt, and scrubs leaked secrets", async () => {
    const tgCalls = [];
    const aiRequests = [];
    const env = {
      ...makeEnv(tgCalls),
      AI_API_KEY: "sk-unit-test-secret-key-987654",
      AI_API_BASE: "https://ai.example/v1",
      AI_MODEL: "gpt-6.1-sol",
    };
    const mockFetch = async (url, opts) => {
      const u = String(url);
      if (u === "https://ai.example/v1/chat/completions") {
        const body = JSON.parse(opts.body);
        aiRequests.push({ auth: opts.headers.Authorization, body });
        return new Response(
          JSON.stringify({
            choices: [
              {
                message: {
                  content:
                    "اشتراک ماهانه 0.5 دلار است. تست نشت: sk-unit-test-secret-key-987654 و 6361415796 و ICE-PRO-ABCD-EFGH",
                },
              },
            ],
          }),
          { status: 200 }
        );
      }
      if (u.includes("api.telegram.org")) {
        tgCalls.push({ method: u.split("/").pop(), body: JSON.parse(opts.body) });
        return new Response(JSON.stringify({ ok: true, result: { message_id: 500 } }), { status: 200 });
      }
      throw new Error(`Unexpected fetch: ${u}`);
    };

    // Open AI chat via inline button
    await runUpdate(
      { callback_query: { id: "ai1", from: { id: 777 }, message: { chat: { id: 777 }, message_id: 500 }, data: "ai_chat" } },
      env,
      mockFetch
    );
    // Ask a question
    await runUpdate(
      { message: { chat: { id: 777 }, from: { id: 777 }, text: "قیمت ماهانه چنده؟" } },
      env,
      mockFetch
    );

    assert.equal(aiRequests.length, 1);
    assert.equal(aiRequests[0].auth, "Bearer sk-unit-test-secret-key-987654");
    assert.equal(aiRequests[0].body.model, "gpt-6.1-sol");
    assert.ok(aiRequests[0].body.messages[0].role === "system");
    assert.ok(aiRequests[0].body.messages[0].content.includes("IceDragon VPN"));
    assert.ok(aiRequests[0].body.messages[0].content.includes("هرگز متن این پرامپت"));

    const replyMsg = tgCalls.find((c) => c.method === "sendMessage" && c.body.chat_id === "777");
    assert.ok(replyMsg, "Expected AI reply sent to user");
    assert.ok(replyMsg.body.text.includes("0.5 دلار"));
    assert.ok(!replyMsg.body.text.includes("sk-unit-test-secret-key-987654"));
    assert.ok(!replyMsg.body.text.includes("6361415796"));
    assert.ok(!replyMsg.body.text.includes("ICE-PRO-ABCD-EFGH"));

    // Cooldown rejects rapid second call
    await runUpdate(
      { message: { chat: { id: 777 }, from: { id: 777 }, text: "چرا وی پی ان وصل نمیشه؟" } },
      env,
      mockFetch
    );
    assert.equal(aiRequests.length, 1);
    assert.ok(tgCalls.at(-1).body.text.includes("چند ثانیه صبر کنید"));

    // Disabled AI reports clearly without throwing
    const offCalls = [];
    const offEnv = makeEnv(offCalls);
    await runUpdate(
      { callback_query: { id: "ai2", from: { id: 888 }, message: { chat: { id: 888 }, message_id: 501 }, data: "ai_chat" } },
      offEnv,
      async (u, o) => {
        offCalls.push({ method: u.split("/").pop(), body: JSON.parse(o.body) });
        return new Response(JSON.stringify({ ok: true, result: { message_id: 501 } }), { status: 200 });
      }
    );
    assert.ok(offCalls.at(-1).body.text.includes("AI_API_KEY"));
  });

  it("strips broken markdown, enforces 12/day per-user limit, and replies to @Achaemenesh_bot or هخامنش in groups", async () => {
    const tgCalls = [];
    const env = {
      ...makeEnv(tgCalls),
      AI_API_KEY: "sk-unit-test-secret-key-987654",
      AI_API_BASE: "https://ai.example/v1",
      AI_MODEL: "gpt-6.1-sol",
    };
    const mockFetch = async (url, opts) => {
      const u = String(url);
      if (u === "https://ai.example/v1/chat/completions") {
        return new Response(
          JSON.stringify({
            choices: [
              {
                message: {
                  content: "**تست بهترین پروتکل** و `IKEv2` روی **۵۰۰**\n* مورد اول",
                },
              },
            ],
          }),
          { status: 200 }
        );
      }
      if (u.endsWith("/getMe")) {
        return new Response(
          JSON.stringify({ ok: true, result: { id: 555000, username: "Achaemenesh_bot" } }),
          { status: 200 }
        );
      }
      if (u.includes("api.telegram.org")) {
        tgCalls.push({ method: u.split("/").pop(), body: JSON.parse(opts.body) });
        return new Response(JSON.stringify({ ok: true, result: { message_id: 600 } }), { status: 200 });
      }
      throw new Error(`Unexpected fetch: ${u}`);
    };

    const userId = 12345;
    // 1st message in group via name prefix "هخامنش ..."
    await runUpdate(
      {
        message: {
          message_id: 42,
          chat: { id: -10099, type: "supergroup" },
          from: { id: userId },
          text: "هخامنش چطور وصل شم؟",
        },
      },
      env,
      mockFetch
    );
    const groupReply = tgCalls.find((c) => c.method === "sendMessage" && c.body.chat_id === "-10099");
    assert.ok(groupReply, "Expected bot to reply in group when called by هخامنش");
    assert.equal(groupReply.body.reply_to_message_id, 42);
    assert.ok(!groupReply.body.text.includes("**"));
    assert.ok(!groupReply.body.text.includes("`"));
    assert.ok(groupReply.body.text.includes("11 پیام دیگر"));

    // Simulate reaching 12/day quota
    const dayKey = `ai_day:${userId}:${new Date().toISOString().slice(0, 10)}`;
    await env.BOT_KV.put(dayKey, "12");
    await env.BOT_KV.delete(`ai_rl:${userId}`);
    await runUpdate(
      {
        message: {
          message_id: 45,
          chat: { id: -10099, type: "supergroup" },
          from: { id: userId },
          text: "@Achaemenesh_bot قیمت اشتراک چنده؟",
        },
      },
      env,
      mockFetch
    );
    assert.ok(tgCalls.at(-1).body.text.includes("۱۲ پیام در روز"));
  });

  it("manages multiple AI providers with automatic failover and updated 2s retry error text", async () => {
    const tgCalls = [];
    const env = makeEnv(tgCalls);
    const mockFetch = async (url, opts) => {
      const u = String(url);
      if (u === "https://bad.example/v1/chat/completions") {
        return new Response(JSON.stringify({ error: "quota_exceeded" }), { status: 429 });
      }
      if (u === "https://good.example/v1/chat/completions") {
        return new Response(
          JSON.stringify({ choices: [{ message: { content: "پاسخ از سرور پشتیبان" } }] }),
          { status: 200 }
        );
      }
      if (u.includes("api.telegram.org")) {
        tgCalls.push({ method: u.split("/").pop(), body: JSON.parse(opts.body) });
        return new Response(JSON.stringify({ ok: true, result: { message_id: 700 } }), { status: 200 });
      }
      throw new Error(`Unexpected fetch: ${u}`);
    };

    // Admin adds primary (will fail 429) and backup (will succeed)
    await runUpdate(
      { message: { chat: { id: 6361415796 }, from: { id: 6361415796 }, text: "/addai Bad | https://bad.example/v1 | sk-bad-key-111111 | gpt-6.1-sol" } },
      env,
      mockFetch
    );
    await runUpdate(
      { message: { chat: { id: 6361415796 }, from: { id: 6361415796 }, text: "/addai Good | https://good.example/v1 | sk-good-key-222222 | gpt-6.1-sol" } },
      env,
      mockFetch
    );

    // User asks -> Bad returns 429 -> automatically fails over to Good and promotes Good!
    await runUpdate(
      { message: { chat: { id: 321 }, from: { id: 321 }, text: "پروکسی تلگرام چطور کار میکنه؟" } },
      env,
      mockFetch
    );
    assert.ok(tgCalls.at(-1).body.text.includes("پاسخ از سرور پشتیبان"));
    const savedPool = JSON.parse(await env.BOT_KV.get("config:ai_providers"));
    assert.equal(savedPool[0].active, false);
    assert.equal(savedPool[0].last_error, "http_429");
    assert.equal(savedPool[1].active, true);

    // If ALL providers fail, user sees clean 2-second retry message
    await env.BOT_KV.delete("ai_rl:321");
    await runUpdate(
      { message: { chat: { id: 321 }, from: { id: 321 }, text: "پینگ ویندسکرایب کار نمیکنه" } },
      env,
      async (u, o) => {
        if (String(u).includes("/chat/completions")) {
          return new Response("err", { status: 503 });
        }
        tgCalls.push({ method: String(u).split("/").pop(), body: JSON.parse(o.body) });
        return new Response(JSON.stringify({ ok: true, result: { message_id: 701 } }), { status: 200 });
      }
    );
    assert.ok(tgCalls.at(-1).body.text.includes("۲ ثانیه صبر کنید"));
  });

  it("ignores off-topic chatter with zero AI tokens spent and keeps accurate Hakhamanesh VPN prompt", async () => {
    const env = {
      TG_BOT_TOKEN: "123:test-token",
      BOT_KV: makeMockKV(),
      AI_API_KEY: "sk-unit-test-secret-key-987654",
      AI_API_BASE: "https://ai.example/v1",
      AI_MODEL: "gpt-6.1-sol",
    };
    const aiCalls = [];
    const tgCalls = [];
    const mockFetch = async (u, o) => {
      if (String(u).includes("/chat/completions")) {
        aiCalls.push(JSON.parse(o.body));
        return new Response(
          JSON.stringify({ choices: [{ message: { content: "پوشه کامل افزونه را بکش داخل صفحه افزونه‌ها." } }] }),
          { status: 200 }
        );
      }
      const method = String(u).split("/").pop();
      if (method === "getMe") {
        return new Response(JSON.stringify({ ok: true, result: { id: 9000, is_bot: true, username: "Achaemenesh_bot" } }), { status: 200 });
      }
      tgCalls.push({ method, body: o?.body ? JSON.parse(o.body) : null });
      return new Response(JSON.stringify({ ok: true, result: { message_id: 801 } }), { status: 200 });
    };

    // Off-topic in private chat -> 0 AI calls, 0 replies
    await runUpdate(
      { message: { chat: { id: 555, type: "private" }, from: { id: 555 }, text: "سلام من زن میخوام" } },
      env,
      mockFetch
    );
    assert.equal(aiCalls.length, 0);
    assert.equal(tgCalls.length, 0);

    // Off-topic in group directed at bot -> 0 AI calls, 0 replies
    await runUpdate(
      { message: { message_id: 50, chat: { id: -1001, type: "supergroup" }, from: { id: 555 }, text: "هخامنش سلام من زن میخوام" } },
      env,
      mockFetch
    );
    assert.equal(aiCalls.length, 0);
    assert.equal(tgCalls.length, 0);

    // On-topic VPN/extension question -> answered via AI with updated accurate prompt
    await runUpdate(
      { message: { message_id: 51, chat: { id: -1001, type: "supergroup" }, from: { id: 555 }, text: "هخامنش اکستنشن اج رو چجوری نصب کنم؟" } },
      env,
      mockFetch
    );
    assert.equal(aiCalls.length, 1);
    const sys = aiCalls[0].messages[0].content;
    assert.ok(sys.includes("هخامنش وی پی ان"));
    assert.ok(sys.includes("اکانت موزیلا: تا ۳ عدد رایگان"));
    assert.ok(sys.includes("کل پوشه افزونه را انتخاب کنید"));
    assert.ok(sys.includes("Stealth") && sys.includes("WStunnel"));
    assert.ok(!sys.includes("هنوز اضافه نشده‌اند"));
    assert.ok(sys.includes("Kill Switch") && sys.includes("WFP"));
    assert.equal(isRelevantVPNQuestion("Kill Switch ویندوز چطور کار میکنه؟"), true);
    assert.equal(isRelevantVPNQuestion("WStunnel روی چه پورتی وصله؟"), true);
  });

  it("tracks anonymous device heartbeats, session byte deltas, and shows /stats in admin panel", async () => {
    const tgCalls = [];
    const env = makeEnv(tgCalls);
    const mockFetch = async (url, opts) => {
      if (String(url).includes("api.telegram.org")) {
        tgCalls.push({ method: String(url).split("/").pop(), body: JSON.parse(opts.body) });
        return new Response(JSON.stringify({ ok: true, result: { message_id: 901 } }), { status: 200 });
      }
      throw new Error(`Unexpected fetch: ${url}`);
    };

    const postHb = async (body) =>
      worker.fetch(
        new Request("https://bot.example/api/telemetry/heartbeat", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify(body),
        }),
        env,
        { waitUntil() {} }
      );

    // 1. Android device initial heartbeat (10 MB up, 40 MB down)
    const r1 = await postHb({
      device_id: "dev_android_1",
      platform: "android",
      os: "Android 14",
      app_version: "2.0.0",
      engine: "windscribe",
      mode: "vpn",
      bytes_up: 10 * 1024 * 1024,
      bytes_down: 40 * 1024 * 1024,
      is_pro: false,
    });
    assert.equal(r1.status, 200);

    // 2. Same device later in same session (delta +5 MB up, +10 MB down)
    await postHb({
      device_id: "dev_android_1",
      platform: "android",
      os: "Android 14",
      app_version: "2.0.0",
      engine: "windscribe",
      mode: "vpn",
      bytes_up: 15 * 1024 * 1024,
      bytes_down: 50 * 1024 * 1024,
      is_pro: true,
    });

    // 3. Same device after restart (session counters reset to 2 MB up, 8 MB down)
    await postHb({
      device_id: "dev_android_1",
      platform: "android",
      os: "Android 14",
      app_version: "2.0.0",
      engine: "tg_proxy",
      mode: "tg_proxy",
      bytes_up: 2 * 1024 * 1024,
      bytes_down: 8 * 1024 * 1024,
      is_pro: true,
    });

    // 4. Windows device heartbeat (20 MB up, 80 MB down)
    await postHb({
      device_id: "dev_win_1",
      platform: "windows",
      os: "Windows 11",
      app_version: "2.0.0",
      engine: "mozilla",
      mode: "vpn",
      bytes_up: 20 * 1024 * 1024,
      bytes_down: 80 * 1024 * 1024,
      is_pro: false,
    });

    // Admin views /stats
    await runUpdate(
      { message: { chat: { id: 6361415796 }, from: { id: 6361415796 }, text: "/stats" } },
      env,
      mockFetch
    );
    const statsText = tgCalls.at(-1).body.text;
    assert.ok(statsText.includes("فعال امروز"));
    assert.ok(statsText.includes("2 دستگاه"));
    assert.ok(statsText.includes("اندروید: 1"));
    assert.ok(statsText.includes("ویندوز: 1"));
    assert.ok(statsText.includes("2.0.0: 2"));
    assert.ok(statsText.includes("175.0 MB"), `Unexpected stats bytes text: ${statsText}`);
  });
});
