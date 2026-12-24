import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:icedragon_vpn/app_settings.dart';
import 'package:icedragon_vpn/core/core_api.dart';
import 'package:icedragon_vpn/core/core_controller.dart';
import 'package:icedragon_vpn/core/models.dart';
import 'package:icedragon_vpn/l10n/app_localizations.dart';
import 'package:icedragon_vpn/ui/browser_signin.dart';
import 'package:icedragon_vpn/ui/windscribe_panel.dart';

import 'widget_test.dart' show FakeApi;

// Valid 1x1 transparent PNG bytes accepted by Image.memory on all platforms.
final Uint8List _valid1x1Png = Uint8List.fromList(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
  ),
);

// Synthetic PNG bytes with customizable IHDR width/height for testing readWindscribePngSize.
Uint8List _fakePngWithHeaderSize(int width, int height) {
  final b = Uint8List.fromList(_valid1x1Png);
  final bd = ByteData.sublistView(b);
  bd.setUint32(16, width, Endian.big);
  bd.setUint32(20, height, Endian.big);
  return b;
}

class _CaptchaFakeApi extends FakeApi {
  int captchaSubmitCalls = 0;
  bool failNextCaptchaSubmit = false;
  List<double> lastTrailX = const [];
  List<double> lastTrailY = const [];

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
        'تایید امنیتی ویندسکرایب لازم است: قطعه پازل را روی تصویر بکشید',
        {
          'code': 'captcha_required',
          'captcha': {
            'token': 'tok-123',
            'background': base64Encode(_valid1x1Png),
            'slider': base64Encode(_valid1x1Png),
            'top': 40,
          },
        },
      );
    }
    captchaSubmitCalls++;
    lastTrailX = List<double>.from(captchaTrailX);
    lastTrailY = List<double>.from(captchaTrailY);
    if (failNextCaptchaSubmit) {
      failNextCaptchaSubmit = false;
      throw const CoreApiException(502, 'Temporary network glitch');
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

void main() {
  test('readWindscribePngSize parses PNG IHDR and falls back on non-PNG', () {
    final png = _fakePngWithHeaderSize(320, 160);
    expect(
      readWindscribePngSize(png, const Size(274, 150)),
      const Size(320, 160),
    );
    expect(
      readWindscribePngSize(Uint8List.fromList([1, 2, 3]), const Size(274, 150)),
      const Size(274, 150),
    );
  });

  testWidgets('Windscribe official ports, probe button, and RTL-safe captcha', (
    tester,
  ) async {
    final settings = AppSettings()
      ..language = 'fa'
      ..showTutorialOnStart = false;
    final api = _CaptchaFakeApi();
    api.windscribeAccountsList.add({
      'id': 'ws_1',
      'username': 'freeuser',
      'display_name': 'Free One',
      'is_premium': false,
      'status': 1,
      'traffic_used': 0,
      'traffic_max': 10 * 1024 * 1024 * 1024,
      'node_count': 1,
      'source': 'api',
      'active': true,
      'has_session': true,
    });
    api.activeWindscribeId = 'ws_1';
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

    // Check official WireGuard ports include 123 & 65142.
    await tester.tap(find.byKey(const Key('ws_proto_wireguard')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ws_port_123')), findsOneWidget);
    expect(find.byKey(const Key('ws_port_65142')), findsOneWidget);

    // Check official OpenVPN UDP includes 54783.
    await tester.tap(find.byKey(const Key('ws_proto_openvpn_udp')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ws_port_54783')), findsOneWidget);

    // Check official OpenVPN TCP includes 22, 587, 3306 & 8080.
    await tester.tap(find.byKey(const Key('ws_proto_openvpn_tcp')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ws_port_22')), findsOneWidget);
    expect(find.byKey(const Key('ws_port_587')), findsOneWidget);
    expect(find.byKey(const Key('ws_port_3306')), findsOneWidget);
    expect(find.byKey(const Key('ws_port_8080')), findsOneWidget);

    // Check official Stealth includes 8443 & 3306, and WStunnel uses 443.
    await tester.tap(find.byKey(const Key('ws_proto_stealth')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ws_port_8443')), findsOneWidget);
    expect(find.byKey(const Key('ws_port_3306')), findsOneWidget);

    await tester.tap(find.byKey(const Key('ws_proto_wstunnel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ws_port_443')), findsOneWidget);
    expect(find.byKey(const Key('ws_port_8443')), findsNothing);

    // Tap "Find Best Protocol & Port" and apply ranked chip.
    await tester.tap(find.byKey(const Key('ws_probe_protocols_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ws_probe_chip_ikev2_500')), findsOneWidget);
    await tester.tap(find.byKey(const Key('ws_probe_chip_ikev2_500')));
    await tester.pumpAndSettle();
    expect(api.windscribeProtocol, 'ikev2');
    expect(api.windscribePort, 500);

    // Verify CAPTCHA renders inside LTR Directionality with calm notice even in Persian locale.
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

    final ltrFinder = find.byKey(const Key('windscribe_captcha_ltr'));
    expect(ltrFinder, findsOneWidget);
    expect(tester.widget<Directionality>(ltrFinder).textDirection, TextDirection.ltr);
    expect(find.byKey(const Key('windscribe_captcha_notice')), findsOneWidget);
    expect(find.byKey(const Key('windscribe_captcha_piece')), findsOneWidget);
    expect(
      find.byKey(const Key('windscribe_web_login_btn')),
      browserSignInSupported ? findsOneWidget : findsNothing,
    );
    expect(find.byKey(const Key('windscribe_captcha_submit_btn')), findsOneWidget);

    // Dragging the slider must NOT auto-submit on release.
    final slider = find.byKey(const Key('windscribe_captcha_slider'));
    await tester.drag(slider, const Offset(80, 6));
    await tester.pumpAndSettle();
    expect(api.captchaSubmitCalls, 0);
    expect(find.byKey(const Key('windscribe_captcha_piece')), findsOneWidget);

    // Transient error must preserve _captcha so the user can retry without losing the puzzle.
    api.failNextCaptchaSubmit = true;
    final capSubmit = find.byKey(const Key('windscribe_captcha_submit_btn'));
    await tester.ensureVisible(capSubmit);
    await tester.pumpAndSettle();
    await tester.tap(capSubmit);
    await tester.pumpAndSettle();
    expect(api.captchaSubmitCalls, 1);
    expect(find.byKey(const Key('windscribe_captcha_piece')), findsOneWidget);
    expect(api.lastTrailX, isNotEmpty);
    expect(api.lastTrailY, isNotEmpty);

    // Explicit submit completes login cleanly.
    await tester.ensureVisible(capSubmit);
    await tester.pumpAndSettle();
    await tester.tap(capSubmit);
    await tester.pumpAndSettle();
    expect(api.captchaSubmitCalls, 2);
    expect(find.byKey(const Key('windscribe_add_dialog')), findsNothing);

    await tester.pumpWidget(const SizedBox());
    core.dispose();
  });
}
