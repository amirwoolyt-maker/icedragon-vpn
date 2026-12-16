import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icedragon_vpn/app_settings.dart';
import 'package:icedragon_vpn/core/core_controller.dart';
import 'package:icedragon_vpn/core/models.dart';
import 'package:icedragon_vpn/l10n/app_localizations.dart';
import 'package:icedragon_vpn/mobile/connection_doctor.dart';
import 'package:icedragon_vpn/ui/app.dart';
import 'package:icedragon_vpn/ui/feature_guide_page.dart';
import 'package:icedragon_vpn/ui/multi_engine_sections.dart';
import 'package:icedragon_vpn/ui/qr_code.dart';
import 'package:icedragon_vpn/ui/servers_page.dart';
import 'package:icedragon_vpn/ui/welcome_page.dart';
import 'package:icedragon_vpn/ui/widgets.dart';

import 'widget_test.dart' show FakeApi;

void _stillMotion(WidgetTester tester) {
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
}

class _TrackingFakeApi extends FakeApi {
  String lastSecretType = '';
  String lastSecretDomain = '';
  bool lastAutoPilotApply = false;
  List<Map<String, Object?>> portConflicts = [
    {
      'port': 1443,
      'host': '127.0.0.1',
      'label': 'MTProto Proxy',
      'occupied': false,
      'protocol': 'tcp',
    },
    {
      'port': 10808,
      'host': '127.0.0.1',
      'label': 'Telegram SOCKS5',
      'occupied': true,
      'protocol': 'tcp',
    },
  ];
  String lastSecret = 'dd00000000000000000000000000000000';

  @override
  Future<TgProxyStatusView> tgProxyStatus() async =>
      TgProxyStatusView.fromJson({
        'config': {
          'enabled': engineMode == 'tg_proxy',
          'listen': '127.0.0.1:1443',
          'socks_listen': '127.0.0.1:10808',
          'secret': lastSecret,
          'media_rescue': true,
          'allow_port80_fallback': true,
          'use_tls_split': true,
        },
        'stats': {
          'running': engineMode == 'tg_proxy' && on,
          'listen_addr': '127.0.0.1:1443',
          'socks_listen_addr': '127.0.0.1:10808',
          'media_rescue': true,
          'mtproto_link':
              'tg://proxy?server=127.0.0.1&port=1443&secret=$lastSecret',
          'socks_link': 'tg://socks?server=127.0.0.1&port=10808',
        },
        'port_conflicts': portConflicts,
      });

  @override
  Future<String> generateTgSecret(
    String type, {
    String tlsDomain = '',
    String deleteSecret = '',
  }) async {
    lastSecretType = type;
    lastSecretDomain = tlsDomain;
    lastSecret = await super.generateTgSecret(
      type,
      tlsDomain: tlsDomain,
      deleteSecret: deleteSecret,
    );
    return lastSecret;
  }

  @override
  Future<AutoPilotReport> runAutoPilot({bool apply = false}) async {
    lastAutoPilotApply = apply;
    return super.runAutoPilot(apply: apply);
  }
}

