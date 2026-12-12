import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icedragon_vpn/app_settings.dart';
import 'package:icedragon_vpn/core/core_controller.dart';
import 'package:icedragon_vpn/core/models.dart';
import 'package:icedragon_vpn/l10n/app_localizations.dart';
import 'package:icedragon_vpn/ui/app.dart';
import 'package:icedragon_vpn/ui/feature_guide_page.dart';
import 'package:icedragon_vpn/ui/multi_engine_sections.dart';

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
    String tlsDomain = 'web.telegram.org',
  }) async {
    lastSecretType = type;
    lastSecretDomain = tlsDomain;
    lastSecret = await super.generateTgSecret(type, tlsDomain: tlsDomain);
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
    'Engine capsule strip switches Mozilla / Profiles / TG Proxy on narrow 320px phone without overflow or accounts',
    (tester) async {
      _stillMotion(tester);
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final api = _TrackingFakeApi()
        ..systemProxySupported = false
        ..hasAccounts = false
        ..on = false;
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );

      await tester.pumpWidget(VpnApp(core: core, settings: AppSettings()));
      core.start();
      await tester.pumpAndSettle();

      // Engine capsule strip fits cleanly inside 320px phone layout.
      expect(find.byKey(const Key('engine_capsule_strip')), findsOneWidget);
      expect(find.byKey(const Key('engine_pill_mozilla')), findsOneWidget);
      expect(find.byKey(const Key('engine_pill_profiles')), findsOneWidget);
      expect(find.byKey(const Key('engine_pill_tg_proxy')), findsOneWidget);

      // Tap TG Proxy pill -> switches engine without Mozilla accounts.
      await tester.tap(find.byKey(const Key('engine_pill_tg_proxy')));
      await tester.pumpAndSettle();
      expect(api.engineMode, 'tg_proxy');
      expect(find.textContaining('Obfs dd'), findsWidgets);

      // Tapping Profiles pill with no saved servers opens Import dialog.
      await tester.tap(find.byKey(const Key('engine_pill_profiles')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.enterText(
        find.byType(TextField).first,
        'vless://11111111-1111-1111-1111-111111111111@1.2.3.4:443#TestNode',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Import'));
      await tester.pumpAndSettle();
      await core.refresh();
      await tester.pumpAndSettle();

      expect(api.engineMode, 'profiles');
      await tester.dragUntilVisible(
        find.text('VLESS · Test Server'),
        find.byType(Scrollable).first,
        const Offset(0, -150),
      );
      expect(find.text('VLESS · Test Server'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    },
  );

  testWidgets(
    'Engine capsule strip & Multi-Protocol settings work cleanly on desktop 1200x900',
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

      expect(find.byKey(const Key('engine_capsule_strip')), findsOneWidget);

      // Navigate into Settings -> Telegram Proxy section.
      await tester.tap(find.text('Settings'));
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
      expect(api.lastSecretDomain, 'web.telegram.org');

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
}
