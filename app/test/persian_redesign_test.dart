import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icedragon_vpn/app_settings.dart';
import 'package:icedragon_vpn/core/core_controller.dart';
import 'package:icedragon_vpn/mobile/dns_catalog.dart';
import 'package:icedragon_vpn/ui/app.dart';
import 'package:icedragon_vpn/ui/persian_theme_widgets.dart';

import 'widget_test.dart' show FakeApi, stillMotion;

void main() {
  testWidgets(
    'Power orb keeps exact size and top-center position across Obsidian and Sunlit themes on desktop & phone without overflows',
    (tester) async {
      stillMotion(tester);
      final api = FakeApi()..on = false;
      final settings = AppSettings();
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );

      // 1. Desktop 1200x900
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(VpnApp(core: core, settings: settings));
      core.start();
      await tester.pumpAndSettle();

      final desktopOrb = find.byKey(const Key('power_orb_area'));
      expect(desktopOrb, findsOneWidget);
      final desktopRect = tester.getRect(desktopOrb);
      expect(desktopRect.width, closeTo(236.0 * 0.94, 0.5));
      expect(desktopRect.height, closeTo(236.0 * 0.94, 0.5));
      expect(desktopRect.center.dx, closeTo(600.0, 2.0));
      expect(desktopRect.center.dy, lessThan(450.0));
      expect(tester.takeException(), isNull);

      // Verify Sunlit Parchment & Obsidian Night Basalt theme toggle cleanly
      expect(
        PersianColors.of(tester.element(desktopOrb)).stoneCanvas,
        PersianColors.sunlit.stoneCanvas,
      );
      await tester.tap(find.byKey(const Key('util_theme_btn')));
      await tester.pumpAndSettle();
      expect(
        PersianColors.of(tester.element(desktopOrb)).stoneCanvas,
        PersianColors.obsidian.stoneCanvas,
      );
      await tester.tap(find.byKey(const Key('util_theme_btn')));
      await tester.pumpAndSettle();
      expect(
        PersianColors.of(tester.element(desktopOrb)).stoneCanvas,
        PersianColors.sunlit.stoneCanvas,
      );
      expect(tester.takeException(), isNull);

      // 2. Phone 400x860
      tester.view.physicalSize = const Size(400, 860);
      await tester.pumpAndSettle();

      final phoneOrb = find.byKey(const Key('power_orb_area'));
      expect(phoneOrb, findsOneWidget);
      final phoneRect = tester.getRect(phoneOrb);
      expect(phoneRect.width, closeTo(236.0 * 0.88, 0.5));
      expect(phoneRect.height, closeTo(236.0 * 0.88, 0.5));
      expect(phoneRect.center.dx, closeTo(200.0, 2.0));
      expect(phoneRect.center.dy, lessThan(430.0));
      expect(tester.takeException(), isNull);

      // 3. Narrow phone 320x640 (no overflow)
      tester.view.physicalSize = const Size(320, 640);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('persian_scroll_nav')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    },
  );

  testWidgets(
    'Three ancient parchment scrolls display exact Charcoal, Deep Lapis, and Deep Crimson ink colors and never connect on tab switch',
    (tester) async {
      stillMotion(tester);
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final api = FakeApi()..on = false;
      final settings = AppSettings();
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );
      await tester.pumpWidget(VpnApp(core: core, settings: settings));
      core.start();
      await tester.pumpAndSettle();

      final vpnTab = find.byKey(const Key('scroll_tab_vpn'));
      final dnsTab = find.byKey(const Key('scroll_tab_dns'));
      final proxyTab = find.byKey(const Key('scroll_tab_proxy'));
      expect(vpnTab, findsOneWidget);
      expect(dnsTab, findsOneWidget);
      expect(proxyTab, findsOneWidget);

      Color labelColor(Finder tab, String text) {
        final w = tester.widget<Text>(
          find.descendant(of: tab, matching: find.text(text)),
        );
        return w.style!.color!;
      }

      expect(labelColor(vpnTab, 'VPN'), const Color(0xFF1F1D1A));
      expect(labelColor(dnsTab, 'DNS'), const Color(0xFF122B6B));
      expect(labelColor(proxyTab, 'Proxy'), const Color(0xFF7B1113));

      await tester.tap(dnsTab);
      await tester.pumpAndSettle();
      expect(settings.homeConnectionMode, 'dns');
      expect(api.on, isFalse);
      expect(api.systemDnsActive, isFalse);

      await tester.tap(proxyTab);
      await tester.pumpAndSettle();
      expect(settings.homeConnectionMode, 'proxy');
      expect(api.on, isFalse);
      expect(api.browserProxyArmed, isFalse);

      await tester.tap(vpnTab);
      await tester.pumpAndSettle();
      expect(settings.homeConnectionMode, 'vpn');
      expect(api.on, isFalse);

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    },
  );

  testWidgets(
    'Strict Select-First & Disconnect-First across VPN, DNS, and Proxy + Smart Auto DNS + Browser/Telegram Proxy sync',
    (tester) async {
      stillMotion(tester);
      tester.view.physicalSize = const Size(1200, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final api = FakeApi()
        ..on = false
        ..storedProfiles.addAll([
          {
            'id': 'warp-1',
            'name': 'Cloudflare WARP',
            'protocol': 'warp',
            'server': '162.159.192.1',
            'port': 2408,
            'latency_ms': 38,
          },
          {
            'id': 'vless-de',
            'name': 'Frankfurt Rapid',
            'protocol': 'vless',
            'server': '198.51.100.8',
            'port': 443,
            'country_code': 'DE',
            'country_name': 'Germany',
            'latency_ms': 49,
          },
        ]);
      final settings = AppSettings();
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );
      await tester.pumpWidget(VpnApp(core: core, settings: settings));
      core.start();
      await tester.pumpAndSettle();

      // 1. VPN Scroll: clicking WARP/V2Ray/Mozilla items ONLY stages them
      expect(find.byKey(const Key('vpn_cat_all')), findsOneWidget);
      expect(find.byKey(const Key('vpn_cat_mozilla')), findsOneWidget);
      expect(find.byKey(const Key('vpn_cat_warp')), findsOneWidget);
      expect(find.byKey(const Key('vpn_cat_v2ray')), findsOneWidget);

      await tester.ensureVisible(find.text('Frankfurt Rapid'));
      await tester.tap(find.text('Frankfurt Rapid'));
      await tester.pumpAndSettle();
      expect(settings.stagedVpnEngine, 'profiles');
      expect(settings.stagedProfileId, 'vless-de');
      expect(api.on, isFalse);
      expect(api.activeProfileId, isEmpty);

      // 2. DNS Scroll: verify consolidated legacy + new catalog & Smart Automatic DNS
      await tester.tap(find.byKey(const Key('scroll_tab_dns')));
      await tester.pumpAndSettle();
      expect(DnsCatalog.builtinProviders.length, greaterThanOrEqualTo(20));
      expect(find.byKey(const Key('dns_card_auto')), findsOneWidget);
      expect(find.byKey(const Key('dns_card_cloudflare')), findsOneWidget);
      expect(find.byKey(const Key('dns_card_quad9')), findsOneWidget);
      expect(find.byKey(const Key('dns_card_shecan')), findsOneWidget);
      expect(find.byKey(const Key('dns_card_dns403')), findsOneWidget);
      expect(find.byKey(const Key('dns_card_comss_ai')), findsOneWidget);

      // Probe Smart Automatic DNS -> ranks fastest without activating OS DNS
      await tester.tap(find.byKey(const Key('dns_auto_probe_btn')));
      await tester.pumpAndSettle();
      expect(api.autoProbeCalls, 1);
      expect(api.systemDnsActive, isFalse);
      expect(find.text('Cloudflare · DoH · 14 ms'), findsOneWidget);

      // Selecting Quad9 only stages it
      await tester.ensureVisible(find.byKey(const Key('dns_card_quad9')));
      await tester.tap(find.byKey(const Key('dns_card_quad9')));
      await tester.pumpAndSettle();
      expect(settings.stagedDnsPresetId, 'quad9');
      expect(api.systemDnsActive, isFalse);

      // Connect DNS exclusively via Power orb -> applies System DNS, second tap clears it
      await tester.ensureVisible(find.byKey(const Key('power_orb_area')));
      await tester.tap(find.byKey(const Key('power_orb_area')));
      await tester.pumpAndSettle();
      expect(api.systemDnsActive, isTrue);
      expect(api.systemDnsPresetId, 'quad9');

      await tester.tap(find.byKey(const Key('power_orb_area')));
      await tester.pumpAndSettle();
      expect(api.systemDnsActive, isFalse);

      // 3. Proxy Scroll: Browser Proxy & Telegram Proxy strict staging + Disconnect-First
      await tester.tap(find.byKey(const Key('scroll_tab_proxy')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('proxy_submode_browser')));
      await tester.tap(find.byKey(const Key('proxy_submode_browser')));
      await tester.pumpAndSettle();
      expect(settings.stagedProxySubMode, 'browser_extension');
      expect(api.on, isFalse);
      expect(api.browserProxyArmed, isFalse);

      // Power ON -> Browser Proxy active & chrome extension armed
      await tester.ensureVisible(find.byKey(const Key('power_orb_area')));
      await tester.tap(find.byKey(const Key('power_orb_area')));
      await tester.pumpAndSettle();
      expect(api.on, isTrue);
      expect(api.browserProxyArmed, isTrue);
      expect(find.text('Extension Sync: Armed & Active'), findsOneWidget);

      // Staging Telegram Proxy while Browser Proxy is live triggers Disconnect-First banner and keeps Browser live
      await tester.ensureVisible(
        find.byKey(const Key('proxy_submode_telegram')),
      );
      await tester.tap(find.byKey(const Key('proxy_submode_telegram')));
      await tester.pumpAndSettle();
      expect(settings.stagedProxySubMode, 'telegram');
      expect(find.byKey(const Key('disconnect_first_banner')), findsOneWidget);
      expect(api.browserProxyArmed, isTrue);
      expect(api.engineMode, isNot('tg_proxy'));

      // Switching to DNS scroll while connected also warns Disconnect-First without tearing down Browser Proxy
      await tester.tap(find.byKey(const Key('scroll_tab_dns')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('disconnect_first_banner')), findsOneWidget);
      expect(api.browserProxyArmed, isTrue);
      expect(api.systemDnsActive, isFalse);

      // Power OFF -> immediately disarms Browser Proxy!
      await tester.ensureVisible(find.byKey(const Key('power_orb_area')));
      await tester.tap(find.byKey(const Key('power_orb_area')));
      await tester.pumpAndSettle();
      expect(api.on, isFalse);
      expect(api.browserProxyArmed, isFalse);

      // Switch back to Proxy scroll (Telegram already staged) & press Power -> starts tg_proxy with browserProxyArmed=false!
      await tester.tap(find.byKey(const Key('scroll_tab_proxy')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('power_orb_area')));
      await tester.tap(find.byKey(const Key('power_orb_area')));
      await tester.pumpAndSettle();
      expect(api.on, isTrue);
      expect(api.engineMode, 'tg_proxy');
      expect(api.browserProxyArmed, isFalse);

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    },
  );

  testWidgets(
    'Browser Proxy honors staged WARP/V2Ray profile and VPN->Proxy tab switch shows Disconnect-First without proxy leakage',
    (tester) async {
      stillMotion(tester);
      tester.view.physicalSize = const Size(1200, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final api = FakeApi()
        ..on = false
        ..storedProfiles.add({
          'id': 'warp-1',
          'name': 'Cloudflare WARP',
          'protocol': 'warp',
          'server': '162.159.192.1',
          'port': 2408,
          'latency_ms': 38,
        });
      final settings = AppSettings();
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );
      await tester.pumpWidget(VpnApp(core: core, settings: settings));
      core.start();
      await tester.pumpAndSettle();

      // Stage WARP profile on VPN scroll, then stage Browser Proxy and Power ON
      await tester.ensureVisible(find.text('Cloudflare WARP'));
      await tester.tap(find.text('Cloudflare WARP'));
      await tester.pumpAndSettle();
      expect(settings.stagedProfileId, 'warp-1');

      await tester.tap(find.byKey(const Key('scroll_tab_proxy')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('proxy_submode_browser')));
      await tester.tap(find.byKey(const Key('proxy_submode_browser')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('power_orb_area')));
      await tester.tap(find.byKey(const Key('power_orb_area')));
      await tester.pumpAndSettle();
      expect(api.on, isTrue);
      expect(api.engineMode, 'profiles');
      expect(api.activeProfileId, 'warp-1');
      expect(api.browserProxyArmed, isTrue);

      // Power OFF -> clears browser proxy and returns to idle
      await tester.tap(find.byKey(const Key('power_orb_area')));
      await tester.pumpAndSettle();
      expect(api.on, isFalse);
      expect(api.browserProxyArmed, isFalse);

      // Connect WARP VPN (proxy-only, browserProxyArmed=false), then tap Proxy scroll
      await tester.tap(find.byKey(const Key('scroll_tab_vpn')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('power_orb_area')));
      await tester.tap(find.byKey(const Key('power_orb_area')));
      await tester.pumpAndSettle();
      expect(api.on, isTrue);
      expect(api.browserProxyArmed, isFalse);

      await tester.tap(find.byKey(const Key('scroll_tab_proxy')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('disconnect_first_banner')), findsOneWidget);
      expect(api.browserProxyArmed, isFalse);

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    },
  );
}
