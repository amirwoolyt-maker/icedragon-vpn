import 'package:flutter/material.dart';

import 'widgets.dart';

/// In-app Feature Guide, Compatibility Matrix & How-It-Works Overview.
/// Set [embedded] to true when rendering inside an outer scroll view such as
/// [SettingsPage] so the column never nests an unbounded [ListView].
class FeatureGuidePage extends StatelessWidget {
  const FeatureGuidePage({super.key, this.embedded = false});

  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    final bodyChildren = <Widget>[
      PageTitle(isFa ? 'راهنمای کامل قابلیت‌ها و وضعیت' : 'Features & Status Guide'),
      const SizedBox(height: 12),
      Panel(
        title: isFa ? 'هخامنش چطور کار می‌کند؟' : 'Overview & How It Works',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isFa
                  ? 'هخامنش سه موتور مستقل را در یک هسته واحد ترکیب می‌کند:\n'
                        '۱) موتور اصلی موزیلا VPN (HTTP/2 و HTTP/3 + Fragment + ECH)\n'
                        '۲) موتور پروکسی تلگرام بدون نیاز به VPN سیستم (MTProto FakeTLS/dd روی CDN تلگرام + SOCKS5 و Cloudflare Worker + Media Rescue)\n'
                        '۳) موتور چندپروتکله V2Ray و VPNهای دیگر (بر پایه هسته داخلی برای VLESS، VMess، Trojan، Shadowsocks، Hysteria2، TUIC، WireGuard، WARP، OpenVPN، IKEv2 و SSH)'
                  : 'هخامنش (Hakhamanesh) unifies three independent engines in one Go core:\n'
                        '1) Mozilla VPN Engine (HTTP/2 & HTTP/3 + HelloSplit + ECH)\n'
                        '2) Standalone Telegram Proxy without system VPN permission (MTProto FakeTLS/dd over Telegram WebSocket CDN + SOCKS5 Cloudflare Worker + Media Rescue)\n'
                        '3) Multi-Protocol V2Ray & VPN Engine powered by sing-box + userspace IKEv2 (VLESS, VMess, Trojan, Shadowsocks, Hysteria2, TUIC, WireGuard, WARP, OpenVPN, IKEv2, SSH)',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 10),
            Text(
              isFa
                  ? 'مثال ساده: در اینترنت‌های محدود (یا زمانی که نمی‌خواهید کل گوشی روی VPN برود)، حالت «پروکسی تلگرام» ترافیک تلگرام را به شاردهای WebSocket CDN هدایت می‌کند؛ بنابراین بدون نیاز به حساب موزیلا و بدون روشن کردن VPN کل سیستم کار می‌کند.'
                  : 'Example: When you only need Telegram or are on restricted mobile networks, Telegram Proxy Mode bridges MTProto connections to Telegram Anycast WebSocket gateways without turning on system VPN or consuming Mozilla quota.',
              style: muted,
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      Panel(
        title: isFa ? 'اتوپایلت شبکه (Auto-Pilot) برای کدام بخش‌هاست؟' : 'What Does Network Auto-Pilot Configure?',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isFa
                  ? 'اتوپایلت روی کل لایه عبور از فیلترینگ شبکه عمل می‌کند و با یک کلیک اینترنت فعلی شما (همراه اول، ایرانسل، شاتل، مخابرات یا Wi-Fi) را تست و تنظیم می‌کند:\n'
                        '• برای بخش VPN (موزیلا و سرورها): اندازه و تاخیر تکه‌تکه‌سازی TLS (Fragment / HelloSplit) را روی حالت بهینه می‌گذارد.\n'
                        '• برای بخش پروکسی تلگرام: TLS Split و پورت جایگزین ۸۰/۴۴۳ را هماهنگ می‌کند.\n'
                        '• برای بخش DNS و دسترسی هسته: DoH ضدتحریم را بررسی و اعمال می‌کند.'
                  : 'Auto-Pilot tests your active network link and automatically calibrates censorship-bypass transport across:\n'
                        '• VPN (Mozilla & profiles): Optimal TLS Fragment / HelloSplit sizing.\n'
                        '• Telegram Proxy: WebSocket CDN TLS Split and port 80/443 fallback.\n'
                        '• Control-plane & DNS: DoH bypass and reachability tuning.',
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      Panel(
        title: isFa ? 'تفاوت نسخه رایگان و نسخه Pro' : 'Free Plan vs Pro Limits',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _StatusRow(
              icon: Icons.send_rounded,
              color: theme.colorScheme.primary,
              title: isFa ? 'پروکسی تلگرام: حداکثر ۳ پروکسی در نسخه رایگان' : 'Telegram Proxy: Up to 3 Proxies on Free Plan',
              subtitle: isFa
                  ? 'در نسخه رایگان تا ۳ پروکسی آماده و قابل اتصال دارید. برای ساخت پروکسی‌های جدید بیشتر و استفاده هم‌زمان از همه آن‌ها، نسخه Pro لازم است.'
                  : 'Free users can create and use up to 3 proxies. Unlock Pro to create and use unlimited Telegram proxies.',
            ),
            const Divider(height: 20),
            _StatusRow(
              icon: Icons.cloud_done_rounded,
              color: theme.colorScheme.primary,
              title: isFa ? 'کلودفلر WARP: روزانه ۱ اکانت در نسخه رایگان' : 'Cloudflare WARP: 1 Creation per Day on Free Plan',
              subtitle: isFa
                  ? 'کاربران رایگان روزی ۱ بار می‌توانند اکانت WARP یا MASQUE بسازند (حذف کردن اکانت قبلی سهمیه همان روز را برنمی‌گرداند). کاربران Pro محدودیتی ندارند.'
                  : 'Free users get 1 WARP/MASQUE account creation per day (deleting a created profile does not restore today\'s quota). Pro unlocks unlimited creations.',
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
              title: 'Hysteria2 · TUIC · SSH · WireGuard · AmneziaWG · WARP & MASQUE',
              subtitle: isFa
                  ? 'پایدار در هسته Go و اندروید · مبهم‌سازی کامل AmneziaWG (Jc/S1/S2/H1..H4) + موتور HTTP/3 QUIC Cloudflare MASQUE و وارپ رایگان'
                  : 'Stable in Go core & Android · Full AmneziaWG obfuscation (Jc/S1/S2/H1..H4), free WARP & Cloudflare MASQUE (HTTP/3 CONNECT-IP)',
            ),
            const Divider(height: 20),
            _StatusRow(
              icon: Icons.check_circle_rounded,
              color: StatusColors.good,
              title: isFa ? 'کد QR اشتراک‌گذاری و اسکن · OpenVPN · Auto-Pilot · SmartDNS' : 'QR Share/Scan · OpenVPN (.ovpn) · Auto-Pilot · SmartDNS',
              subtitle: isFa
                  ? 'نمایش بارکد QR برای تلگرام و تمام سرورها، اسکن QR از تصویر/گالری، پارس inline گواهی .ovpn، Auto-Pilot و پروفایل‌های Comss / Shecan / 403'
                  : 'Scannable QR codes for Telegram & servers, QR image scanner, inline .ovpn certificates, network Auto-Pilot & SmartDNS presets',
            ),
            const Divider(height: 20),
            _StatusRow(
              icon: Icons.check_circle_rounded,
              color: StatusColors.good,
              title: isFa ? 'ویندسکرایب کامل (Stealth / WStunnel) + Kill Switch ویندوز' : 'Full Windscribe (Stealth / WStunnel) + Windows WFP Kill Switch',
              subtitle: isFa
                  ? 'پشتیبانی کامل IKEv2، WireGuard، OpenVPN UDP/TCP، Stealth (TLS) و WStunnel همراه با تست بهترین پروتکل/پورت، جابه‌جایی خودکار در تغییر شبکه و Kill Switch واقعی ویندوز (WFP + جلوگیری از نشت DNS/DoT).'
                  : 'Full IKEv2, WireGuard, OpenVPN UDP/TCP, Stealth (TLS) & WStunnel with smart protocol probing, auto-reconnect on network switches, and Windows WFP Kill Switch + DNS/DoT leak guard.',
            ),
            const Divider(height: 20),
            _StatusRow(
              icon: Icons.info_rounded,
              color: StatusColors.busy,
              title: isFa ? 'محدودیت شفاف (فرمت بسته)' : 'Honest Limitations',
              subtitle: isFa
                  ? '• فایل‌های رمزگذاری‌شده NPV Tunnel (.npvt): از رمزنگاری بسته و اختصاصی استفاده می‌کنند و غیرقابل رمزگشایی هستند (لینک‌های استاندارد V2Ray/SSH/WG پشتیبانی می‌شوند).'
                  : '• Encrypted NPV Tunnel (.npvt): Proprietary closed encryption cannot be decrypted; import standard URIs or WireGuard/OpenVPN configs instead.',
            ),
          ],
        ),
      ),
    ];

    if (embedded) {
      return Column(
        key: const Key('feature_guide_embedded'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: bodyChildren,
      );
    }

    return ListView(
      padding: pagePadding(context),
      children: bodyChildren,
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
