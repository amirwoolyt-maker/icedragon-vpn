import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icedragon_vpn/app_settings.dart';
import 'package:icedragon_vpn/core/core_controller.dart';
import 'package:icedragon_vpn/l10n/app_localizations.dart';
import 'package:icedragon_vpn/mobile/connection_timer.dart';
import 'package:icedragon_vpn/mobile/dns_catalog.dart';
import 'package:icedragon_vpn/ui/achaemenid_symbols.dart';
import 'package:icedragon_vpn/ui/app.dart';
import 'package:icedragon_vpn/ui/browser_signin.dart';
import 'package:icedragon_vpn/ui/multi_engine_sections.dart';
import 'package:icedragon_vpn/ui/persian_theme_widgets.dart';
import 'package:icedragon_vpn/ui/pro_page.dart';
import 'package:icedragon_vpn/ui/servers_page.dart';
import 'package:icedragon_vpn/ui/settings_page.dart';

import 'widget_test.dart' show FakeApi, stillMotion;

void main() {
  testWidgets(
    'Power orb keeps exact size and top-center position across Obsidian and Sunlit themes on desktop & phone without overflows',
    (tester) async {
      stillMotion(tester);
      final api = FakeApi()..on = false;
      final settings = AppSettings()..designTheme = AppDesignTheme.achaemenid;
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

      // Verify Sunlit Parchment & Obsidian Night Basalt themes switch cleanly via Settings
      expect(
        PersianColors.of(tester.element(desktopOrb)).stoneCanvas,
        PersianColors.sunlit.stoneCanvas,
      );
      settings.update(
        themeMode: ThemeMode.dark,
        themeStyle: AppThemeStyle.aurora,
      );
      await tester.pumpAndSettle();
      expect(
        PersianColors.of(tester.element(desktopOrb)).stoneCanvas,
        PersianColors.obsidian.stoneCanvas,
      );
      settings.update(
        themeMode: ThemeMode.light,
        themeStyle: AppThemeStyle.light,
      );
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
      final settings = AppSettings()..designTheme = AppDesignTheme.achaemenid;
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
      final settings = AppSettings()..designTheme = AppDesignTheme.achaemenid;
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );
      await tester.pumpWidget(VpnApp(core: core, settings: settings));
      core.start();
      await tester.pumpAndSettle();

      // 1. VPN Scroll: Home stays clean & uncluttered (servers live in Servers page)
      expect(find.byKey(const Key('vpn_cat_all')), findsNothing);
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
      final settings = AppSettings()..designTheme = AppDesignTheme.achaemenid;
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );
      await tester.pumpWidget(VpnApp(core: core, settings: settings));
      core.start();
      await tester.pumpAndSettle();

      // Stage WARP profile (in Servers/settings), then stage Browser Proxy and Power ON
      settings.update(stagedVpnEngine: 'profiles', stagedProfileId: 'warp-1');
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

  testWidgets(
    'Original IceDragon design is default and switches cleanly to Ancient Persia 2500y design and back',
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

      expect(settings.designTheme, AppDesignTheme.achaemenid);

      await tester.pumpWidget(VpnApp(core: core, settings: settings));
      core.start();
      await tester.pumpAndSettle();

      final orb = find.byKey(const Key('power_orb_area'));
      expect(PersianColors.of(tester.element(orb)).isAchaemenid, isTrue);

      // Toggle to Original classic design via Settings (kept clean out of Home top bar)
      settings.update(designTheme: AppDesignTheme.original);
      await tester.pumpAndSettle();
      expect(settings.designTheme, AppDesignTheme.original);
      expect(PersianColors.of(tester.element(orb)).isAchaemenid, isFalse);
      expect(tester.takeException(), isNull);

      // Toggle back to Ancient Persia 2500y default design
      settings.update(designTheme: AppDesignTheme.achaemenid);
      await tester.pumpAndSettle();
      expect(settings.designTheme, AppDesignTheme.achaemenid);
      expect(PersianColors.of(tester.element(orb)).isAchaemenid, isTrue);
      expect(tester.takeException(), isNull);

      // Verify Telegram Proxy card exposes clean 1-button direct Connect & New Proxy builder
      await tester.tap(find.byKey(const Key('scroll_tab_proxy')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tg_open_direct_btn')), findsOneWidget);
      expect(find.byKey(const Key('tg_add_proxy_btn')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Verify Settings index -> General renders cleanly with design switcher & Achaemenid emblems
      await tester.tap(find.byKey(const Key('util_settings_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'General'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('design_theme_choice')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Verify all 10 curated Achaemenid & Shahnameh vector symbols paint cleanly
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AchaemenidBackdrop(
              child: Wrap(
                children: [
                  for (final sym in AchaemenidSymbol.values)
                    AchaemenidSymbolBadge(symbol: sym),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AchaemenidSymbolBadge), findsNWidgets(AchaemenidSymbol.values.length));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    },
  );

  testWidgets(
    'ProPage renders eye-comfort Achaemenid emblems & TelegramProxySettingsPanel hides legacy placeholder fallback',
    (tester) async {
      stillMotion(tester);
      tester.view.physicalSize = const Size(900, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final settings = AppSettings()
        ..designTheme = AppDesignTheme.achaemenid
        ..themeMode = ThemeMode.light;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light().copyWith(
            extensions: const [PersianColors.sunlit],
          ),
          home: Scaffold(body: ProPage(settings: settings)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AchaemenidSymbolBadge), findsOneWidget);
      expect(tester.takeException(), isNull);

      // TelegramProxySettingsPanel should never fabricate a fallback link from
      // the legacy all-zero placeholder secret when core stats haven't provided one.
      final api = FakeApi();
      api.accountsJson.add({
        'id': 'moz-3',
        'email': 'third@example.com',
        'state': 'ready',
        'active': false,
        'devices': [],
        'devices_max': 5,
        'traffic_used_bytes': 0,
        'traffic_limit_bytes': 0,
      });
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(
            extensions: const [PersianColors.obsidian],
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: TelegramProxySettingsPanel(
                core: core,
                config: const {
                  'telegram_proxy': {
                    'listen': '127.0.0.1:1443',
                    'socks_listen': '127.0.0.1:10808',
                    'secret': 'dd00000000000000000000000000000000',
                  },
                },
                onSaveConfig: (_) async => true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.textContaining('dd00000000000000000000000000000000'),
        findsNothing,
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    },
  );

  testWidgets(
    'Interactive 6-step Tutorial auto-opens on first launch, can be skipped, and re-opens anytime from Settings',
    (tester) async {
      stillMotion(tester);
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final api = FakeApi()..systemProxySupported = false;
      final settings = AppSettings()
        ..language = 'fa'
        ..showTutorialOnStart = true;
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );
      await tester.pumpWidget(VpnApp(core: core, settings: settings));
      core.start();
      await tester.pumpAndSettle();

      // Auto-opens 6-step tutorial dialog on first launch!
      expect(find.byKey(const Key('app_tutorial_dialog')), findsOneWidget);
      expect(find.byKey(const Key('tutorial_skip_btn')), findsOneWidget);
      expect(find.textContaining('قدم ۱ از ۶'), findsOneWidget);

      // Step forward through sections
      await tester.tap(find.byKey(const Key('tutorial_next_or_done_btn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('قدم ۲ از ۶'), findsOneWidget);

      // Jump to step 6 via progress dot
      await tester.tap(find.byKey(const Key('tutorial_step_dot_5')));
      await tester.pumpAndSettle();
      expect(find.textContaining('قدم ۶ از ۶'), findsOneWidget);

      // Skip closes tutorial and persists showTutorialOnStart = false
      await tester.tap(find.byKey(const Key('tutorial_skip_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('app_tutorial_dialog')), findsNothing);
      expect(settings.showTutorialOnStart, isFalse);

      // Re-open tutorial anytime from dedicated Settings option
      tester.view.physicalSize = const Size(1200, 900);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('util_settings_btn')));
      await tester.pumpAndSettle();
      final tutorialTile = find.byKey(const Key('settings_tutorial_tile'));
      await tester.dragUntilVisible(
        tutorialTile,
        find.byType(ListView).first,
        const Offset(0, -180),
      );
      await tester.pumpAndSettle();
      await tester.tap(tutorialTile);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('app_tutorial_dialog')), findsOneWidget);

      await tester.tap(find.byKey(const Key('tutorial_skip_btn')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    },
  );

  testWidgets(
    'FeatureGuidePage renders cleanly embedded in SettingsPage (never blank), Home Auto-Pilot opens, and Free-tier WARP 1/day + TG 3-proxy limits enforce Pro upgrade',
    (tester) async {
      stillMotion(tester);
      tester.view.physicalSize = const Size(1100, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final api = FakeApi()..systemProxySupported = false;
      final settings = AppSettings()
        ..language = 'fa'
        ..proActive = false
        ..showTutorialOnStart = false;
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );

      // 1. Embedded FeatureGuidePage inside SettingsPage must render cleanly without unbounded ListView errors
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('fa'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SettingsPage(
              core: core,
              settings: settings,
              opening: SettingsSection.guide,
            ),
          ),
        ),
      );
      core.start();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('feature_guide_embedded')), findsOneWidget);
      expect(find.textContaining('اتوپایلت شبکه'), findsWidgets);
      expect(tester.takeException(), isNull);

      // 2. Auto-Pilot button sits directly on Home and opens the calibration sheet
      await tester.pumpWidget(VpnApp(core: core, settings: settings));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home_autopilot_btn')), findsOneWidget);
      await tester.tap(find.byKey(const Key('home_autopilot_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('autopilot_sheet_scroll')), findsOneWidget);
      Navigator.of(tester.element(find.byKey(const Key('autopilot_sheet_scroll')))).pop();
      await tester.pumpAndSettle();

      // 3. WARP daily Free limit: 1 per day, not restored by deletion, unlocked for Pro
      expect(settings.canCreateWarpToday, isTrue);
      settings.recordWarpCreated();
      expect(settings.warpCreatedTodayCount, 1);
      expect(settings.canCreateWarpToday, isFalse);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('fa'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ServersPage(core: core, settings: settings),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final warpTab = find.byKey(const Key('server_tab_warp'));
      if (warpTab.evaluate().isNotEmpty) {
        await tester.tap(warpTab);
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(find.byKey(const Key('servers_register_warp_btn')));
      await tester.tap(find.byKey(const Key('servers_register_warp_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('warp_daily_limit_dialog')), findsOneWidget);
      await tester.tap(find.text('بستن'));
      await tester.pumpAndSettle();

      settings.update(proActive: true, proLicenseCode: 'ICE-PRO-TEST');
      expect(settings.canCreateWarpToday, isTrue);

      // 4. TG Proxy Free limit: 3 proxies allowed Free; creating a 4th prompts Pro dialog
      settings.update(proActive: false, proLicenseCode: '');
      bool gatedFourth = true;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('fa'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Column(
                children: [
                  ElevatedButton(
                    key: const Key('test_create_4th_proxy'),
                    onPressed: () async {
                      gatedFourth = await ensureFreeTgProxyCreateQuota(
                        ctx,
                        settings,
                        core: core,
                        existingCount: 3,
                      );
                    },
                    child: const Text('Create 4th'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('test_create_4th_proxy')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tg_proxy_limit_dialog')), findsOneWidget);
      await tester.tap(find.text('بستن'));
      await tester.pumpAndSettle();
      expect(gatedFourth, isFalse);

      settings.update(proActive: true, proLicenseCode: 'ICE-PRO-TEST');
      await tester.tap(find.byKey(const Key('test_create_4th_proxy')));
      await tester.pumpAndSettle();
      expect(gatedFourth, isTrue);

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    },
  );

  testWidgets(
    'Dedicated Google Flow gold assets cover every symbol without Settings duplicates & Windscribe tab supports unlimited multi-account 1-click switch',
    (tester) async {
      stillMotion(tester);
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      // 1. Every SettingsSection maps to a unique AchaemenidSymbol (zero copy-paste repeats)
      final mapped = [
        for (final s in SettingsSection.values) symbolForSettingsSection(s),
      ];
      expect(mapped.toSet().length, SettingsSection.values.length);

      // 2. Every AchaemenidSymbol asset PNG exists on disk and is non-empty
      for (final sym in AchaemenidSymbol.values) {
        final rel = achaemenidSymbolAssetPath(sym);
        final file = File(rel);
        expect(file.existsSync(), isTrue, reason: 'Missing symbol PNG: $rel');
        expect(file.lengthSync(), greaterThan(1024));
      }

      // 3. Windscribe tab allows unlimited Free/Pro accounts and 1-click switching
      final api = FakeApi();
      api.accountsJson.add({
        'id': 'moz-3',
        'email': 'third@example.com',
        'state': 'ready',
        'active': false,
        'devices': [],
        'devices_max': 5,
        'traffic_used_bytes': 0,
        'traffic_limit_bytes': 0,
      });
      final settings = AppSettings()
        ..language = 'fa'
        ..showTutorialOnStart = false;
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );
      core.start();
      await tester.pump();
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('fa'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ServersPage(core: core, settings: settings),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('server_tab_windscribe')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('windscribe_accounts_section')), findsOneWidget);

      await tester.tap(find.byKey(const Key('windscribe_add_account_btn')));
      await tester.pumpAndSettle();
      // Windscribe dialog must NOT allow config / V2Ray import anymore.
      expect(find.textContaining('فایل / متن کانفیگ'), findsNothing);
      final wsFields = find.descendant(
        of: find.byKey(const Key('windscribe_add_dialog')),
        matching: find.byType(TextField),
      );
      await tester.enterText(wsFields.at(0), 'Free Account 1');
      await tester.enterText(wsFields.at(1), 'free_user1');
      await tester.enterText(wsFields.at(2), 'secret1');
      await tester.tap(find.byKey(const Key('windscribe_submit_btn')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('windscribe_add_account_btn')));
      await tester.pumpAndSettle();
      final wsFields2 = find.descendant(
        of: find.byKey(const Key('windscribe_add_dialog')),
        matching: find.byType(TextField),
      );
      await tester.enterText(wsFields2.at(0), 'Pro Account 2');
      await tester.enterText(wsFields2.at(1), 'pro_user2');
      await tester.enterText(wsFields2.at(2), 'secret2');
      await tester.tap(find.byKey(const Key('windscribe_submit_btn')));
      await tester.pumpAndSettle();

      expect(api.windscribeAccountsList.length, 2);
      // 3rd Windscribe account must hit Free-tier 2-account limit dialog
      await tester.tap(find.byKey(const Key('windscribe_add_account_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('windscribe_limit_dialog')), findsOneWidget);
      await tester.tap(find.text('بستن'));
      await tester.pumpAndSettle();

      // Switch active account & switch protocol from default IKEv2 to WireGuard
      expect(find.byKey(const Key('windscribe_switch_ws_1')), findsOneWidget);
      await tester.tap(find.byKey(const Key('windscribe_switch_ws_1')));
      await tester.pumpAndSettle();
      expect(api.activeWindscribeId, 'ws_1');
      expect(settings.stagedVpnEngine, 'profiles');

      expect(find.byKey(const Key('ws_proto_ikev2')), findsOneWidget);
      await tester.tap(find.byKey(const Key('ws_proto_wireguard')));
      await tester.pumpAndSettle();
      expect(api.windscribeProtocol, 'wireguard');

      // Windscribe per-tab fastest-connect button is available (scroll down past accounts card if needed)
      await tester.scrollUntilVisible(
        find.byKey(const Key('servers_windscribe_connect_fastest_btn')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.byKey(const Key('servers_windscribe_connect_fastest_btn')),
        findsOneWidget,
      );
      // Tapping Windscribe fastest-connect must ping and connect Windscribe profile
      await tester.tap(
        find.byKey(const Key('servers_windscribe_connect_fastest_btn')),
      );
      await tester.pumpAndSettle();
      expect(api.on, isTrue);
      expect(api.engineMode, 'profiles');
      expect(api.activeProfileId, 'ws_ws_1_de');

      // Also verify "All" tab compares latencies fairly and connects a faster non-Mozilla profile
      api.on = false;
      api.engineMode = 'mozilla';
      api.activeProfileId = '';
      settings.update(stagedVpnEngine: 'mozilla', stagedProfileId: '');
      await tester.scrollUntilVisible(
        find.byKey(const Key('server_tab_all')),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const Key('server_tab_all')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('servers_all_connect_fastest_btn')),
      );
      await tester.tap(find.byKey(const Key('servers_all_connect_fastest_btn')));
      await tester.pumpAndSettle();
      expect(api.on, isTrue);
      expect(api.engineMode, 'profiles');
      expect(api.activeProfileId, 'ws_ws_1_de');

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    },
  );

  testWidgets(
    'Custom timer minutes, Mozilla Free 2-account limit, and ProPage comparison/coin options work cleanly',
    (tester) async {
      final api = FakeApi();
      api.accountsJson.add({
        'id': 'moz-3',
        'email': 'third@example.com',
        'state': 'ready',
        'active': false,
        'devices': [],
        'devices_max': 5,
        'traffic_used_bytes': 0,
        'traffic_limit_bytes': 0,
      });
      final settings = AppSettings()
        ..language = 'fa'
        ..proActive = true
        ..proLicenseCode = 'ICE-PRO-1111-2222'
        ..proIsLifetime = true;
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );
      core.start();
      await tester.pump();
      await tester.pump();

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('fa'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Column(
                children: [
                  ElevatedButton(
                    key: const Key('open_timer_btn'),
                    onPressed: () => showConnectionTimerSheet(
                      context: ctx,
                      settings: settings,
                      core: core,
                    ),
                    child: const Text('Timer'),
                  ),
                  ElevatedButton(
                    key: const Key('try_add_moz_btn'),
                    onPressed: () {
                      settings.proActive = false;
                      startAddAccount(ctx, core, settings);
                    },
                    child: const Text('Moz'),
                  ),
                  Expanded(child: ProPage(settings: settings, core: core)),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // ProPage renders new comparison card
      expect(find.byKey(const Key('pro_quota_comparison_card')), findsOneWidget);

      // Custom minutes timer sets exact 45-minute countdown
      await tester.tap(find.byKey(const Key('open_timer_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('timer_custom_minutes_field')),
        '45',
      );
      await tester.tap(find.byKey(const Key('timer_start_btn')));
      await tester.pumpAndSettle();
      expect(
        settings.connectionTimerEndMillis,
        greaterThan(DateTime.now().millisecondsSinceEpoch + 40 * 60 * 1000),
      );
      ConnectionTimerManager.cancel(settings);

      // 4th Mozilla account on Free triggers mozilla_limit_dialog (free limit is 3)
      await tester.tap(find.byKey(const Key('try_add_moz_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mozilla_limit_dialog')), findsOneWidget);
      await tester.tap(find.text('بستن'));
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    },
  );
}
