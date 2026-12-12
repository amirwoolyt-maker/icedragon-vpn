import 'package:flutter/material.dart';

import 'widgets.dart';

/// In-app Feature Guide, Compatibility Matrix & How-It-Works Overview
/// (modeled after Mirrly-style documentation in both Persian and English).
class FeatureGuidePage extends StatelessWidget {
  const FeatureGuidePage({super.key});

  @override
  Widget build(BuildContext context) {
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return ListView(
      padding: pagePadding(context),
      children: [
        PageTitle(isFa ? 'راهنمای کامل قابلیت‌ها و وضعیت' : 'Features & Status Guide'),
        const SizedBox(height: 12),
        Panel(
          title: isFa ? 'IceDragon VPN چطور کار می‌کند؟' : 'Overview & How It Works',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isFa
                    ? 'IceDragon VPN سه موتور مستقل را در یک هسته واحد ترکیب می‌کند:\n'
                        '۱) موتور اصلی موزیلا VPN (HTTP/2 و HTTP/3 + Fragment + ECH)\n'
                        '۲) موتور پروکسی تلگرام بدون نیاز به VPN سیستم (MTProto FakeTLS/dd روی CDN تلگرام + SOCKS5 و Cloudflare Worker + Media Rescue)\n'
                        '۳) موتور چندپروتکله V2Ray و VPNهای دیگر (بر پایه هسته sing-box برای VLESS، VMess، Trojan، Shadowsocks، Hysteria2، TUIC، WireGuard، WARP، OpenVPN و SSH)'
                    : 'IceDragon VPN unifies three independent engines in one Go core:\n'
                        '1) Mozilla VPN Engine (HTTP/2 & HTTP/3 + HelloSplit + ECH)\n'
                        '2) Standalone Telegram Proxy without system VPN permission (MTProto FakeTLS/dd over Telegram WebSocket CDN + SOCKS5 Cloudflare Worker + Media Rescue)\n'
                        '3) Multi-Protocol V2Ray & VPN Engine powered by sing-box (VLESS, VMess, Trojan, Shadowsocks, Hysteria2, TUIC, WireGuard, WARP, OpenVPN, SSH)',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 10),
              Text(
                isFa
                    ? 'مثال ساده: در اینترنت‌های محدود (یا زمانی که نمی‌خواهید کل گوشی روی VPN برود)، حالت «پروکسی تلگرام» ترافیک تلگرام را به شاردهای WebSocket CDN (kws1..5.web.telegram.org) هدایت می‌کند، بنابراین بدون نیاز به حساب موزیلا و بدون مصرف سهمیه کار می‌کند.'
                    : 'Example: When you only need Telegram or are on restricted mobile networks, Telegram Proxy Mode bridges MTProto connections to Telegram Anycast WebSocket gateways without turning on system VPN or consuming Mozilla quota.',
                style: muted,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Panel(
          title: isFa ? 'وضعیت فنی قابلیت‌ها (پیسی و اندروید)' : 'Feature Support Status (Desktop & Android)',
          child: Column(
            children: [
              _StatusRow(
                icon: Icons.check_circle_rounded,
                color: StatusColors.good,
                title: isFa ? 'پروکسی تلگرام + FakeTLS (ee / dd) + Media Rescue' : 'Telegram Proxy (FakeTLS/dd) + Media Rescue',
                subtitle: isFa
                    ? 'پایدار در دسکتاپ و اندروید · اجرا بدون دسترسی VpnService، پورت جایگزین 80/443 و بافر اختصاصی دانلود مدیا'
                    : 'Stable on Desktop & Android · Proxy-Only mode, port 80/443 fallback & dedicated media buffers',
              ),
              const Divider(height: 20),
              _StatusRow(
                icon: Icons.check_circle_rounded,
                color: StatusColors.good,
                title: 'VLESS (Reality/Vision/WS/gRPC) · VMess · Trojan · SS',
                subtitle: isFa
                    ? 'پایدار در دسکتاپ و اندروید · ایمپورت لینک، سابسکریپشن، تست پینگ دسته‌ای و انتخاب سریع‌ترین سرور'
                    : 'Stable on Desktop & Android · URI, subscription import, batch ping & auto-select fastest',
              ),
              const Divider(height: 20),
              _StatusRow(
                icon: Icons.check_circle_rounded,
                color: StatusColors.good,
                title: 'Hysteria2 · TUIC · SSH Tunnel · WireGuard · Cloudflare WARP',
                subtitle: isFa
                    ? 'پایدار در دسکتاپ و اندروید · ساخت خودکار کانفیگ رایگان Cloudflare WARP و کلید WARP+'
                    : 'Stable on Desktop & Android · Includes 1-tap free Cloudflare WARP / WARP+ registration',
              ),
              const Divider(height: 20),
              _StatusRow(
                icon: Icons.check_circle_rounded,
                color: StatusColors.good,
                title: 'OpenVPN (.ovpn) · Auto-Pilot · SmartDNS',
                subtitle: isFa
                    ? 'پایدار در هسته Go · پارس inline گواهی‌ها، کالیبراسیون شبکه Auto-Pilot و پروفایل‌های Comss / Shecan / 403'
                    : 'Stable in Go core · Inline .ovpn certificates, network Auto-Pilot & SmartDNS presets',
              ),
              const Divider(height: 20),
              _StatusRow(
                icon: Icons.info_rounded,
                color: StatusColors.busy,
                title: isFa ? 'محدودیت‌های شفاف (اضافه نشده یا محدود)' : 'Honest Limitations & Omitted Items',
                subtitle: isFa
                    ? '• فایل‌های رمزگذاری‌شده NPV Tunnel (.npvt): فرمت بسته و غیرقابل رمزگشایی هستند (لینک‌های استاندارد V2Ray/SSH پشتیبانی می‌شوند).\n'
                        '• AmneziaWG: پارامترهای Jc/S1/H1 خوانده می‌شوند ولی sing-box فعلاً ساختار WireGuard استاندارد را اجرا می‌کند.\n'
                        '• WARP MASQUE (HTTP/3): هسته از WARP بر بستر WireGuard استفاده می‌کند؛ موتور C++ BoringSSL MASQUE اضافه نشده.\n'
                        '• اسکن دوربین QR: برای سبک و پایدار ماندن بیلدها اضافه نشده؛ ایمپورت با متن، کلیپ‌بورد، فایل و لینک اشتراک انجام می‌شود.'
                    : '• Encrypted NPV Tunnel (.npvt): Proprietary closed encryption cannot be decrypted; import standard URIs instead.\n'
                        '• AmneziaWG: Jc/S1/H1..H4 fields are parsed and surfaced with a note; sing-box dials standard WireGuard wire framing.\n'
                        '• WARP MASQUE: Uses Cloudflare WARP WireGuard rather than C++ BoringSSL quiche.\n'
                        '• Live camera QR scanner: Omitted to avoid native camera dependency bloat; use paste, clipboard, file, or subscription import.',
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 20, color: color),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
