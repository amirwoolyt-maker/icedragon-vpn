import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../app_settings.dart';
import 'core_api.dart';

/// An app installed on the phone.
@immutable
class InstalledApp {
  const InstalledApp(this.package, this.label, {this.launcher = true});

  final String package;
  final String label;

  /// It has a launcher icon; the others are mostly the system's.
  final bool launcher;
}

/// Which apps use the VPN (CoreService.kt), in v2rayN's words: bypass the
/// selected apps ([bypass]), or proxy only the selected apps ([only]).
class AppRouting {
  AppRouting({
    required this.onlyChosen,
    required this.bypass,
    required this.only,
    required this.suggested,
    Set<String>? declined,
  }) : declined = declined ?? {};

  /// Proxy selected apps; otherwise bypass them.
  bool onlyChosen;

  /// Bypass selected apps: these connect directly.
  final Set<String> bypass;

  /// Proxy selected apps: only these use the VPN.
  final Set<String> only;

  /// The routing region's apps (from the core), suggested for bypassing:
  /// the installed ones are checked by themselves (CoreService.suggest),
  /// unless the user unchecked them ([declined]).
  final Set<String> suggested;

  /// The suggested apps the user unchecked: never checked again by
  /// themselves, only by the user or "Suggested apps".
  final Set<String> declined;

  Set<String> get _chosen => onlyChosen ? only : bypass;

  /// Whether [package] is checked in the current mode.
  bool checked(String package) => _chosen.contains(package);

  void toggle(String package, bool on) {
    on ? _chosen.add(package) : _chosen.remove(package);
    if (!onlyChosen && suggested.contains(package)) {
      on ? declined.remove(package) : declined.add(package);
    }
  }

  /// Checks the suggested apps that are installed, also those unchecked
  /// before; returns how many were not checked yet.
  int checkSuggested(Iterable<String> installed) {
    final mine = installed.where(suggested.contains).toSet();
    declined.removeAll(mine);
    final add = mine..removeAll(bypass);
    bypass.addAll(add);
    return add.length;
  }

  /// A key that changes with the choice, to know whether to apply it.
  String get key => [
    onlyChosen,
    ...[bypass, only].map((s) => (s.toList()..sort()).join(',')),
  ].join('|');
}

/// The user did not allow the app to set up a VPN.
class VpnNotAllowed implements Exception {
  const VpnNotAllowed();
}

/// The core on Android: it runs in this app's process. It starts with the
/// proxy off while the UI is open, so settings and accounts work; turned
/// on, a foreground service (android/.../CoreService.kt) keeps it running
/// for other apps while the UI is closed. The UI talks to it through the
/// same HTTP API.
class AndroidCore {
  static const _channel = MethodChannel('app/android');

  /// A Quick Settings long-press returns the existing UI to Home.
  static final homeRequests = ValueNotifier<int>(0);

  /// A Quick Settings tap when non-pro opens the Pro upgrade page.
  static final proRequests = ValueNotifier<int>(0);

  /// Configuration text passed when tapping/sharing an `.ovpn`/`.conf` file.
  static final importConfigRequests = ValueNotifier<String?>(null);

