<div align="center">

<p align="center"><img src="docs/images/logo.png" width="136" alt="IceDragon VPN"></p>

<h1 align="center">IceDragon VPN</h1>

<h3 align="center">Fast, Encrypted &amp; Open-Source Cross-Platform VPN (Android, Windows, Linux &amp; macOS) with Dark-Glass Design</h3>

[![Last Version](https://img.shields.io/github/v/release/amirwoolyt-maker/icedragon-vpn?style=flat-square&label=Version&color=38BDF8)](https://github.com/amirwoolyt-maker/icedragon-vpn/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/amirwoolyt-maker/icedragon-vpn/total?style=flat-square&logo=github&label=Downloads&color=6366F1)](https://github.com/amirwoolyt-maker/icedragon-vpn/releases)
[![Telegram](https://img.shields.io/badge/Telegram-@icedragon__lair-26A5E4?style=flat-square&logo=telegram)](https://t.me/icedragon_lair)
[![License](https://img.shields.io/github/license/amirwoolyt-maker/icedragon-vpn?style=flat-square&label=License)](LICENSE)

[📥 Download Latest APK](#-quick-download) &bull; [✨ Features](#-why-icedragon-vpn) &bull; [📸 Screenshots](#-screenshots) &bull; [💬 Telegram Channel](https://t.me/icedragon_lair) &bull; [🌐 فارسی](docs/readme/README_fa.md) &bull; [Русский](docs/readme/README_ru.md) &bull; [中文](docs/readme/README_zh.md)

</div>

---

## ✨ What Is IceDragon VPN & How Does It Work?

**IceDragon VPN** is a free, open-source cross-platform proxy & VPN suite for **Android, Windows, Linux, and macOS** built on a unified **Go Core** + **Flutter Dark-Glass UI** that unifies three independent engines without requiring accounts when you use standalone modes:

1. **🦊 Mozilla VPN Engine (HTTP/2 & HTTP/3 + ECH + HelloSplit):** Full-tunnel encrypted VPN with multi-account quota failover (50 GB/month per account), live location ping, relay support, and Connection Doctor.
2. **✈️ Standalone Telegram Proxy Engine (MTProto `ee`/`dd` + SOCKS5 Worker — Zero VPN Permission):**
   - On filtered or restrictive networks, instead of enabling a full system `VpnService`, IceDragon binds a local Telegram gateway (`127.0.0.1:1443` for MTProto, `127.0.0.1:10808` for SOCKS5 calls/relay).
   - Traffic from Telegram is wrapped in **FakeTLS (`ee` HMAC-SHA256 ServerRandom)** or **padded obfuscated (`dd`)** framing, optionally split via **TLS HelloSplit**, and bridged over **Telegram Anycast WebSocket CDNs (`kws1..5.web.telegram.org`)** with **Media Rescue** (dedicated media DC pool slots + `256 KiB` buffers + `kws-1` shard fallback) and **Port 80 HTTP fallback** — or bridged through a user's **Cloudflare Worker `/apiws`** endpoint.
3. **🌐 Multi-Protocol V2Ray & VPN Engine (`sing-box`):** Import URIs, text configs, files, or subscription URLs across **VLESS** (Reality, Vision, WebSocket, gRPC, HTTPUpgrade, HTTP, TLS/uTLS, Fragment), **VMess**, **Trojan**, **Shadowsocks**, **Hysteria2**, **TUIC**, **SSH Tunnel**, **WireGuard**, **OpenVPN (`.ovpn`)**, and **1-Tap Free Cloudflare WARP / WARP+** registration — plus **Batch Ping & Fastest Auto-Select**, **Network Auto-Pilot**, and **SmartDNS** presets (Cloudflare, Quad9, AdGuard, Comss AI Unlock, Shecan, 403, Google, Custom).

---

### Feature Status Matrix (PC & Android)

| Capability | Status (Desktop & Android) | Notes |
| --- | --- | --- |
| **Telegram Proxy (`ee`/`dd`) + Proxy-Only Mode** | ✅ **Ready & Stable** | Runs without `VpnService` on Android and without Mozilla accounts on PC & Android (`127.0.0.1:1443` / `10808`) |
| **Media Rescue + Port 80 + TLS HelloSplit** | ✅ **Ready & Stable** | Separate media DC slots, `kws-1` fallback, HTTP Port 80 fallback, `sni`/`firstbyte`/`record` TLS splitting |
| **V2Ray Suite (`VLESS`, `VMess`, `Trojan`, `SS`, `Hysteria2`, `TUIC`, `SSH`)** | ✅ **Ready & Stable** | URI/subscription/file import, concurrent `BatchPing`, fastest auto-select & Settings panel |
| **WireGuard & 1-Tap Cloudflare WARP / WARP+** | ✅ **Ready & Stable** | Automatic X25519 keypair + Cloudflare WARP registration (`api.cloudflareclient.com`) + WARP+ license support |
| **OpenVPN (`.ovpn`)** | ✅ **Ready in Go Core** | Parses inline `<ca>`, `<cert>`, `<key>`, `<tls-auth>`, `<tls-crypt>` & remotes via `sing-box` |
| **Network Auto-Pilot & SmartDNS Presets** | ✅ **Ready & Stable** | Multi-probe calibration (`HelloSplit`, ports 80/443, Telegram CDN, DoH latency) & Comss AI / Shecan / 403 presets |
| **NPV Tunnel (`.npvt`)** | ❌ **Not Supported** | `.npvt` uses closed proprietary encryption that cannot be decoded safely; standard V2Ray/SSH links work directly |
| **AmneziaWG (`Jc/S1/S2/H1..H4`)** | ⚠️ **Partial (Standard WG)** | Extra AWG parameters are parsed and surfaced with a capability note; `sing-box` dials standard WireGuard framing |
| **Cloudflare WARP MASQUE (HTTP/3)** | ⚠️ **Not Included** | Core uses WireGuard-based WARP rather than a separate native C++ BoringSSL MASQUE engine |
| **Live Camera QR Scanner** | ℹ️ **Omitted by Design** | Clipboard paste, text URI, file picker (`.conf`/`.ovpn`/`.json`/`.txt`) & subscription URL import keep builds dependency-light |

---

## ✨ Why IceDragon VPN?

**IceDragon VPN** is a fast, free, and open-source Android VPN built for speed, stability, and everyday privacy. Powered by high-throughput **HTTP/2 & HTTP/3** encrypted tunnels, smart multi-account failover, and a sleek **Dark-Glass** interface, it delivers reliable, low-latency connectivity in a single tap.

### Key Highlights

- 🧊 **Dark-Glass Experience:** Clean, fluid, battery-friendly dark UI with instant splash launch (`#070A18`), adaptive dragon crest icon, and real-time connection metrics.
- 🚀 **HTTP/2 & HTTP/3 Encrypted Tunnels:** High-speed encrypted transport built to stay fast and resilient across demanding networks.
- 🔄 **50 GB/month per Account + Smart Failover:** Seamlessly switch between saved accounts at your configured threshold without dropping active connections.
- ⚡ **Quick Server Chips with Live Latency:** One-tap access to recent locations on the home screen with color-coded ping badges (`ms`), plus automatic fastest-server selection.
- 🩺 **1-Tap Auto-Fix & Connect:** Built-in Connection Doctor diagnoses core, DNS, TLS, and relay issues and gets you connected automatically.
- 📲 **Home Screen Widget & Quick Settings Tile:** Connect, disconnect, or reconnect straight from your Android home screen widget or status-bar notification.
- 🛡️ **App Split Tunneling & Built-in Bypass Tools:** Per-app VPN bypass, TLS fragmentation, custom DoH/DoT DNS, and relay support for restrictive networks.
- 🔔 **Automatic Update Notifications:** Stay effortlessly up to date with non-intrusive in-app notifications and direct APK downloads from GitHub Releases.

---

## 📸 Screenshots

<h3 align="center">🖥️ Desktop Dashboard (Windows &bull; macOS &bull; Linux)</h3>

<table align="center" width="100%">
  <tr>
    <th align="center" width="50%">Connected Dashboard &amp; Live Speed Graph (TUN Mode)</th>
    <th align="center" width="50%">Server Selection, Real Latency Test &amp; Smart Routing</th>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/desktop_connected.jpg" alt="IceDragon VPN Desktop Connected Dashboard" width="100%">
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/desktop_servers.png" alt="IceDragon VPN Desktop Server List" width="100%">
    </td>
  </tr>
</table>

<h3 align="center">📱 Mobile Experience (Android)</h3>

<table align="center" width="100%">
  <tr>
    <th align="center" width="20%">VPN Mode</th>
    <th align="center" width="20%">Dedicated DNS Mode</th>
    <th align="center" width="20%">Settings Hub</th>
    <th align="center" width="20%">DNS Providers</th>
    <th align="center" width="20%">Preferences &amp; Graphs</th>
  </tr>
  <tr>
    <td align="center" width="20%">
      <img src="docs/screenshots/mobile_home_vpn.jpg" alt="Android Home - VPN Mode" width="100%">
    </td>
    <td align="center" width="20%">
      <img src="docs/screenshots/mobile_home_dns.jpg" alt="Android Home - DNS Mode" width="100%">
    </td>
    <td align="center" width="20%">
      <img src="docs/screenshots/mobile_settings.jpg" alt="Android Settings Hub" width="100%">
    </td>
    <td align="center" width="20%">
      <img src="docs/screenshots/mobile_dns.jpg" alt="DNS Selection" width="100%">
    </td>
    <td align="center" width="20%">
      <img src="docs/screenshots/mobile_general.png" alt="General Settings" width="100%">
    </td>
  </tr>
</table>

---

## 📥 Quick Download

Choose the package matching your device (Android, Windows, Linux, or macOS):

<table>
  <tr>
    <th>Edition</th>
    <th>Recommended For</th>
    <th>Download</th>
  </tr>
  <tr>
    <td><strong>Android ARM64 (<code>arm64-v8a</code>)</strong></td>
    <td>Modern Android phones &amp; tablets (recommended)</td>
    <td><a href="https://github.com/amirwoolyt-maker/icedragon-vpn/releases/latest/download/IceDragon-VPN-Android-arm64-v8a.apk"><img src="https://img.shields.io/badge/Download-ARM64%20APK-38BDF8?style=flat-square&logo=android" alt="Download ARM64 APK"></a></td>
  </tr>
  <tr>
    <td><strong>Android Universal</strong></td>
    <td>Any Android device (includes all CPU architectures)</td>
    <td><a href="https://github.com/amirwoolyt-maker/icedragon-vpn/releases/latest/download/IceDragon-VPN-Android-universal.apk"><img src="https://img.shields.io/badge/Download-Universal%20APK-6366F1?style=flat-square&logo=android" alt="Download Universal APK"></a></td>
  </tr>
  <tr>
    <td><strong>Android ARMv7 (<code>armeabi-v7a</code>)</strong></td>
    <td>Older 32-bit Android phones &amp; Android TV boxes</td>
    <td><a href="https://github.com/amirwoolyt-maker/icedragon-vpn/releases/latest/download/IceDragon-VPN-Android-armeabi-v7a.apk"><img src="https://img.shields.io/badge/Download-ARMv7%20APK-38BDF8?style=flat-square&logo=android" alt="Download ARMv7 APK"></a></td>
  </tr>
  <tr>
    <td><strong>Android x86_64</strong></td>
    <td>x86_64 Chromebooks, emulators &amp; tablets</td>
    <td><a href="https://github.com/amirwoolyt-maker/icedragon-vpn/releases/latest/download/IceDragon-VPN-Android-x86_64.apk"><img src="https://img.shields.io/badge/Download-x86__64%20APK-38BDF8?style=flat-square&logo=android" alt="Download x86_64 APK"></a></td>
  </tr>
  <tr>
    <td><strong>Windows x64 Installer</strong></td>
    <td>Windows 10/11 64-bit setup wizard (recommended)</td>
    <td><a href="https://github.com/amirwoolyt-maker/icedragon-vpn/releases/latest/download/IceDragon-VPN-Windows-Setup-x64.exe"><img src="https://img.shields.io/badge/Download-Windows%20Setup-0078D4?style=flat-square&logo=windows" alt="Download Windows Installer"></a></td>
  </tr>
  <tr>
    <td><strong>Windows x64 Portable</strong></td>
    <td>Portable ZIP (no installation required)</td>
    <td><a href="https://github.com/amirwoolyt-maker/icedragon-vpn/releases/latest/download/IceDragon-VPN-Windows-x64.zip"><img src="https://img.shields.io/badge/Download-Windows%20ZIP-0078D4?style=flat-square&logo=windows" alt="Download Windows Portable ZIP"></a></td>
  </tr>
  <tr>
    <td><strong>Linux x64 (<code>amd64</code>)</strong></td>
    <td>Ubuntu, Debian, Fedora &amp; standard 64-bit Linux PCs</td>
    <td><a href="https://github.com/amirwoolyt-maker/icedragon-vpn/releases/latest/download/IceDragon-VPN-Linux-amd64.tar.gz"><img src="https://img.shields.io/badge/Download-Linux%20amd64-FCC624?style=flat-square&logo=linux&logoColor=black" alt="Download Linux amd64"></a></td>
  </tr>
  <tr>
    <td><strong>Linux ARM64 (<code>arm64</code>)</strong></td>
    <td>64-bit ARM Linux desktops &amp; SBCs</td>
    <td><a href="https://github.com/amirwoolyt-maker/icedragon-vpn/releases/latest/download/IceDragon-VPN-Linux-arm64.tar.gz"><img src="https://img.shields.io/badge/Download-Linux%20arm64-FCC624?style=flat-square&logo=linux&logoColor=black" alt="Download Linux arm64"></a></td>
  </tr>
  <tr>
    <td><strong>macOS Universal (<code>DMG</code>)</strong></td>
    <td>Apple Silicon (M-series) &amp; Intel Macs</td>
    <td><a href="https://github.com/amirwoolyt-maker/icedragon-vpn/releases/latest/download/IceDragon-VPN-macOS.dmg"><img src="https://img.shields.io/badge/Download-macOS%20DMG-111827?style=flat-square&logo=apple" alt="Download macOS DMG"></a></td>
  </tr>
</table>

> Browse all versions, release notes, and SHA-256 checksums on the [Releases page](https://github.com/amirwoolyt-maker/icedragon-vpn/releases).

---

## 💬 Community & Updates

Join the official IceDragon VPN Telegram channel for announcements, troubleshooting tips, release alerts, and direct community support:

👉 **[t.me/icedragon_lair](https://t.me/icedragon_lair)** (`@icedragon_lair`)

---

## 🛠️ Building from Source

GitHub Actions automatically runs Go &amp; Flutter tests and builds signed release APKs on every push to `main` via [`.github/workflows/build-apk.yml`](.github/workflows/build-apk.yml).

To build APKs locally on Windows:

```powershell
.\scripts\build-apk-windows.ps1 -ToolsRoot "E:\icedragon-dev-tools"
```

---

## 📄 License

Released under the [GNU General Public License v3.0](LICENSE).
