import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:icedragon_vpn/app_settings.dart';
import 'package:icedragon_vpn/core/core_api.dart';
import 'package:icedragon_vpn/core/core_controller.dart';
import 'package:icedragon_vpn/core/models.dart';
import 'package:icedragon_vpn/l10n/app_localizations.dart';
import 'package:icedragon_vpn/ui/home_scrolls_panel.dart';
import 'package:icedragon_vpn/ui/overview_page.dart';
import 'package:icedragon_vpn/ui/persian_theme_widgets.dart';
import 'package:icedragon_vpn/ui/settings_page.dart';
import 'package:icedragon_vpn/ui/widgets.dart';
import 'package:icedragon_vpn/ui/windscribe_panel.dart';

import 'widget_test.dart' show FakeApi, stillMotion;

final Uint8List _valid1x1Png = Uint8List.fromList(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
  ),
);

class _TrackingFakeApi extends FakeApi {
  int activateProfileCalls = 0;
  String lastActivatedId = '';
  bool returnEmptyDnsProbe = false;

  @override
  Future<void> activateProfile(String id, {String engineMode = ''}) async {
    activateProfileCalls++;
    lastActivatedId = id;
    await super.activateProfile(id, engineMode: engineMode);
  }

  @override
  Future<SmartDnsAutoResult> probeAutoDns({String probeDomain = ''}) async {
    if (returnEmptyDnsProbe) {
      return const SmartDnsAutoResult(
        selectedId: '',
        selectedName: '',
        protocol: '',
        endpoint: '',
        latencyMs: 0,
        lossPercent: 100,
        resolverSpecs: [],
        udpServers: [],
        fallbackIds: [],
        fallbackSpecs: [],
        ranked: [],
        healthyCount: 0,
      );
    }
    return super.probeAutoDns(probeDomain: probeDomain);
  }
}

class _Round3CaptchaFakeApi extends FakeApi {
  bool failWith400NoChallenge = false;
  List<double> lastTrailY = const [];
  int submitCount = 0;

  @override
  Future<WindscribeState> windscribeLogin({
    required String username,
    required String password,
    String twoFa = '',
    String label = '',
    String sessionAuthHash = '',
    String captchaToken = '',
    String captchaSolution = '',
    List<double> captchaTrailX = const [],
    List<double> captchaTrailY = const [],
    bool activate = true,
  }) async {
    if (captchaToken.isEmpty) {
      throw CoreApiException(
        428,
        'تایید امنیتی ویندسکرایب لازم است',
        {
          'code': 'captcha_required',
          'captcha': {
            'token': 'tok-r3',
            'background': base64Encode(_valid1x1Png),
            'slider': base64Encode(_valid1x1Png),
            'top': 40,
          },
        },
      );
    }
    submitCount++;
    lastTrailY = List<double>.from(captchaTrailY);
    if (failWith400NoChallenge) {
      failWith400NoChallenge = false;
      throw const CoreApiException(400, 'Invalid captcha solution');
    }
    return super.windscribeLogin(
      username: username,
      password: password,
      twoFa: twoFa,
      label: label,
      sessionAuthHash: sessionAuthHash,
      captchaToken: captchaToken,
      captchaSolution: captchaSolution,
      captchaTrailX: captchaTrailX,
      captchaTrailY: captchaTrailY,
      activate: activate,
    );
  }
}

ThemeData _themeWith(PersianColors p) => ThemeData(
  useMaterial3: true,
  brightness: p.isDark ? Brightness.dark : Brightness.light,
  colorScheme: ColorScheme.fromSeed(
    seedColor: p.goldAccent,
    brightness: p.isDark ? Brightness.dark : Brightness.light,
  ).copyWith(surface: p.stoneSurface),
  extensions: [p],
);

