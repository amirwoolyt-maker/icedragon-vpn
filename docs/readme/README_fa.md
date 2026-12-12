<div align="center" dir="rtl">

<p align="center"><img src="../images/logo.png" width="136" alt="IceDragon VPN"></p>

<h1 align="center">IceDragon VPN</h1>

<h3 align="center">وی‌پی‌ان سریع، امن و متن‌باز اندروید با طراحی Dark Glass</h3>

[![Last Version](https://img.shields.io/github/v/release/amirwoolyt-maker/icedragon-vpn?style=flat-square&label=Version&color=38BDF8)](https://github.com/amirwoolyt-maker/icedragon-vpn/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/amirwoolyt-maker/icedragon-vpn/total?style=flat-square&logo=github&label=Downloads&color=6366F1)](https://github.com/amirwoolyt-maker/icedragon-vpn/releases)
[![Telegram](https://img.shields.io/badge/Telegram-@icedragon__lair-26A5E4?style=flat-square&logo=telegram)](https://t.me/icedragon_lair)
[![License](https://img.shields.io/github/license/amirwoolyt-maker/icedragon-vpn?style=flat-square&label=License)](../../LICENSE)

[📥 دانلود مستقیم APK](#-دانلود-مستقیم-و-راحت) &bull; [✨ ویژگی‌ها](#-چرا-icedragon-vpn) &bull; [📸 تصاویر محیط برنامه](#-تصاویر-محیط-برنامه-screenshots) &bull; [💬 کانال تلگرام](https://t.me/icedragon_lair) &bull; [English](../../README.md) &bull; [Русский](README_ru.md) &bull; [中文](README_zh.md)

</div>

---

<div dir="rtl">

## 🚀 معرفی جامع: IceDragon VPN چیست و چطور کار می‌کند؟

**IceDragon VPN** یک مجموعه متن‌باز، رایگان و چندپلتفرمی برای **اندروید، ویندوز، لینوکس و مک** است که روی یک **هسته واحد Go** و رابط کاربری **Dark Glass (Flutter)** پیاده‌سازی شده و **سه موتور مستقل** را زیر یک سقف بدون نیاز اجباری به ساخت اکانت موزیلا در اختیارتان می‌گذارد:

1. **🦊 موتور اصلی موزیلا VPN (`HTTP/2` و `HTTP/3` + `ECH` + `HelloSplit`)**: اتصال رمزنگاری‌شده تمام‌تونل با جابه‌جایی هوشمند بین چند حساب (۵۰ گیگابایت برای هر اکانت)، نمایش پینگ زنده کشورها، رله ابری و عیب‌یاب یک‌لمسی (`Connection Doctor`).
2. **✈️ موتور مستقل پروکسی تلگرام (MTProto FakeTLS `ee`/`dd` + SOCKS5 — بدون نیاز به دسترسی VPN سیستم)**:
   - **مثال ساده:** وقتی اینترنت محدود است یا نمی‌خواهید کل ترافیک گوشی از VPN رد شود (و یا نمی‌خواهید مجوز `VpnService` اندروید فعال شود)، این حالت فقط برای تلگرام یک گیت‌وی محلی روی دستگاه شما می‌سازد (`127.0.0.1:1443` برای MTProto و `127.0.0.1:10808` برای SOCKS5).
   - بسته‌های تلگرام با رمزنگاری **FakeTLS (`ee` با امضای HMAC-SHA256 شبیه HTTPS واقعی)** یا **Obfuscated (`dd`)** و تکنیک **TLS HelloSplit** استتار شده و از طریق شبکه جهانی **Anycast WebSocket CDN تلگرام (`kws1..5.web.telegram.org`)** یا **Cloudflare Worker** شخصی شما به دیتاسنترهای تلگرام می‌رسند.
   - همراه با **Media Rescue** (اسلات مجزا برای دیتاسنتر فایل و ویدیو، بافر ۲۵۶ کیلوبایتی و Fallback به `kws-1`)، **پورت جایگزین HTTP 80** و **اسکن تداخل پورت**.
3. **🌐 موتور چندپروتکله V2Ray و سایر VPNها (مجهز به هسته `sing-box`)**:
   - پشتیبانی از ورود لینک، متن کانفیگ، فایل و لینک اشتراک (**Subscription**) برای:
     **`VLESS`** (Reality / Vision / WebSocket / gRPC / HTTPUpgrade / HTTP / TLS-uTLS / Fragment)، **`VMess`**، **`Trojan`**، **`Shadowsocks`**، **`Hysteria2`**، **`TUIC`**، **`SSH Tunnel`**، **`WireGuard`**، **`OpenVPN (.ovpn)`** و **ساخت خودکار حساب رایگان `Cloudflare WARP / WARP+`** تنها با یک لمس!
   - همراه با **پینگ همزمان سرورها (`BatchPing`) و انتخاب سریع‌ترین سرور**، سیستم **اتوپایلت شبکه (`Auto-Pilot`)** برای تست خودکار شرایط شبکه، و پروفایل‌های **SmartDNS** (از جمله Cloudflare، Quad9، AdGuard، **Comss AI Unlock** برای ابزارهای هوش مصنوعی، Shecan و 403).

---

### 📋 جدول وضعیت فنی امکانات (دسکتاپ و اندروید)

#### ۱. امکانات آماده و پایدار (پشتیبانی کامل در پیسی و اندروید)

| قابلیت | پیسی (Windows/Linux/macOS) | اندروید | توضیحات فنی |
| --- | :---: | :---: | --- |
| **پروکسی تلگرام (FakeTLS `ee`/`dd` + `SOCKS5`)** | ✅ بله | ✅ بله | کارکرد کامل بدون نیاز به حساب موزیلا؛ روی اندروید بدون نیاز به فعال‌سازی `VpnService` در حالت Proxy-Only |
| **Media Rescue + پورت 80 + TLS HelloSplit** | ✅ بله | ✅ بله | بهینه‌سازی دانلود عکس و ویدیو با استخر جداگانه DC مدیا و شکستن ClientHello |
| **تمام شبکه V2Ray (`VLESS`, `VMess`, `Trojan`, `SS`, `Hysteria2`, `TUIC`)** | ✅ بله | ✅ بله | بر پایه `sing-box` همراه با تست پینگ دسته‌ای و انتخاب خودکار سریع‌ترین سرور |
| **تونل `SSH` + `WireGuard` + ساخت رایگان `Cloudflare WARP / WARP+`** | ✅ بله | ✅ بله | تولید کلید X25519 و ثبت رایگان از API رسمی کلادفلر و امکان ثبت کلید `WARP+` |
| **فایل‌های `OpenVPN (.ovpn)`** | ✅ در هسته | ✅ در هسته | استخراج خودکار `<ca>`، `<cert>`، `<key>`، `tls-auth` و `tls-crypt` برای هسته `sing-box` |
| **اتوپایلت شبکه (`Auto-Pilot`) و `SmartDNS`** | ✅ بله | ✅ بله | تست همزمان HelloSplit، پورت 80/443، CDN تلگرام و انتخاب سریع‌ترین DNS/DoH |

#### ۲. مواردی که به دلیل محدودیت فنی اضافه نشده یا ناقص است (توضیح شفاف)

* ❌ **فایل‌های `.npvt` (اپلیکیشن NPV Tunnel):** فرمت فایل‌های `.npvt` بسته و با کلید اختصاصی اپلیکیشن NPV Tunnel رمزگذاری شده است و رمزگشایی آن امکان‌پذیر نیست؛ بنابراین اگر کانفیگ `VLESS`/`Trojan`/`SSH` را به‌صورت لینک یا متن استاندارد داشته باشید در اپ باز می‌شود ولی خود فایل رمزگذاری‌شده `.npvt` عمداً و با پیام شفاف رد می‌شود.
* ⚠️ **پروتکل AmneziaWG (پارامترهای ضد فیلتر `Jc` / `S1..S2` / `H1..H4`):** پارسر برنامه این فیلدها را تشخیص می‌دهد و با یک هشدار شفاف ذخیره می‌کند، اما هسته `sing-box` فعلاً پکت‌های زباله (Junk Framing) اختصاصی Amnezia را ارسال نمی‌کند و با ساختار استاندارد WireGuard متصل می‌شود.
* ⚠️ **حالت WARP MASQUE (HTTP/3):** برای پایداری و سبک ماندن هسته در اندروید و دسکتاپ، WARP روی بستر استاندارد و سریع **WireGuard** پیاده‌سازی شده و موتور سنگین C++ BoringSSL MASQUE اضافه نشده است.
* ℹ️ **اسکنر دوربین QR:** برای جلوگیری از سنگین شدن حجم APK و وابستگی‌های دوربین حذف شده و تمام کانفیگ‌ها از طریق چسباندن متن، کلیپ‌بورد، انتخاب فایل (`.conf`/`.ovpn`/`.json`/`.txt`) و لینک اشتراک وارد می‌شوند.

---

## ✨ چرا IceDragon VPN؟

**IceDragon VPN** یک وی‌پی‌ان رایگان، پرسرعت و متن‌باز برای اندروید است که برای اتصال پایدار، سرعت بالا و حریم خصوصی واقعی طراحی شده است. این اپلیکیشن ترافیک شما را از طریق تونل‌های رمزنگاری‌شده **HTTP/2 و HTTP/3** عبور می‌دهد و با رابط کاربری **Dark Glass** تجربه‌ای روان، سریع و کم‌مصرف ارائه می‌دهد.

### امکانات کلیدی

- 🧊 **طراحی مدرن Dark Glass:** رابط کاربری شیک و یکپارچه، اجرای سریع بدون صفحه سفید اولیه، آیکون اختصاصی اژدهای یخی و نمایش لحظه‌ای وضعیت اتصال.
- 🚀 **تونل پرسرعت HTTP/2 و HTTP/3:** پایداری بالا و پینگ مناسب در شبکه‌های مختلف همراه با انتخاب هوشمند سریع‌ترین سرور.
- 🔄 **۵۰ گیگابایت ترافیک ماهانه برای هر حساب:** پشتیبانی کامل از چند حساب هم‌زمان و جابه‌جایی خودکار هنگام رسیدن به آستانه مصرف بدون قطع اتصال.
- ⚡ **نمایش پینگ واقعی روی سرورهای سریع:** نمایش مستقیم عدد پینگ (`ms`) با رنگ‌بندی وضعیت روی چیپ‌های صفحه اصلی.
- 🩺 **عیب‌یابی و اتصال خودکار یک‌لمسی:** ابزار هوشمند Auto-Fix & Connect مشکلات هسته، DNS، رله و اتصال را بررسی و برطرف می‌کند.
- 📲 **ویجت شیشه‌ای صفحه اصلی و تایل تنظیمات سریع:** اتصال، قطع و اتصال مجدد (Reconnect) مستقیم از ویجت صفحه اصلی یا نوتیفیکیشن اندروید.
- 🛡️ **جداسازی برنامه‌ها (Split Tunneling) و ابزارهای عبور از محدودیت:** استثنا کردن برنامه‌های دلخواه، فرگمنت TLS، تنظیم DNS اختصاصی و پشتیبانی از رله.
- 🔔 **اطلاع‌رسانی هوشمند آپدیت جدید:** دریافت نوتیفیکیشن انتشار نسخه جدید به‌صورت غیراجباری در خود برنامه و نصب آسان روی نسخه‌های قبلی.

---

## 📸 تصاویر محیط برنامه (Screenshots)

<h3 align="center">🖥️ نسخه دسکتاپ (ویندوز، مک و لینوکس)</h3>

<table align="center" width="100%">
  <tr>
    <th align="center" width="50%">اتصال فعال، مانیتورینگ زنده ترافیک و حالت TUN</th>
    <th align="center" width="50%">لیست سرورها، تست پینگ واقعی و انتخاب سریع‌ترین سرور</th>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="../screenshots/desktop_connected.jpg" alt="داشبورد متصل دسکتاپ" width="100%">
    </td>
    <td align="center" width="50%">
      <img src="../screenshots/desktop_servers.png" alt="انتخاب سرور دسکتاپ" width="100%">
    </td>
  </tr>
</table>

<h3 align="center">📱 نسخه موبایل (اندروید)</h3>

<table align="center" width="100%">
  <tr>
    <th align="center" width="20%">حالت وی‌پی‌ان (VPN)</th>
    <th align="center" width="20%">حالت DNS مجزا</th>
    <th align="center" width="20%">مرکز تنظیمات</th>
    <th align="center" width="20%">انتخاب ارائه‌دهنده DNS</th>
    <th align="center" width="20%">تنظیمات عمومی و شخصی‌سازی</th>
  </tr>
  <tr>
    <td align="center" width="20%">
      <img src="../screenshots/mobile_home_vpn.jpg" alt="حالت VPN اندروید" width="100%">
    </td>
    <td align="center" width="20%">
      <img src="../screenshots/mobile_home_dns.jpg" alt="حالت DNS اندروید" width="100%">
    </td>
    <td align="center" width="20%">
      <img src="../screenshots/mobile_settings.jpg" alt="مرکز تنظیمات" width="100%">
    </td>
    <td align="center" width="20%">
      <img src="../screenshots/mobile_dns.jpg" alt="انتخاب ارائه‌دهنده DNS" width="100%">
    </td>
    <td align="center" width="20%">
      <img src="../screenshots/mobile_general.png" alt="تنظیمات عمومی" width="100%">
    </td>
  </tr>
</table>

---

## 📥 دانلود مستقیم و راحت

نسخه متناسب با گوشی خود را انتخاب و دانلود کنید:

<table>
  <tr>
    <th>نسخه</th>
    <th>مناسب برای</th>
    <th>لینک دانلود مستقیم</th>
  </tr>
  <tr>
    <td><strong>Android ARM64 (<code>arm64-v8a</code>)</strong></td>
    <td>اکثر گوشی‌ها و تبلت‌های جدید اندروید (پیشنهادی)</td>
    <td><a href="https://github.com/amirwoolyt-maker/icedragon-vpn/releases/latest/download/IceDragon-VPN-Android-arm64-v8a.apk"><img src="https://img.shields.io/badge/دانلود-ARM64%20APK-38BDF8?style=flat-square&logo=android" alt="دانلود ARM64 APK"></a></td>
  </tr>
  <tr>
    <td><strong>Android Universal</strong></td>
    <td>همه دستگاه‌های اندروید و اندروید تی‌وی</td>
    <td><a href="https://github.com/amirwoolyt-maker/icedragon-vpn/releases/latest/download/IceDragon-VPN-Android-universal.apk"><img src="https://img.shields.io/badge/دانلود-Universal%20APK-6366F1?style=flat-square&logo=android" alt="دانلود Universal APK"></a></td>
  </tr>
  <tr>
    <td><strong>Android ARMv7 (<code>armeabi-v7a</code>)</strong></td>
    <td>گوشی‌ها و تی‌وی‌باکس‌های ۳۲ بیتی قدیمی‌تر</td>
    <td><a href="https://github.com/amirwoolyt-maker/icedragon-vpn/releases/latest/download/IceDragon-VPN-Android-armeabi-v7a.apk"><img src="https://img.shields.io/badge/دانلود-ARMv7%20APK-38BDF8?style=flat-square&logo=android" alt="دانلود ARMv7 APK"></a></td>
  </tr>
  <tr>
    <td><strong>Android x86_64</strong></td>
    <td>شبیه‌سازها و تبلت‌های معماری x86_64</td>
    <td><a href="https://github.com/amirwoolyt-maker/icedragon-vpn/releases/latest/download/IceDragon-VPN-Android-x86_64.apk"><img src="https://img.shields.io/badge/دانلود-x86__64%20APK-38BDF8?style=flat-square&logo=android" alt="دانلود x86_64 APK"></a></td>
  </tr>
</table>

> همه نسخه‌ها، تغییرات و فایل‌های بررسی صحت (`SHA256SUMS.txt`) در [صفحه Releases گیت‌هاب](https://github.com/amirwoolyt-maker/icedragon-vpn/releases) قابل مشاهده هستند.

---

## 💬 کانال تلگرام و پشتیبانی

برای دریافت آخرین آپدیت‌ها، آموزش‌ها، رله‌ها و ارتباط مستقیم، به کانال رسمی تلگرام IceDragon VPN بپیوندید:

👉 **[t.me/icedragon_lair](https://t.me/icedragon_lair)** (`@icedragon_lair`)

---

## 📄 مجوز انتشار

تحت مجوز آزاد [GNU General Public License v3.0](../../LICENSE) منتشر شده است.

</div>
