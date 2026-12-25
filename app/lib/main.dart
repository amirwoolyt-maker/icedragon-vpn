import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_settings.dart';
import 'core/android_core.dart';
import 'core/core_api.dart';
import 'core/core_controller.dart';
import 'core/license_service.dart';
import 'core/telemetry_service.dart';
import 'core/updates.dart';
import 'core/core_process.dart';
import 'core/ports.dart';
import 'core/tun_service.dart';
import 'desktop/desktop_integration.dart';
import 'mobile/connection_timer.dart';
import 'ui/app.dart';

/// The desktop app starts the core as its child process (`-app`) and stops
/// it on quit. Arguments: `--data-dir=<path>` (default: see
/// [CoreLocator.dataDir]) and `--core=<path>` (default:
/// [CoreProcess.executableFrom], `core\icedragon-vpn-core.exe` beside the app).
Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid) return runAndroid();
  final dataDir = CoreLocator.dataDir(args);
  final settings = await AppSettings.load(dataDir);
  unawaited(LicenseService.syncStatus(settings));
  final process = CoreProcess(
    executable: CoreProcess.executableFrom(args),
    dataDir: dataDir,
  );
  final core = CoreController(
    process.connect,
    moveStoppedCore: (port) async {
      final listen = await CoreLocator.dashboardListen(dataDir);
      await CoreLocator.setDashboardListen(dataDir, withPort(listen, port));
      process.retryNow();
    },
    retryStoppedCore: () async => process.retryNow(),
    // The TUN mode's service, beside the core.
    tunService: Platform.isWindows || Platform.isLinux || Platform.isMacOS
        ? TunService.besideCore(process.executable)
        : null,
  )..start();
  // Back in front: the core tries again at once, not after a wait.
  AppLifecycleListener(
    onResume: core.retryNow,
    onShow: () => core.onScreen = true,
    onHide: () => core.onScreen = false,
  );
  final navigatorKey = GlobalKey<NavigatorState>();
  // Before the desktop's: a version installed at the start goes first.
  Updates.start(core, settings, args: args);
  ConnectionTimerManager.schedule(settings, core);
  TelemetryService.start(settings, core);
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    DesktopIntegration(
      core: core,
      settings: settings,
      process: process,
      navigatorKey: navigatorKey,
      // --hidden: a new version that its update started in the tray.
      startHidden: args.contains('--autostart') || args.contains('--hidden'),
      autostarted: args.contains('--autostart'),
      manageAutostart: !args.any((a) => a.startsWith('--data-dir=')),
    ).start();
  }
  final initialImport = _readInitialImportArg(args);
  runApp(
    VpnApp(
      core: core,
      settings: settings,
      navigatorKey: navigatorKey,
      initialImportText: initialImport,
    ),
  );
}

String? _readInitialImportArg(List<String> args) {
  for (final raw in args) {
    final arg = raw.trim();
    if (arg.isEmpty || arg.startsWith('-')) continue;
    final lower = arg.toLowerCase();
    if (!lower.endsWith('.ovpn') &&
        !lower.endsWith('.conf') &&
        !lower.endsWith('.ini') &&
        !lower.endsWith('.json') &&
        !lower.endsWith('.txt')) {
      continue;
    }
    try {
      final f = File(arg);
      if (!f.existsSync() || f.lengthSync() > 2 * 1024 * 1024) continue;
      final content = f.readAsStringSync().replaceFirst('\uFEFF', '').trim();
      if (content.isNotEmpty) return content;
    } catch (_) {}
  }
  return null;
}

/// Android: the core runs in this app's process, in a foreground service
/// that keeps the proxy up while the UI is closed.
Future<void> runAndroid() async {
  WidgetsFlutterBinding.ensureInitialized();
  AndroidCore.listenForHomeRequests();
  // Edge to edge: the home page's hero colors the status bar.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Color(0xFF161412),
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarContrastEnforced: false,
    ),
  );
  final dataDir = await AndroidCore.dataDir();
  final hasSettings =
      File('$dataDir${Platform.pathSeparator}app-settings.json').existsSync();
  final settings = await AppSettings.load(dataDir);
  final lastKnownMillis = DateTime.tryParse(settings.lastKnownServerTime)?.millisecondsSinceEpoch ?? 0;
  await AndroidCore.setProActive(
    settings.proActive,
    expiresAt: settings.proExpiresAt,
    isLifetime: settings.proIsLifetime,
    lastKnownServerTimeMillis: lastKnownMillis,
  );
  settings.addListener(() {
    final curLastKnown = DateTime.tryParse(settings.lastKnownServerTime)?.millisecondsSinceEpoch ?? 0;
    AndroidCore.setProActive(
      settings.proActive,
      expiresAt: settings.proExpiresAt,
      isLifetime: settings.proIsLifetime,
      lastKnownServerTimeMillis: curLastKnown,
    );
  });
  unawaited(LicenseService.syncStatus(settings));
  if (!hasSettings) {
    settings.themeMode = ThemeMode.dark;
  }
  await AndroidCore.loadMode();
  await AndroidCore.prepareFirstRunRouting(
    settings,
    systemCountry:
        WidgetsBinding.instance.platformDispatcher.locale.countryCode,
  );
  final androidCore = AndroidCore(dataDir);
  final core = CoreController(
    androidCore.connect,
    moveStoppedCore: (port) async {
      final listen = await CoreLocator.dashboardListen(dataDir);
      await CoreLocator.setDashboardListen(dataDir, withPort(listen, port));
      androidCore.resetStart();
    },
    retryStoppedCore: () async => androidCore.resetStart(),
    turnOn: AndroidCore.setOn,
  )..start();
  AppLifecycleListener(
    onResume: core.retryNow,
    onShow: () => core.onScreen = true,
    onHide: () => core.onScreen = false,
  );
  Updates.start(core, settings);
  ConnectionTimerManager.schedule(settings, core);
  TelemetryService.start(settings, core);
  final initialImport = await AndroidCore.pendingImportConfig();
  runApp(
    VpnApp(
      core: core,
      settings: settings,
      initialImportText: initialImport,
    ),
  );
}