Widget _wrapSettingsPanel({
  required Widget child,
  Locale locale = const Locale('en'),
}) => MaterialApp(
  locale: locale,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  testWidgets(
    'Unified Home switch (VPN / TG Proxy / DNS) & 3 themes render cleanly on 320px phone without accounts',
    (tester) async {
      _stillMotion(tester);
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final api = _TrackingFakeApi()
        ..systemProxySupported = false
        ..hasAccounts = false
        ..on = false;
      final settings = AppSettings()..themeStyle = AppThemeStyle.aurora;
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );

      await tester.pumpWidget(VpnApp(core: core, settings: settings));
      core.start();
      await tester.pumpAndSettle();

      // Three ancient parchment scrolls fit cleanly inside 320px phone layout.
      expect(find.byKey(const Key('persian_scroll_nav')), findsOneWidget);
      expect(find.byKey(const Key('scroll_tab_vpn')), findsOneWidget);
      expect(find.byKey(const Key('scroll_tab_dns')), findsOneWidget);
      expect(find.byKey(const Key('scroll_tab_proxy')), findsOneWidget);

      // Tap Proxy scroll -> stages Proxy scroll cleanly without auto-connecting.
      await tester.tap(find.byKey(const Key('scroll_tab_proxy')));
      await tester.pumpAndSettle();
      expect(settings.homeConnectionMode, 'proxy');
      expect(find.byKey(const Key('proxy_submode_telegram')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('proxy_submode_telegram')));
      await tester.tap(find.byKey(const Key('proxy_submode_telegram')));
      await tester.pumpAndSettle();
      expect(settings.stagedProxySubMode, 'telegram');
      expect(api.engineMode, isNot('tg_proxy'));

      // Switch back via VPN scroll -> stages VPN scroll cleanly without cluttering Home.
      await tester.tap(find.byKey(const Key('scroll_tab_vpn')));
      await tester.pumpAndSettle();
      expect(settings.homeConnectionMode, 'vpn');
      expect(find.byKey(const Key('vpn_cat_all')), findsNothing);

      // Switch through all 3 Themes without visual exceptions.
      for (final style in AppThemeStyle.values) {
        settings.update(
          themeStyle: style,
          themeMode: style == AppThemeStyle.light
              ? ThemeMode.light
              : ThemeMode.dark,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    },
  );

  testWidgets(
    'Unified 4-tab ServersPage (All / Mozilla / WARP / V2Ray & Subs) renders flags & manages subscriptions cleanly',
    (tester) async {
      _stillMotion(tester);
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final api = _TrackingFakeApi()
        ..storedProfiles.addAll([
          {
            'id': 'warp-1',
            'name': 'Cloudflare WARP',
            'protocol': 'warp',
            'server': '162.159.192.1',
            'port': 2408,
            'latency_ms': 44,
          },
          {
            'id': 'vless-de',
            'name': '🇩🇪 Frankfurt Rapid',
            'protocol': 'vless',
            'server': '198.51.100.8',
            'port': 443,
            'country_code': 'DE',
            'country_name': 'Germany',
            'latency_ms': 52,
            'source': 'sub-1',
          },
        ]);
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );
      final settings = AppSettings();
      core.start();
      await tester.pump(const Duration(milliseconds: 50));

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: ServersPage(core: core, settings: settings)),
        ),
      );
      await tester.pumpAndSettle();

      // All 4 category tabs visible on default screen.
      expect(find.byKey(const Key('server_tab_all')), findsOneWidget);
      expect(find.byKey(const Key('server_tab_mozilla')), findsOneWidget);
      expect(find.byKey(const Key('server_tab_warp')), findsOneWidget);
      expect(find.byKey(const Key('server_tab_v2ray')), findsOneWidget);

      // All tab shows both WARP & VLESS nodes + CountryFlag!
      expect(find.text('Cloudflare WARP'), findsOneWidget);
      expect(find.text('🇩🇪 Frankfurt Rapid'), findsOneWidget);
      expect(find.byType(CountryFlag), findsWidgets);

      // Tap WARP tab -> shows dedicated WARP generator card.
      await tester.tap(find.byKey(const Key('server_tab_warp')));
      await tester.pumpAndSettle();
      expect(find.text('Create Free Cloudflare WARP'), findsOneWidget);

      // Tap V2Ray & VPNs tab -> shows node & Ping All.
      await tester.tap(find.byKey(const Key('server_tab_v2ray')));
      await tester.pumpAndSettle();
      expect(find.text('🇩🇪 Frankfurt Rapid'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    },
  );

  testWidgets(
    'WelcomePage provides Mirrly-style 4-step Onboarding Tour alongside Language/Region setup',
    (tester) async {
      _stillMotion(tester);
      final api = _TrackingFakeApi();
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );
      final settings = AppSettings()
        ..firstRun = true
        ..language = 'en';

      await tester.pumpWidget(VpnApp(core: core, settings: settings));
      core.start();
      await tester.pumpAndSettle();

      expect(find.byType(WelcomePage), findsOneWidget);
      expect(find.text('Welcome'), findsOneWidget);
      await tester.ensureVisible(find.text('Tour Guide'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tour Guide'));
      await tester.pumpAndSettle();
      expect(find.textContaining('One Big Button to Connect Everything'), findsOneWidget);

      await tester.ensureVisible(find.text('Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Pick Any Country or VPN Service'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    },
  );

  testWidgets(
    'Unified desktop home 1200x900 & Multi-Protocol settings work cleanly',
    (tester) async {
      _stillMotion(tester);
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final api = _TrackingFakeApi();
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );
      await tester.pumpWidget(VpnApp(core: core, settings: AppSettings()));
      core.start();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('persian_scroll_nav')), findsOneWidget);

      // Navigate into Settings -> Telegram Proxy section.
      await tester.tap(find.byKey(const Key('util_settings_btn')));
      await tester.pumpAndSettle();
      final tgTile = find.text('Telegram Proxy');
      await tester.dragUntilVisible(
        tgTile,
        find.byType(ListView).first,
        const Offset(0, -150),
      );
      await tester.pumpAndSettle();
      await tester.tap(tgTile);
      await tester.pumpAndSettle();
      expect(find.text('Enable Built-in Telegram Proxy'), findsOneWidget);
      expect(find.text('Ports, Worker Uplink & Conflict Check'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    },
  );

  testWidgets(
    'TelegramProxySettingsPanel toggles settings, generates secrets & shows port conflicts on 340px width',
    (tester) async {
      _stillMotion(tester);
      tester.view.physicalSize = const Size(340, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final api = _TrackingFakeApi();
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );
      core.start();
      await core.refresh();
      final config = <String, Object?>{
        'engine_mode': 'mozilla',
        'telegram_proxy': <String, Object?>{
          'enabled': true,
          'listen': '127.0.0.1:1443',
          'socks_listen': '127.0.0.1:10808',
          'secret': 'dd00000000000000000000000000000000',
          'media_rescue': true,
          'allow_port80_fallback': true,
          'use_tls_split': true,
        },
      };
      final savedWrites = <Map<List<String>, Object?>>[];

      await tester.pumpWidget(
        _wrapSettingsPanel(
          child: TelegramProxySettingsPanel(
            core: core,
            config: config,
            onSaveConfig: (patch) async {
              savedWrites.add(patch);
              return true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Port conflicts rendered cleanly.
      final conflictTile = find.text('MTProto Proxy (127.0.0.1:1443)');
      await tester.ensureVisible(conflictTile);
      await tester.pumpAndSettle();
      expect(conflictTile, findsOneWidget);
      expect(find.text('Occupied (tcp)'), findsOneWidget);

      // Toggle Proxy-Only mode.
      final proxyOnlyTile = find.text('Proxy-Only Mode (No System VPN)');
      await tester.ensureVisible(proxyOnlyTile);
      await tester.pumpAndSettle();
      await tester.tap(proxyOnlyTile);
      await tester.pumpAndSettle();
      expect(
        savedWrites.any((w) => w.values.contains('tg_proxy')),
        isTrue,
      );

      // Generate FakeTLS ee secret.
      final genEe = find.text('Gen ee');
      await tester.ensureVisible(genEe);
      await tester.pumpAndSettle();
      await tester.tap(genEe);
      await tester.pumpAndSettle();
      expect(api.lastSecretType, 'ee');
      expect(api.lastSecretDomain, 'cloudflare.com');

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    },
  );

  testWidgets(
    'ProtocolsSettingsPanel registers WARP, imports config, pings & deletes profiles',
    (tester) async {
      _stillMotion(tester);
      tester.view.physicalSize = const Size(380, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final api = _TrackingFakeApi();
      api.storedProfiles.add({
        'id': 'awg-1',
        'name': 'AWG Sample',
        'protocol': 'wireguard',
        'server': '198.51.100.1',
        'port': 51820,
        'latency_ms': 0,
        'capability_note': 'Standard WireGuard used; AmneziaWG junk packets omitted',
      });
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );
      core.start();
      await core.refresh();

      await tester.pumpWidget(
        _wrapSettingsPanel(
          child: ProtocolsSettingsPanel(
            core: core,
            config: const {'engine_mode': 'profiles'},
            onSaveConfig: (_) async => true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('AWG Sample'), findsOneWidget);
      expect(
        find.text('Standard WireGuard used; AmneziaWG junk packets omitted'),
        findsOneWidget,
      );

      // Register free WARP profile.
      await tester.tap(find.text('Create WARP'));
      await tester.pumpAndSettle();
      expect(find.text('Cloudflare WARP'), findsOneWidget);

      // Ping & Auto-Select fastest.
      await tester.tap(find.text('Ping & Select Fastest'));
      await tester.pumpAndSettle();
      expect(find.textContaining('30ms'), findsOneWidget);

      // Delete first profile.
      await tester.tap(find.byTooltip('Delete').first);
      await tester.pumpAndSettle();
      expect(find.text('AWG Sample'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    },
  );

  testWidgets(
    'AutoPilotSmartDnsPanel calibrates probes and applies SmartDNS presets',
    (tester) async {
      _stillMotion(tester);
      tester.view.physicalSize = const Size(360, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final api = _TrackingFakeApi();
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );
      core.start();
      await core.refresh();

      await tester.pumpWidget(
        _wrapSettingsPanel(
          child: AutoPilotSmartDnsPanel(
            core: core,
            config: const {'autopilot_enabled': false},
            onSaveConfig: (_) async => true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Run Auto-Pilot calibration -> renders probe details + Apply button.
      await tester.tap(find.text('Run Auto-Pilot'));
      await tester.pumpAndSettle();
      expect(
        find.text('SNI censorship detected — HelloSplit recommended'),
        findsOneWidget,
      );
      expect(find.text('TLS 443 HelloSplit SNI'), findsOneWidget);

      // Apply recommended settings.
      await tester.tap(find.text('Apply Recommended'));
      await tester.pumpAndSettle();
      expect(api.lastAutoPilotApply, isTrue);

      // Apply SmartDNS Comss AI unlock preset.
      final aiTile = find.text('SmartDNS AI Unlock');
      await tester.ensureVisible(aiTile);
      await tester.pumpAndSettle();
      await tester.tap(aiTile);
      await tester.pumpAndSettle();
      expect(api.smartDnsPreset, 'comss_ai');

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    },
  );

  testWidgets(
    'FeatureGuidePage renders overview & honest limitations in Persian & English on narrow 320px screen',
    (tester) async {
      _stillMotion(tester);
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          locale: Locale('fa'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: FeatureGuidePage()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('راهنمای کامل قابلیت‌ها و وضعیت'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.textContaining('NPV Tunnel'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('NPV Tunnel'), findsWidgets);

      await tester.pumpWidget(
        const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: FeatureGuidePage(key: ValueKey('guide_en'))),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Features & Status Guide'), findsOneWidget);
    },
  );

  testWidgets(
    'QR Code encoder, share dialog & Cloudflare MASQUE UI work cleanly',
    (tester) async {
      _stillMotion(tester);
      tester.view.physicalSize = const Size(420, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      // 1. Pure-Dart QR encoder validates finder pattern & version auto-sizing.
      final qrShort = QrMatrix.tryEncode(
        'tg://proxy?server=127.0.0.1&port=1443&secret=ee1234',
      );
      expect(qrShort, isNotNull);
      expect(qrShort!.size, greaterThanOrEqualTo(25));
      // Top-left 7x7 finder outer border must be dark and inner separator light.
      for (var i = 0; i < 7; i++) {
        expect(qrShort.modules[0][i], isTrue);
        expect(qrShort.modules[6][i], isTrue);
        expect(qrShort.modules[7][i], isFalse);
      }
      final qrLong = QrMatrix.tryEncode(
        'vless://11111111-1111-1111-1111-111111111111@vless.example.com:443?type=ws&security=reality&sni=google.com&fp=chrome&pbk=abc123&sid=deadbeef&path=%2Fws&flow=xtls-rprx-vision#Iran',
      );
      expect(qrLong, isNotNull);
      expect(qrLong!.size, greaterThan(qrShort.size));

      // 2. ServersPage WARP tab registers Cloudflare MASQUE (HTTP/3) and shows QR share.
      final api = _TrackingFakeApi();
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );
      final settings = AppSettings();
      core.start();
      await tester.pump(const Duration(milliseconds: 50));

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: ServersPage(core: core, settings: settings)),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('server_tab_warp')));
      await tester.pumpAndSettle();

      expect(find.text('Create WARP MASQUE (HTTP/3)'), findsOneWidget);
      await tester.tap(find.text('Create WARP MASQUE (HTTP/3)'));
      await tester.pumpAndSettle();

      expect(find.text('Cloudflare WARP MASQUE (HTTP/3)'), findsOneWidget);
      expect(find.byIcon(Icons.qr_code_2_rounded), findsWidgets);

      // Wait for the creation SnackBar to dismiss, then ensure QR button is visible and tap it.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      final qrBtn = find.byIcon(Icons.qr_code_2_rounded).first;
      await tester.ensureVisible(qrBtn);
      await tester.pumpAndSettle();
      await tester.tap(qrBtn);
      await tester.pumpAndSettle();
      expect(find.byType(QrCodeView), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    },
  );

  testWidgets(
    'Profile engine failureText omits Mozilla wording and ConnectionDoctor auto-fixes WARP/V2Ray without Mozilla accounts',
    (tester) async {
      _stillMotion(tester);
      final api = _TrackingFakeApi()
        ..hasAccounts = false
        ..engineMode = 'profiles'
        ..storedProfiles.add({
          'id': 'warp-fix',
          'name': 'Cloudflare WARP',
          'protocol': 'warp',
          'server': '162.159.192.9',
          'port': 500,
          'latency_ms': 42,
        })
        ..activeProfileId = 'warp-fix'
        ..online = true;

      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );
      core.start();
      await tester.pump(const Duration(milliseconds: 50));

      late AppLocalizations lFa;
      late AppLocalizations lEn;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('fa'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (ctx) {
              lFa = AppLocalizations.of(ctx);
              return const SizedBox();
            },
          ),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                lEn = AppLocalizations.of(ctx);
                return FilledButton(
                  onPressed: () => showConnectionDoctorSheet(
                    ctx,
                    core,
                    autoStart: true,
                  ),
                  child: const Text('Open Doctor'),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final faMsg = failureCodeText(
        lFa,
        Failure.unreachable,
        isProfileEngine: true,
        profileName: 'Cloudflare WARP',
        isFa: true,
      );
      final enMsg = failureCodeText(
        lEn,
        Failure.unreachable,
        isProfileEngine: true,
        profileName: 'Free-free1-T',
        isFa: false,
      );
      expect(faMsg.toLowerCase(), isNot(contains('mozilla')));
      expect(faMsg, contains('Cloudflare WARP'));
      expect(enMsg.toLowerCase(), isNot(contains('mozilla')));
      expect(enMsg, contains('Free-free1-T'));

      await tester.tap(find.text('Open Doctor'));
      await tester.pumpAndSettle();

      expect(find.textContaining('2408 / 500 / 4500 / 1701'), findsOneWidget);
      expect(find.textContaining('Please add at least one Mozilla'), findsNothing);
      expect(find.textContaining('Working profile found and saved: Cloudflare WARP'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    },
  );
}