void main() {
  test('WCAG contrast helper yields >= 4.5:1 across all theme accents & statuses', () {
    final palettes = {
      'obsidian': PersianColors.obsidian,
      'sunlit': PersianColors.sunlit,
      'originalDark': PersianColors.originalDark,
      'originalLight': PersianColors.originalLight,
    };

    for (final entry in palettes.entries) {
      final name = entry.key;
      final p = entry.value;
      for (final colorEntry in {
        'goldAccent': p.goldAccent,
        'bronzeAccent': p.bronzeAccent,
        'lapisAccent': p.lapisAccent,
        'crimsonAccent': p.crimsonAccent,
        'emeraldActive': p.emeraldActive,
      }.entries) {
        final bg = colorEntry.value;
        final fg = PersianColors.contrastForeground(bg);
        final ratio = PersianColors.contrastRatio(fg, bg);
        expect(
          ratio,
          greaterThanOrEqualTo(4.5),
          reason: '$name.${colorEntry.key} ($bg) vs $fg was ${ratio.toStringAsFixed(2)}:1',
        );
      }

      // Check ensureReadable on tinted badge surfaces.
      for (final accent in [p.goldAccent, p.lapisAccent, p.emeraldActive]) {
        final chipBg = Color.alphaBlend(
          accent.withValues(alpha: p.isDark ? 0.20 : 0.15),
          p.stoneSurface,
        );
        final readable = PersianColors.ensureReadable(accent, chipBg);
        expect(
          PersianColors.contrastRatio(readable, chipBg),
          greaterThanOrEqualTo(4.5),
          reason: '$name ensureReadable failed on chipBg $chipBg',
        );
      }
    }

    // Specific mathematically verified Round 3 pairs.
    expect(
      PersianColors.contrastForeground(PersianColors.originalDark.lapisAccent),
      PersianColors.darkInk,
    );
    expect(
      PersianColors.contrastRatio(
        PersianColors.contrastForeground(PersianColors.originalDark.lapisAccent),
        PersianColors.originalDark.lapisAccent,
      ),
      greaterThan(9.0),
    );
    expect(
      PersianColors.contrastRatio(
        PersianColors.contrastForeground(PersianColors.originalDark.emeraldActive),
        PersianColors.originalDark.emeraldActive,
      ),
      greaterThan(6.9),
    );

    // Status colors used in Overview banners.
    for (final c in [StatusColors.good, StatusColors.busy, StatusColors.bad]) {
      final fg = PersianColors.contrastForeground(c);
      expect(PersianColors.contrastRatio(fg, c), greaterThanOrEqualTo(4.5));
    }

    // Scroll emblem disc inks on parchment medallion.
    for (final ink in [
      PersianColors.vpnScrollInk,
      PersianColors.dnsScrollInk,
      PersianColors.proxyScrollInk,
    ]) {
      expect(
        PersianColors.contrastRatio(ink, PersianColors.obsidian.parchmentLight),
        greaterThan(8.0),
      );
    }

    // StatusColors on tinted chip surfaces (alpha=0.12) across all 4 themes.
    for (final entry in palettes.entries) {
      final p = entry.value;
      for (final sc in [
        StatusColors.good,
        StatusColors.busy,
        StatusColors.bad,
        StatusColors.idle,
      ]) {
        final chipBg = Color.alphaBlend(
          sc.withValues(alpha: 0.12),
          p.stoneSurface,
        );
        final readable = PersianColors.ensureReadable(sc, chipBg);
        expect(
          PersianColors.contrastRatio(readable, chipBg),
          greaterThanOrEqualTo(4.5),
          reason: '${entry.key} StatusColor chip contrast failed',
        );
      }
    }

    // Gradient contrast helpers guarantee >= 4.5:1 across BOTH stops of every
    // active PowerOrb gradient in Original & Achaemenid themes.
    final orbStopSets = <String, List<Color>>{
      'origDark.on.connected': [
        Color.lerp(PersianColors.originalDark.emeraldActive, Colors.white, 0.22)!,
        PersianColors.originalDark.emeraldActive,
      ],
      'origLight.on.connected': [
        Color.lerp(PersianColors.originalLight.emeraldActive, Colors.white, 0.22)!,
        PersianColors.originalLight.emeraldActive,
      ],
      'sunlit.on': const [Color(0xFFE5F4F2), Color(0xFFD6ECE9)],
      'sunlit.active': const [Color(0xFFF8EFE0), Color(0xFFEDE0C7)],
      'obsidian.on': const [Color(0xFF17455C), Color(0xFF12304E)],
      'obsidian.active': const [Color(0xFF1D385C), Color(0xFF13294A)],
    };
    for (final e in orbStopSets.entries) {
      final fg = PersianColors.contrastForegroundForGradient(e.value);
      for (final stop in e.value) {
        expect(
          PersianColors.contrastRatio(fg, stop),
          greaterThanOrEqualTo(4.5),
          reason: '${e.key} gradient stop $stop vs $fg',
        );
      }
    }
    // Verify Achaemenid sunlit emeraldActive & obsidian idle crimsonAccent get shifted to >= 4.5:1.
    final sunlitOnFg = PersianColors.ensureReadableOnStops(
      PersianColors.sunlit.emeraldActive,
      const [Color(0xFFE5F4F2), Color(0xFFD6ECE9)],
    );
    expect(
      PersianColors.contrastRatio(sunlitOnFg, const Color(0xFFD6ECE9)),
      greaterThanOrEqualTo(4.5),
    );
    final obsidianIdleIcon = PersianColors.ensureReadableOnStops(
      PersianColors.obsidian.crimsonAccent,
      const [Color(0xFF153056), Color(0xFF0E213B)],
    );
    expect(
      PersianColors.contrastRatio(obsidianIdleIcon, const Color(0xFF0E213B)),
      greaterThanOrEqualTo(4.5),
    );
  });

  testWidgets('NEW badge in SettingsPage has >= 4.5:1 contrast across all 4 themes', (
    tester,
  ) async {
    final palettes = {
      'originalDark': PersianColors.originalDark,
      'originalLight': PersianColors.originalLight,
      'obsidian': PersianColors.obsidian,
      'sunlit': PersianColors.sunlit,
    };
    final api = FakeApi()..on = false;
    final settings = AppSettings();
    final core = CoreController(
      () async => api,
      pollInterval: const Duration(hours: 1),
    );
    core.start();
    await tester.pump();

    for (final entry in palettes.entries) {
      await tester.pumpWidget(
        MaterialApp(
          theme: _themeWith(entry.value),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SettingsPage(core: core, settings: settings),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final newTextFinder = find.text('NEW');
      expect(newTextFinder, findsWidgets, reason: '${entry.key} missing NEW badge');
      final textWidget = tester.widget<Text>(newTextFinder.first);
      final fg = textWidget.style!.color!;
      final container = tester.widget<Container>(
        find.ancestor(of: newTextFinder.first, matching: find.byType(Container)).first,
      );
      final deco = container.decoration! as BoxDecoration;
      if (deco.gradient is LinearGradient) {
        final grad = deco.gradient! as LinearGradient;
        for (final stop in grad.colors) {
          expect(
            PersianColors.contrastRatio(fg, stop),
            greaterThanOrEqualTo(4.5),
            reason: '${entry.key} NEW badge fg=$fg vs gradient stop=$stop',
          );
        }
      } else {
        expect(
          PersianColors.contrastRatio(fg, deco.color!),
          greaterThanOrEqualTo(4.5),
          reason: '${entry.key} NEW badge fg=$fg vs bg=${deco.color}',
        );
      }
    }

    await tester.pumpWidget(const SizedBox());
    core.dispose();
  });

  testWidgets('StageStateBadge and Proxy Telegram button use high-contrast foregrounds', (
    tester,
  ) async {
    for (final palette in [
      PersianColors.originalDark,
      PersianColors.originalLight,
      PersianColors.obsidian,
      PersianColors.sunlit,
    ]) {
      final api = FakeApi()..on = false;
      final settings = AppSettings()
        ..homeConnectionMode = 'proxy'
        ..stagedProxySubMode = 'telegram';
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );
      core.start();
      await tester.pump();

      await tester.pumpWidget(
        MaterialApp(
          theme: _themeWith(palette),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  const StageStateBadge(isConnected: true, isStaged: false),
                  const StageStateBadge(isConnected: false, isStaged: true),
                  HomeScrollContent(
                    tab: PersianScrollTab.proxy,
                    core: core,
                    settings: settings,
                    androidDnsOnly: false,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify ACTIVE & STAGED badge contrast.
      for (final label in ['ACTIVE', 'STAGED']) {
        final labelFinder = find.text(label).first;
        final txt = tester.widget<Text>(labelFinder);
        final box = tester.widget<Container>(
          find.ancestor(of: labelFinder, matching: find.byType(Container)).first,
        );
        final bg = (box.decoration! as BoxDecoration).color!;
        expect(
          PersianColors.contrastRatio(txt.style!.color!, bg),
          greaterThanOrEqualTo(4.5),
          reason: '$label badge contrast failed in dark=${palette.isDark} ach=${palette.isAchaemenid}',
        );
      }

      // Verify tg_open_direct_btn foreground vs background contrast (stopped).
      final btn = tester.widget<FilledButton>(
        find.byKey(const Key('tg_open_direct_btn')),
      );
      final bg = btn.style!.backgroundColor!.resolve({})!;
      final fg = btn.style!.foregroundColor!.resolve({})!;
      expect(
        PersianColors.contrastRatio(fg, bg),
        greaterThanOrEqualTo(4.5),
        reason: 'tg_open_direct_btn (stopped) contrast failed in dark=${palette.isDark} ach=${palette.isAchaemenid}',
      );

      // Re-check tg_open_direct_btn when running (uses emeraldActive background).
      api.on = true;
      api.engineMode = 'tg_proxy';
      await core.refresh();
      await tester.pumpAndSettle();
      final btnRunning = tester.widget<FilledButton>(
        find.byKey(const Key('tg_open_direct_btn')),
      );
      final runBg = btnRunning.style!.backgroundColor!.resolve({})!;
      final runFg = btnRunning.style!.foregroundColor!.resolve({})!;
      expect(
        PersianColors.contrastRatio(runFg, runBg),
        greaterThanOrEqualTo(4.5),
        reason: 'tg_open_direct_btn (running) contrast failed in dark=${palette.isDark} ach=${palette.isAchaemenid}',
      );

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    }
  });

  testWidgets('Stale stagedProfileId clears staging and reports localized FA/EN error without calling activateProfile', (
    tester,
  ) async {
    for (final lang in ['fa', 'en']) {
      final api = _TrackingFakeApi()
        ..on = false
        ..hasAccounts = false;
      final settings = AppSettings()
        ..language = lang
        ..homeConnectionMode = 'vpn'
        ..stagedVpnEngine = 'profiles'
        ..stagedProfileId = 'deleted-profile-99'
        ..stagedProfileName = 'Ghost Node'
        ..stagedProfileProtocol = 'vless';
      final core = CoreController(
        () async => api,
        pollInterval: const Duration(hours: 1),
      );
      core.start();
      await tester.pump();

      String? capturedError;
      await tester.pumpWidget(
        MaterialApp(
          locale: Locale(lang),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                key: const Key('tap_power'),
                onPressed: () => StagingOrchestrator.handleMasterPowerTap(
                  ctx,
                  core: core,
                  settings: settings,
                  androidDnsOnly: false,
                  onError: (e) => capturedError = e,
                ),
                child: const Text('Go'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('tap_power')));
      await tester.pumpAndSettle();

      expect(api.activateProfileCalls, 0);
      expect(settings.stagedProfileId, isEmpty);
      expect(settings.stagedProfileName, isEmpty);
      expect(capturedError, isNotNull);
      expect(capturedError, isNot(startsWith('Exception:')));
      if (lang == 'fa') {
        expect(capturedError, contains('سرور انتخاب‌شده'));
      } else {
        expect(capturedError, contains('no longer exists'));
      }

      // Also verify empty auto-DNS probe error is localized.
      capturedError = null;
      api.returnEmptyDnsProbe = true;
      settings.update(homeConnectionMode: 'dns', stagedDnsPresetId: 'auto');
      await tester.tap(find.byKey(const Key('tap_power')));
      await tester.pumpAndSettle();
      expect(capturedError, isNotNull);
      expect(capturedError, isNot(startsWith('Exception:')));
      if (lang == 'fa') {
        expect(capturedError, contains('DNS'));
        expect(capturedError, isNot(contains('No reachable healthy')));
      } else {
        expect(capturedError, contains('No reachable healthy'));
      }

      await tester.pumpWidget(const SizedBox());
      core.dispose();
    }
  });

  testWidgets('Windscribe CAPTCHA clears on plain HTTP 400 and measures actual slider track height', (
    tester,
  ) async {
    final settings = AppSettings()
      ..language = 'en'
      ..showTutorialOnStart = false;
    final api = _Round3CaptchaFakeApi();
    final core = CoreController(
      () async => api,
      pollInterval: const Duration(hours: 1),
    );
    core.start();
    await tester.pump();

    // Use a tall 80px slider overlay (center Y = 40px, NOT hardcoded 24px!).
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        theme: ThemeData(
          useMaterial3: true,
          sliderTheme: const SliderThemeData(
            overlayShape: RoundSliderOverlayShape(overlayRadius: 40),
          ),
        ),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: WindscribeAccountsSection(
            core: core,
            settings: settings,
            showProtocolSelector: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('windscribe_add_account_btn')));
    await tester.pumpAndSettle();

    final fields = find.descendant(
      of: find.byKey(const Key('windscribe_add_dialog')),
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.at(1), 'capuser');
    await tester.enterText(fields.at(2), 'secret');
    await tester.tap(find.byKey(const Key('windscribe_submit_btn')));
    await tester.pumpAndSettle();

    final sliderFinder = find.byKey(const Key('windscribe_captcha_slider'));
    expect(sliderFinder, findsOneWidget);
    final sliderBox = tester.getSize(sliderFinder);
    expect(sliderBox.height, greaterThanOrEqualTo(70.0));

    // Drag horizontally through the exact vertical center of the tall slider.
    await tester.drag(sliderFinder, const Offset(80, 0));
    await tester.pumpAndSettle();

    // Submit with plain HTTP 400 (no fresh captcha_required payload).
    api.failWith400NoChallenge = true;
    final capSubmit = find.byKey(const Key('windscribe_captcha_submit_btn'));
    await tester.ensureVisible(capSubmit);
    await tester.pumpAndSettle();
    await tester.tap(capSubmit);
    await tester.pumpAndSettle();

    expect(api.submitCount, 1);
    expect(api.lastTrailY, isNotEmpty);
    // Because we dragged at the exact center of the tall slider, trailY should
    // stay near cap.top (40.0), NOT shifted by (height/2 - 24.0) >= +11px!
    for (final y in api.lastTrailY) {
      expect(
        (y - 40.0).abs(),
        lessThan(2.0),
        reason: 'Expected trailY near 40.0 using measured height (${sliderBox.height}), got $y',
      );
    }

    // Stale puzzle must be cleared cleanly with a retry hint on HTTP 400.
    expect(find.byKey(const Key('windscribe_captcha_piece')), findsNothing);
    expect(find.textContaining('fresh puzzle'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    core.dispose();
  });

  testWidgets('Narrow 320x640 viewport renders Windscribe, Settings, and Overview without overflow', (
    tester,
  ) async {
    stillMotion(tester);
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final api = FakeApi()..on = false;
    api.windscribeAccountsList.add({
      'id': 'ws_1',
      'username': 'long_username_example',
      'display_name': 'Very Long Windscribe Account Name',
      'is_premium': false,
      'status': 1,
      'traffic_used': 2 * 1024 * 1024 * 1024,
      'traffic_max': 10 * 1024 * 1024 * 1024,
      'node_count': 12,
      'source': 'api',
      'active': false,
      'has_session': true,
      'ikev2_username': 'ike_user',
      'ikev2_password': 'ike_pass',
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
        theme: _themeWith(PersianColors.originalDark),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: WindscribeAccountsSection(
              core: core,
              settings: settings,
              showProtocolSelector: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fa'),
        theme: _themeWith(PersianColors.originalDark),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: OverviewPage(core: core, settings: settings, phone: true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fa'),
        theme: _themeWith(PersianColors.originalDark),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SettingsPage(core: core, settings: settings),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    core.dispose();
  });

  testWidgets('handleMasterPowerTap shows SnackBar fallback on stale profile and respects profiles engine when Mozilla account exists', (
    tester,
  ) async {
    // 1. Stale profile with NO onError callback must surface localized SnackBar.
    final api1 = _TrackingFakeApi()
      ..on = false
      ..hasAccounts = false;
    final settings1 = AppSettings()
      ..language = 'fa'
      ..homeConnectionMode = 'vpn'
      ..homeDnsEnabled = false
      ..stagedVpnEngine = 'profiles'
      ..stagedProfileId = 'missing-1';
    final core1 = CoreController(
      () async => api1,
      pollInterval: const Duration(hours: 1),
    );
    core1.start();
    await tester.pump();

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fa'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              key: const Key('tap_stale_snackbar'),
              onPressed: () => StagingOrchestrator.handleMasterPowerTap(
                ctx,
                core: core1,
                settings: settings1,
                androidDnsOnly: false,
              ),
              child: const Text('Go'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tap_stale_snackbar')));
    await tester.pumpAndSettle();

    expect(api1.activateProfileCalls, 0);
    expect(settings1.stagedProfileId, isEmpty);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.textContaining('سرور انتخاب‌شده'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    core1.dispose();

    // 2. stagedVpnEngine='profiles' with empty stagedProfileId AND hasAccounts=true
    // must pick the first profile instead of silently switching to Mozilla.
    final api2 = _TrackingFakeApi()
      ..on = false
      ..hasAccounts = true;
    api2.storedProfiles.add({
      'id': 'prof-warp-1',
      'name': 'WARP Primary',
      'protocol': 'wireguard',
      'server': '162.159.192.1',
      'port': 2408,
      'source': 'warp',
    });
    final settings2 = AppSettings()
      ..language = 'en'
      ..homeConnectionMode = 'vpn'
      ..stagedVpnEngine = 'profiles'
      ..stagedProfileId = '';
    final core2 = CoreController(
      () async => api2,
      pollInterval: const Duration(hours: 1),
    );
    core2.start();
    await tester.pump();

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              key: const Key('tap_profiles_fallback'),
              onPressed: () => StagingOrchestrator.handleMasterPowerTap(
                ctx,
                core: core2,
                settings: settings2,
                androidDnsOnly: false,
              ),
              child: const Text('Go'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tap_profiles_fallback')));
    await tester.pumpAndSettle();

    expect(api2.activateProfileCalls, 1);
    expect(api2.lastActivatedId, 'prof-warp-1');

    await tester.pumpWidget(const SizedBox());
    core2.dispose();
  });

  testWidgets('PhaseLook.of localizes no_profile hint in Persian', (
    tester,
  ) async {
    late AppLocalizations faL;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fa'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (ctx) {
            faL = AppLocalizations.of(ctx);
            return const SizedBox();
          },
        ),
      ),
    );
    final status = CoreStatus.fromJson({
      'proxy_on': false,
      'state': {'phase': 'waiting', 'code': 'no_profile', 'message': ''},
      'accounts': const {'total': 0, 'usable': 0},
    });
    final look = PhaseLook.of(faL, status);
    expect(look.hint, contains('تنظیمات'));
    expect(look.hint, isNot(contains('Add a V2Ray')));
  });
}