  static void listenForHomeRequests() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'openHome') homeRequests.value++;
      if (call.method == 'openPro') proRequests.value++;
      if (call.method == 'importConfigText' && call.arguments is String) {
        final raw = (call.arguments as String).trim();
        if (raw.isNotEmpty) {
          importConfigRequests.value = raw;
        }
      }
    });
  }

  /// Reads and clears any pending `.ovpn`/`.conf` text received on launch intent.
  static Future<String?> pendingImportConfig() async {
    try {
      final raw = await _channel.invokeMethod<String>('getPendingImportConfig');
      final trimmed = raw?.trim() ?? '';
      return trimmed.isEmpty ? null : trimmed;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// The core's data folder inside the app's private storage.
  static Future<String> dataDir() async =>
      await _channel.invokeMethod<String>('dataDir') ?? '';

  /// Only a new installation asks Android for country codes. It does not
  /// read persistent identifiers, change the language, or modify saved routing.
  static Future<void> prepareFirstRunRouting(
    AppSettings settings, {
    String? systemCountry,
  }) async {
    if (!settings.firstRun) return;
    Map<String, String>? countries;
    try {
      countries = await _channel
          .invokeMapMethod<String, String>('routingCountries')
          .timeout(const Duration(seconds: 2));
    } on Exception {
      // No telephony, an unavailable platform service, or a failed call:
      // the system country still supplies a language-independent fallback.
    }
    settings.firstRunRegion = AppSettings.regionForCountries([
      countries?['network_country'],
      countries?['sim_country'],
      systemCountry,
    ]);
  }

  AndroidCore(
    this._dataDir, {
    this.startupGrace = const Duration(seconds: 12),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final String _dataDir;
  final Duration startupGrace;
  final DateTime Function() _now;
  bool _startAttempted = false;
  DateTime? _startingSince;

  /// Clears startup timing state so the next connect attempt gets a fresh grace
  /// window (for manual retries or port changes).
  void resetStart() {
    _startAttempted = false;
    _startingSince = null;
  }

  Future<String> _coreError() async {
    try {
      final raw = await _channel.invokeMethod<String>('coreError');
      return raw?.trim() ?? '';
    } on PlatformException {
      return '';
    } on MissingPluginException {
      return '';
    }
  }

  static final _addressPattern = RegExp(r'\b127\.0\.0\.1:\d+\b');

  static CoreUnavailable _unavailableFromError(String error) {
    final trimmed = error.trim();
    if (trimmed.contains('already in use')) {
      final addr = _addressPattern.firstMatch(trimmed)?.group(0) ?? trimmed;
      return CoreUnavailable(CoreProblem.portInUse, addr);
    }
    return CoreUnavailable(CoreProblem.exited, trimmed);
  }

  /// Opens a client of the core, starting the core (off) when it does not
  /// run; it throws [CoreUnavailable] until the core answers.
  Future<CoreApi> connect() async {
    try {
      if (await _channel.invokeMethod<bool>('isRunning') != true) {
        final priorError = await _coreError();
        if (_startAttempted && priorError.isNotEmpty) {
          resetStart();
          throw _unavailableFromError(priorError);
        }
        _startAttempted = true;
        _startingSince ??= _now();
        final rawStartError = await _channel.invokeMethod<Object?>('startCore');
        final startError = rawStartError is String ? rawStartError.trim() : '';
        final running = await _channel.invokeMethod<bool>('isRunning') == true;
        if (!running) {
          final detail = startError.isNotEmpty
              ? startError
              : await _coreError();
          if (detail.isNotEmpty) {
            resetStart();
            throw _unavailableFromError(detail);
          }
          if (_now().difference(_startingSince!) >= startupGrace) {
            resetStart();
            throw const CoreUnavailable(
              CoreProblem.exited,
              'the core did not start',
            );
          }
        }
        throw const CoreUnavailable(CoreProblem.starting);
      }
      _startingSince ??= _now();
      try {
        final api = CoreApi(await CoreLocator.locate(_dataDir));
        try {
          await api.status();
          resetStart();
          return api;
        } on Exception {
          api.close();
          rethrow;
        }
      } on CoreUnavailable {
        if (await _channel.invokeMethod<bool>('isRunning') != true) {
          final detail = await _coreError();
          if (detail.isNotEmpty) {
            resetStart();
            throw _unavailableFromError(detail);
          }
        }
        if (_now().difference(_startingSince!) < startupGrace) {
          // Started, and its API is still coming up.
          throw const CoreUnavailable(CoreProblem.starting);
        }
        final detail = await _coreError();
        resetStart();
        if (detail.isNotEmpty) {
          throw _unavailableFromError(detail);
        }
        rethrow;
      }
    } on PlatformException catch (e) {
      resetStart();
      throw CoreUnavailable(CoreProblem.exited, e.message ?? e.code);
    } on MissingPluginException catch (e) {
      resetStart();
      throw CoreUnavailable(CoreProblem.exited, e.message ?? e.toString());
    }
  }

  /// Turns the VPN on (asking the user for the VPN permission the first
  /// time) or off. It throws [VpnNotAllowed] when the user refuses.
  static Future<void> setOn(bool on) async {
    try {
      await _channel.invokeMethod<void>('setOn', {'on': on});
    } on PlatformException catch (e) {
      if (e.code == 'vpn_denied') throw const VpnNotAllowed();
      throw CoreApiException(0, e.message ?? e.code);
    }
  }

  /// Turns Android DNS-only mode on or off.
  static Future<void> setDnsOn(bool on) async {
    try {
      await _channel.invokeMethod<void>('setDnsOn', {'on': on});
    } on PlatformException catch (e) {
      if (e.code == 'vpn_denied') throw const VpnNotAllowed();
      throw CoreApiException(0, e.message ?? e.code);
    }
  }

  /// Whether Android DNS-only mode is active.
  static Future<bool> isDnsOnly() async {
    try {
      return await _channel.invokeMethod<bool>('isDnsOnly') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// The connection mode: 'vpn' (every app on the phone) or 'proxy' (only
  /// apps set up to use the local proxy). Read at start ([loadMode]).
  static final mode = ValueNotifier<String>('vpn');

  static Future<void> loadMode() async {
    mode.value = await _channel.invokeMethod<String>('connectionMode') ?? 'vpn';
    showSpeed.value = await _channel.invokeMethod<bool>('showSpeed') ?? false;
    isTv = await _channel.invokeMethod<bool>('isTv') ?? false;
  }

  /// Whether this is a TV, worked with a remote: the home page then says
  /// "press" rather than "tap". Read at start ([loadMode]).
  static bool isTv = false;

  /// Whether the notification shows the speed (CoreService.kt reads it).
  static final showSpeed = ValueNotifier<bool>(false);

  static Future<void> setShowSpeed(bool on) async {
    await _channel.invokeMethod<void>('setShowSpeed', {'on': on});
    showSpeed.value = on;
  }

  /// Keeps the mode; a running proxy switches at once. Switching to the
  /// VPN the first time turns it off and on again, so Android asks for the
  /// VPN permission; it throws [VpnNotAllowed] when the user refuses.
  static Future<void> setMode(String value) async {
    try {
      await _channel.invokeMethod<void>('setConnectionMode', {'mode': value});
      mode.value = value;
    } on PlatformException catch (e) {
      if (e.code != 'vpn_denied') rethrow;
      await setOn(false);
      await _channel.invokeMethod<void>('setConnectionMode', {'mode': value});
      mode.value = value;
      await setOn(true);
    }
  }

  /// Sends this app's WebViews through the proxy at [address]
  /// ("127.0.0.1:port"), or straight out again when it is null. Reports
  /// false when this phone's WebView cannot take a proxy; the views then
  /// connect by themselves.
  static Future<bool> setWebViewProxy(String? address) async =>
      await _channel.invokeMethod<bool>('setWebViewProxy', {
        'address': address,
      }) ??
      false;

  /// Clears Android WebView cookies and origin storage (localStorage, IndexedDB)
  /// so multi-account web sign-ins always start logged out.
  static Future<void> clearWebViewData() async {
    try {
      await _channel.invokeMethod<bool>('clearWebViewData');
    } on PlatformException {
      // Best-effort clear.
    } on MissingPluginException {
      // Non-Android / unit test environment.
    }
  }

  /// Saves [bytes] as a file where the user picks, with the system's
  /// dialog; the file's name, or null when the user backed out.
  static Future<String?> saveFile(
    String name,
    Uint8List bytes, {
    String mime = 'application/zip',
  }) => _channel.invokeMethod<String>('saveFile', {
    'name': name,
    'bytes': bytes,
    'mime': mime,
  });

  /// The bytes of a file the user picks with the system's dialog, or null
  /// when the user backed out. Read to the end: a provider's reported size
  /// can be wrong.
  static Future<Uint8List?> openFile({
    List<String> mimes = const ['application/zip', 'application/octet-stream'],
  }) => _channel.invokeMethod<Uint8List>('openFile', {'mimes': mimes});

  /// The installed apps but this one, the system's too.
  static Future<List<InstalledApp>> installedApps() async {
    final list = await _channel.invokeListMethod<Map<Object?, Object?>>(
      'installedApps',
    );
    return [
      for (final m in list ?? const <Map<Object?, Object?>>[])
        InstalledApp(
          '${m['package']}',
          '${m['label']}',
          launcher: m['launcher'] != false,
        ),
    ];
  }

  /// An app's icon as PNG.
  static Future<Uint8List?> appIcon(String package) =>
      _channel.invokeMethod<Uint8List>('appIcon', {'package': package});

  /// Which apps use the VPN.
  static Future<AppRouting> appRouting() async {
    final m =
        await _channel.invokeMapMethod<String, Object?>('appRouting') ??
        const {};
    Set<String> set(String key) => {
      for (final p in (m[key] as List<Object?>? ?? const [])) '$p',
    };
    return AppRouting(
      onlyChosen: m['mode'] == 'include',
      bypass: set('bypass'),
      only: set('only'),
      suggested: set('region'),
      declined: set('declined'),
    );
  }

  /// Keeps which apps use the VPN; [apply] sets a running VPN up again.
  static Future<void> setAppRouting(AppRouting r, {required bool apply}) =>
      _channel.invokeMethod<void>('setAppRouting', {
        'mode': r.onlyChosen ? 'include' : 'exclude',
        'bypass': r.bypass.toList(),
        'only': r.only.toList(),
        'declined': r.declined.toList(),
        'apply': apply,
      });

  /// The phone's main processor type, such as arm64-v8a.
  static Future<String> abi() async =>
      await _channel.invokeMethod<String>('abi') ?? '';

  /// Opens [url] in the app that handles it (such as a tg:// link).
  static Future<bool> openUrl(String url) async =>
      await _channel.invokeMethod<bool>('openUrl', {'url': url}) ?? false;

  /// Opens Android's system VPN settings so the user can configure Always-on
  /// VPN or "Block connections without VPN" (native Kill Switch).
  static Future<bool> openVpnSettings() async =>
      await _channel.invokeMethod<bool>('openVpnSettings') ?? false;

  /// Retrieves any cold-start launch route requested by an intent (e.g. from a Quick Tile).
  static Future<String?> getPendingRoute() async {
    try {
      return await _channel.invokeMethod<String>('getPendingRoute');
    } catch (_) {
      return null;
    }
  }

  /// Synchronizes VIP entitlement status to Android native service and Quick Tiles.
  static Future<void> setProActive(
    bool active, {
    String? expiresAt,
    bool isLifetime = false,
    int lastKnownServerTimeMillis = 0,
  }) async {
    try {
      await _channel.invokeMethod<void>('setProActive', {
        'active': active,
        'expires_at': expiresAt,
        'is_lifetime': isLifetime,
        'last_known_server_time_millis': lastKnownServerTimeMillis,
      });
    } catch (_) {}
  }

  static Future<bool> saveSecret(String key, String value) async {
    try {
      final res = await _channel.invokeMethod<bool>('saveSecret', {
        'key': key,
        'value': value,
      });
      return res == true;
    } catch (_) {
      return false;
    }
  }

  static Future<String> readSecret(String key) async {
    try {
      final res = await _channel.invokeMethod<String>('readSecret', {
        'key': key,
      });
      return res ?? '';
    } catch (_) {
      return '';
    }
  }

  static Future<Map<String, Object?>> deviceInfo() async {
    try {
      final res = await _channel.invokeMapMethod<String, Object?>('deviceInfo');
      return res ?? const {};
    } catch (_) {
      return const {};
    }
  }

  static Future<List<Map<String, Object?>>> installedAppsDetailed() async {
    try {
      final res = await _channel.invokeListMethod<Map<Object?, Object?>>('installedAppsDetailed');
      return [
        for (final m in res ?? const [])
          {for (final e in m.entries) '${e.key}': e.value},
      ];
    } catch (_) {
      return const [];
    }
  }

  static Future<bool> openAppSettings(String package) async {
    try {
      return await _channel.invokeMethod<bool>('openAppSettings', {'package': package}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> uninstallApp(String package) async {
    try {
      return await _channel.invokeMethod<bool>('uninstallApp', {'package': package}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> launchApp(String package) async {
    try {
      return await _channel.invokeMethod<bool>('launchApp', {'package': package}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<Map<String, Object?>> boostMemory({List<String> exclude = const []}) async {
    try {
      final res = await _channel.invokeMapMethod<String, Object?>('boostMemory', {'exclude': exclude});
      return res ?? const {};
    } catch (_) {
      return const {};
    }
  }

  static Future<bool> openUsageAccessSettings() async {
    try {
      return await _channel.invokeMethod<bool>('openUsageAccessSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> shareText(String text, {String subject = ''}) async {
    try {
      return await _channel.invokeMethod<bool>('shareText', {'text': text, 'subject': subject}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openStore(String package, String store, {String fallbackUrl = ''}) async {
    try {
      return await _channel.invokeMethod<bool>('openStore', {
        'package': package,
        'store': store,
        'fallbackUrl': fallbackUrl,
      }) ?? false;
    } catch (_) {
      return false;
    }
  }
}
