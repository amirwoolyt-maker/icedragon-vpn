# هخامنش وی پی ان — نسخه ۲.۰.۰ (Hakhamanesh VPN v2.0.0)

این نسخه یک به‌روزرسانی بزرگ برای **اندروید، ویندوز، لینوکس و macOS** است که شامل تغییرات زیر می‌شود:

### فارسی — تغییرات نسخه 2.0.0
- **هویت بصری و نام جدید «هخامنش»:** تغییر نام اپلیکیشن روی موبایل و دسکتاپ، بازطراحی آیکون تمام سیستم‌عامل‌ها، پس‌زمینه زنده هخامنشی به‌عنوان تم پیش‌فرض و دکمه مدور جدید اتصال.
- **ویندسکرایب کامل طبق مشخصات رسمی (`PortMap?version=6`):**
  - پشتیبانی کامل از **۶ پروتکل**: `IKEv2` (فقط پورت `500`)، `WireGuard`، `OpenVPN UDP`، `OpenVPN TCP` (افزوده شدن پورت‌های `21, 22, 143, 3306`)، **Stealth (TLS)** و **WStunnel (WebSocket TLS پورت `443`)**.
  - نگاشت دقیق آی‌پی هر پروتکل (`ip2` برای OpenVPN، `ip3` برای WireGuard/Stealth و `Hostname` برای IKEv2/WStunnel) به‌همراه اسکنر هوشمند بهترین پروتکل و پورت (`ProbeProtocols`).
- **رفع کامل باگ پینگ و اتصال OpenVPN (`.ovpn`):**
  - اصلاح تایپ موتور در `sing-box` (`openvpn-client` به‌جای `openvpn`)، اضافه شدن انتظار هوشمند برای آماده شدن تانل (`WaitReady`) و پشتیبانی از دستور جداگانه `port <N>` در فایل‌های `.ovpn`.
- **Kill Switch واقعی ویندوز (WFP) و محافظ نشت DNS/DoT:**
  - مسدودسازی ترافیک غیرتونل و درخواست‌های مستقیم DNS/DoT (پورت‌های `53` و `853`) در فایروال ویندوز هنگام فعال بودن TUN با امکان روشن/خاموش کردن زنده از بخش‌های **اتصال (Connection)** و **تنظیمات TUN**.
- **بازیابی هوشمند تغییر شبکه (Smart Network-Transition Auto-Reconnect):**
  - بازنشانی سبک شبکه و تست تانل هنگام عوض شدن Wi-Fi/دیتا و سوییچ خودکار به پروتکل/پورت سالم ویندسکرایب یا پروفایل سالم Auto-Pilot در صورت قطعی.
- **پروکسی تلگرام و اکستنشن مرورگر:**
  - رفع وضعیت رنگ اتصال پروکسی تلگرام، اختصاص پورت مجزا برای هر پروکسی، تم هخامنشی افزونه مرورگر و افزایش سهمیه رایگان اکانت موزیلا.
- **به‌روزرسانی ربات تلگرام (`@Achaemenesh_bot`):**
  - همگام‌سازی کامل اطلاعات ربات با قابلیت‌های نسخه ۲.۰.۰، فیلتر پیام‌های نامربوط بدون مصرف توکن و استقرار نسخه جدید روی کلودفلر.

---

### English — What's New in v2.0.0
- **Hakhamanesh Rebrand:** Updated app name across mobile & desktop, regenerated all OS icons, live Achaemenid backdrop as the default theme, and redesigned circular power orb.
- **Full Windscribe Support (`PortMap?version=6`):**
  - Complete support for **6 protocols**: `IKEv2` (`500`), `WireGuard`, `OpenVPN UDP`, `OpenVPN TCP` (added ports `21, 22, 143, 3306`), **Stealth (TLS)**, and **WStunnel (WebSocket TLS `443`)**.
  - Accurate per-protocol endpoint routing (`ip2`, `ip3`, `Hostname`) and expanded `ProbeProtocols` scanner across all 6 protocols.
- **OpenVPN (`.ovpn`) Ping & Readiness Fix:**
  - Fixed `sing-box` outbound type (`openvpn-client`), added `WaitReady` tunnel synchronization before dialing/pinging, and added separate `port <N>` directive parsing.
- **Windows WFP Kill Switch & DNS/DoT Leak Guard:**
  - Blocks non-tunnel outbound traffic and direct DNS/DoT (`53` / `853`) via Windows Filtering Platform while TUN is active, with live toggle in both **Connection** and **TUN** settings.
- **Smart Network-Transition Auto-Reconnect:**
  - Lightweight `ResetNetwork` + tunnel probe on network changes, with automatic failover to a working Windscribe protocol/port or Auto-Pilot profile if unreachable.
- **Telegram Proxy, Browser Extension & Bot Sync:**
  - Fixed Telegram proxy connected status indicator and dedicated per-proxy ports, Achaemenid browser extension styling, updated live bot Worker (`@Achaemenesh_bot`) with accurate v2.0.0 knowledge.
