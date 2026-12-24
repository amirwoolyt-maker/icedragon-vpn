import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_settings.dart';
import '../core/android_core.dart';
import '../core/core_controller.dart';
import '../core/models.dart';
import '../l10n/app_localizations.dart';
import '../mobile/dns_catalog.dart';
import 'achaemenid_symbols.dart';
import 'country_names.dart';
import 'local_country_names.dart';
import 'multi_engine_sections.dart';
import 'persian_theme_widgets.dart';
import 'pro_page.dart';
import 'widgets.dart';

/// Clean, localized user-facing error thrown by [StagingOrchestrator] without
/// exposing a raw Dart `Exception: ` prefix.
class StagingUserException implements Exception {
  const StagingUserException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Pure helpers governing Select-First / Disconnect-First staging across
/// the three ancient parchment scrolls (`VPN`, `DNS`, `Proxy`).
class StagingOrchestrator {
  /// Returns which scroll currently owns the live/active connection, or `null`
  /// when completely disconnected.
  static PersianScrollTab? activeConnectedScroll(
    CoreStatus? status,
    AppSettings settings, {
    bool androidDnsOnly = false,
  }) {
    final dnsActive =
        androidDnsOnly ||
        (status?.systemDns?.active ?? false) ||
        (settings.homeDnsEnabled && !(status?.proxyOn ?? false));
    if (dnsActive) return PersianScrollTab.dns;

    if (status != null && status.proxyOn) {
      if (status.engineMode == 'tg_proxy' || status.browserProxyArmed) {
        return PersianScrollTab.proxy;
      }
      return PersianScrollTab.vpn;
    }
    return null;
  }

  static PersianScrollTab selectedScrollTab(AppSettings settings) {
    return switch (settings.homeConnectionMode) {
      'dns' => PersianScrollTab.dns,
      'proxy' || 'tg_proxy' => PersianScrollTab.proxy,
      _ => PersianScrollTab.vpn,
    };
  }

  /// True when a connection is running AND the user has staged a different
  /// scroll or target while keeping Disconnect-First discipline intact.
  static bool hasStagedDiffWhileConnected(
    CoreStatus? status,
    AppSettings settings, {
    bool androidDnsOnly = false,
  }) {
    final active = activeConnectedScroll(
      status,
      settings,
      androidDnsOnly: androidDnsOnly,
    );
    if (active == null) return false;
    final selected = selectedScrollTab(settings);
    if (active != selected) return true;

    if (active == PersianScrollTab.vpn && status != null) {
      final stagedEngine = settings.stagedVpnEngine;
      if (stagedEngine == 'profiles') {
        if (status.engineMode != 'profiles') return true;
        if (settings.stagedProfileId.isNotEmpty &&
            settings.stagedProfileId != (status.activeProfile?.id ?? '')) {
          return true;
        }
      } else if (stagedEngine == 'mozilla') {
        if (status.engineMode != 'mozilla') return true;
        final stagedLoc = settings.stagedMozillaCountry == 'REC'
            ? ''
            : settings.stagedMozillaCountry;
        final activeLoc = status.selection == 'REC' ? '' : status.selection;
        if (stagedLoc != activeLoc) return true;
      }
    } else if (active == PersianScrollTab.proxy && status != null) {
      final isMobile = Platform.isAndroid || Platform.isIOS;
    final sub = isMobile ? 'telegram' : settings.stagedProxySubMode;
      final isTg = status.engineMode == 'tg_proxy';
      if ((sub == 'telegram') != isTg) return true;
    } else if (active == PersianScrollTab.dns) {
      final activePreset = status?.systemDns?.presetId ?? '';
      if (activePreset.isNotEmpty &&
          settings.stagedDnsPresetId.isNotEmpty &&
          activePreset != settings.stagedDnsPresetId) {
        return true;
      }
    }
    return false;
  }

  /// Executes the SINGLE primary Power orb action:
  /// - If anything is connected (VPN / Proxy / DNS): disconnects cleanly first.
  /// - If disconnected: activates ONLY the currently staged scroll target.
  static Future<void> handleMasterPowerTap(
    BuildContext context, {
    required CoreController core,
    required AppSettings settings,
    required bool androidDnsOnly,
    VoidCallback? onDnsStateChanged,
    ValueChanged<String>? onError,
  }) async {
    final active = activeConnectedScroll(
      core.status,
      settings,
      androidDnsOnly: androidDnsOnly,
    );

    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    void reportError(String msg) {
      if (onError != null) {
        onError(msg);
      } else if (context.mounted) {
        showError(context, msg);
      }
    }

    if (active != null) {
      // Strict Disconnect-First: turn OFF whichever backend is running.
      try {
        if (Platform.isAndroid && await AndroidCore.isDnsOnly()) {
          await AndroidCore.setDnsOn(false);
        }
        if (!Platform.isAndroid && (core.status?.systemDns?.active ?? false)) {
          await core.setSystemDns(active: false);
        }
        settings.update(homeDnsEnabled: false);
        if (core.status?.proxyOn ?? false) {
          await core.setOn(false);
        }
        await core.refresh();
        onDnsStateChanged?.call();
      } on StagingUserException catch (e) {
        reportError(e.message);
      } on Exception catch (e) {
        reportError(e.toString());
      }
      return;
    }

    // Disconnected -> Activate ONLY the currently staged scroll & target.
    final targetTab = selectedScrollTab(settings);
    try {
      switch (targetTab) {
        case PersianScrollTab.vpn:
          await _connectStagedVpn(core, settings, isFa: isFa);
        case PersianScrollTab.dns:
          await _connectStagedDns(core, settings, isFa: isFa);
        case PersianScrollTab.proxy:
          await _connectStagedProxy(core, settings, isFa: isFa);
      }
      await core.refresh();
      onDnsStateChanged?.call();
    } on StagingUserException catch (e) {
      reportError(e.message);
    } on Exception catch (e) {
      reportError(e.toString());
    }
  }

  static void _clearStagedProfile(AppSettings settings) {
    settings.update(
      stagedProfileId: '',
      stagedProfileName: '',
      stagedProfileProtocol: '',
      stagedProfileCountryCode: '',
      stagedProfileLatencyMs: 0,
    );
  }

  static String _missingConfigMessage(bool isFa) => isFa
      ? 'هیچ کانفیگ V2Ray/WARP فعال یا اکانت موزیلا یافت نشد. از بخش سرورها یک کانفیگ اضافه کنید یا وارد اکانت موزیلا شوید.'
      : 'No active V2Ray/WARP config or Mozilla account found. Import a config in Servers or sign in to Mozilla.';

  static String _staleProfileMessage(bool isFa) => isFa
      ? 'سرور انتخاب‌شده دیگر موجود نیست یا حذف شده است. لطفاً از بخش سرورها یک سرور دیگر انتخاب کنید.'
      : 'The selected server profile no longer exists. Please choose a server in Servers.';

  /// Resolves the profile ID to activate while verifying any explicit
  /// [AppSettings.stagedProfileId] still exists in the core's profile list.
  static Future<String> _resolveProfileTarget(
    CoreController core,
    AppSettings settings, {
    required bool hasAccounts,
    required bool explicitlyWantsProfiles,
    required bool isFa,
  }) async {
    final explicitId = settings.stagedProfileId.trim();
    if (explicitId.isNotEmpty) {
      ProfileList? list;
      try {
        list = await core.listProfiles();
      } on Exception {
        // Transient core lookup failure: do not erase user staging blindly.
        return explicitId;
      }
      final exists = list.profiles.any((p) => p.id == explicitId);
      if (exists) return explicitId;

      _clearStagedProfile(settings);
      throw StagingUserException(_staleProfileMessage(isFa));
    }

    var targetProfileId = core.status?.activeProfile?.id ?? '';
    if (targetProfileId.isEmpty && (explicitlyWantsProfiles || !hasAccounts)) {
      try {
        final list = await core.listProfiles();
        if (list.activeProfileId.isNotEmpty &&
            list.profiles.any((p) => p.id == list.activeProfileId)) {
          targetProfileId = list.activeProfileId;
        } else if (list.profiles.isNotEmpty) {
          targetProfileId = list.profiles.first.id;
        }
      } on Exception {
        // Ignore; fallback handled below.
      }
    }
    return targetProfileId;
  }

  static Future<void> _connectStagedVpn(
    CoreController core,
    AppSettings settings, {
    required bool isFa,
  }) async {
    final stagedEngine = settings.stagedVpnEngine;
    final currentEngine = core.status?.engineMode ?? 'mozilla';
    final hasAccounts = (core.status?.totalAccounts ?? 0) > 0;
    final explicitlyWantsProfiles =
        stagedEngine == 'profiles' ||
        (stagedEngine.isEmpty && currentEngine == 'profiles');
    final wantsProfiles =
        explicitlyWantsProfiles ||
        (stagedEngine != 'mozilla' &&
            (settings.stagedProfileId.isNotEmpty || !hasAccounts));

    final targetProfileId = wantsProfiles
        ? await _resolveProfileTarget(
            core,
            settings,
            hasAccounts: hasAccounts,
            explicitlyWantsProfiles: explicitlyWantsProfiles,
            isFa: isFa,
          )
        : '';
    final useProfiles =
        explicitlyWantsProfiles ||
        (stagedEngine != 'mozilla' && !hasAccounts && targetProfileId.isNotEmpty);

    if (!(useProfiles && targetProfileId.isNotEmpty) && !hasAccounts) {
      throw StagingUserException(_missingConfigMessage(isFa));
    }

    settings.update(homeDnsEnabled: false);
    if (Platform.isAndroid) {
      await AndroidCore.setMode('vpn');
    }

    if (useProfiles && targetProfileId.isNotEmpty) {
      await core.activateProfile(
        targetProfileId,
        engineMode: 'profiles',
      );
    } else {
      if (currentEngine != 'mozilla') {
        await core.activateProfile('', engineMode: 'mozilla');
      }
      final desiredCountry = settings.stagedMozillaCountry == 'REC'
          ? ''
          : settings.stagedMozillaCountry;
      if (desiredCountry != (core.status?.selection ?? '')) {
        await core.setLocation(desiredCountry);
      }
    }
    await core.setOn(true, browserProxy: false);
  }

  static Future<void> _connectStagedDns(
    CoreController core,
    AppSettings settings, {
    required bool isFa,
  }) async {
    var presetId = settings.stagedDnsPresetId.trim();
    if (presetId.isEmpty) presetId = 'auto';

    var dnsName = settings.homeDnsName;
    var dnsSpecs = settings.homeDnsServers;
    var fallbackIps = settings.homeDnsFallbackIps;

    if (presetId == 'auto') {
      final res = await core.probeAutoDns();
      if (res.healthyCount == 0 || res.resolverSpecs.isEmpty) {
        throw StagingUserException(
          isFa
              ? 'در بررسی خودکار هیچ سرور DNS سالم و در دسترس پیدا نشد.'
              : 'No reachable healthy DNS servers found during probe.',
        );
      }
      dnsName = res.selectedName;
      dnsSpecs = res.resolverSpecs;
      fallbackIps = res.udpServers;
      settings.update(
        homeDnsName: dnsName,
        homeDnsServers: dnsSpecs,
        homeDnsFallbackIps: fallbackIps,
        lastAutoDnsName: res.selectedName,
        lastAutoDnsProtocol: res.protocol,
        lastAutoDnsLatencyMs: res.latencyMs,
        lastAutoDnsLossPercent: res.lossPercent,
        lastAutoDnsEndpoint: res.endpoint,
      );
    } else if (presetId != 'custom') {
      final entry = DnsCatalog.findById(presetId);
      if (entry != null) {
        dnsName = entry.name;
        dnsSpecs = entry.resolverSpecs;
        fallbackIps = entry.fallbackIps;
        settings.update(
          homeDnsName: dnsName,
          homeDnsServers: dnsSpecs,
          homeDnsFallbackIps: fallbackIps,
        );
      }
    }

    if (Platform.isAndroid) {
      if (presetId != 'auto') {
        try {
          await core.applySmartDns(
            presetId == 'custom' ? 'custom' : presetId,
            customServers: dnsSpecs,
          );
        } on Exception {
          // Core API optional while CoreService starts DNS-only tunnel.
        }
      }
      settings.update(homeDnsEnabled: true);
      await settings.flush();
      await AndroidCore.setDnsOn(true);
    } else {
      await core.setSystemDns(
        active: true,
        presetId: presetId,
        customServers: presetId == 'custom' ? dnsSpecs : const [],
      );
      settings.update(homeDnsEnabled: true);
    }
  }

  static Future<void> _connectStagedProxy(
    CoreController core,
    AppSettings settings, {
    required bool isFa,
  }) async {
    final isMobile = Platform.isAndroid || Platform.isIOS;
    final sub = isMobile ? 'telegram' : settings.stagedProxySubMode;
    if (sub == 'telegram') {
      settings.update(homeDnsEnabled: false);
      if (Platform.isAndroid) {
        await AndroidCore.setMode('proxy');
      }
      await core.activateProfile('', engineMode: 'tg_proxy');
      await core.setOn(true, browserProxy: false);
      return;
    }

    // Standard Browser / Extension Proxy: validate staging before mutating mode.
    final stagedEngine = settings.stagedVpnEngine;
    final currentEngine = core.status?.engineMode ?? 'mozilla';
    final hasAccounts = (core.status?.totalAccounts ?? 0) > 0;
    final explicitlyWantsProfiles =
        stagedEngine == 'profiles' ||
        (stagedEngine.isEmpty && currentEngine == 'profiles');
    final wantsProfiles =
        explicitlyWantsProfiles ||
        (stagedEngine != 'mozilla' &&
            (settings.stagedProfileId.isNotEmpty || !hasAccounts));

    final targetProfileId = wantsProfiles
        ? await _resolveProfileTarget(
            core,
            settings,
            hasAccounts: hasAccounts,
            explicitlyWantsProfiles: explicitlyWantsProfiles,
            isFa: isFa,
          )
        : '';
    final useProfiles =
        (explicitlyWantsProfiles && targetProfileId.isNotEmpty) ||
        (stagedEngine != 'mozilla' && !hasAccounts && targetProfileId.isNotEmpty);

    if (!useProfiles && !hasAccounts) {
      throw StagingUserException(_missingConfigMessage(isFa));
    }

    settings.update(homeDnsEnabled: false);
    if (Platform.isAndroid) {
      await AndroidCore.setMode('proxy');
    } else if ((core.status?.systemProxySet ?? false) ||
        (core.status?.tunMode ?? false)) {
      await core.setSystemProxy('clear');
    }

    if (useProfiles) {
      if (currentEngine != 'profiles' ||
          (targetProfileId.isNotEmpty &&
              targetProfileId !=
                  (core.status?.activeProfile?.id ?? ''))) {
        await core.activateProfile(
          targetProfileId,
          engineMode: 'profiles',
        );
      }
    } else {
      if (currentEngine != 'mozilla') {
        await core.activateProfile('', engineMode: 'mozilla');
      }
      final desiredCountry = settings.stagedMozillaCountry == 'REC'
          ? ''
          : settings.stagedMozillaCountry;
      if (desiredCountry != (core.status?.selection ?? '')) {
        await core.setLocation(desiredCountry);
      }
    }
    await core.setOn(true, browserProxy: true);
  }
}

/// Interactive Ancient Persian Scroll Workspace showing the staged/active items
/// for the selected scroll (`VPN`, `DNS`, or `Proxy`) with strict Select-First.
class HomeScrollContent extends StatefulWidget {
  const HomeScrollContent({
    super.key,
    required this.tab,
    required this.core,
    required this.settings,
    required this.androidDnsOnly,
    this.onNotify,
  });

  final PersianScrollTab tab;
  final CoreController core;
  final AppSettings settings;
  final bool androidDnsOnly;
  final ValueChanged<String>? onNotify;

  @override
  State<HomeScrollContent> createState() => _HomeScrollContentState();
}

class _HomeScrollContentState extends State<HomeScrollContent> {
  String _vpnCategory = 'all'; // all | mozilla | warp | v2ray
  String _vpnSearch = '';
  DnsCategory? _dnsCategory;
  bool _probingAuto = false;
  bool _loadingProfiles = false;
  bool _loadingTg = false;
  bool _rotatingTgSecret = false;
  bool _connectingTg = false;
  ProfileList? _profileList;
  LocationList? _locationList;
  TgProxyStatusView? _tgStatus;
  final TextEditingController _customDnsNameCtrl = TextEditingController();
  final TextEditingController _customDnsServersCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.core.addListener(_onCoreChanged);
    _loadData();
  }

  @override
  void didUpdateWidget(covariant HomeScrollContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.core != widget.core) {
      oldWidget.core.removeListener(_onCoreChanged);
      widget.core.addListener(_onCoreChanged);
    }
    if (oldWidget.tab != widget.tab) {
      _loadData();
    }
  }

  void _onCoreChanged() {
    if (!mounted) return;
    if (widget.tab == PersianScrollTab.proxy &&
        _tgStatus == null &&
        !_loadingTg &&
        widget.core.status != null) {
      unawaited(_loadData());
    } else if (widget.tab == PersianScrollTab.vpn &&
        _profileList == null &&
        !_loadingProfiles &&
        widget.core.status != null) {
      unawaited(_loadData());
    }
  }

  @override
  void dispose() {
    widget.core.removeListener(_onCoreChanged);
    _customDnsNameCtrl.dispose();
    _customDnsServersCtrl.dispose();
    super.dispose();
  }

  Future<void> _rotateTgSecret(String type, {String deleteSecret = ''}) async {
    if (_rotatingTgSecret) return;
    setState(() => _rotatingTgSecret = true);
    try {
      await widget.core.generateTgSecret(
        type,
        deleteSecret: deleteSecret,
      );
      final tg = await widget.core.tgProxyStatus();
      if (mounted) {
        setState(() => _tgStatus = tg);
      }
      await widget.core.refresh();
    } on Exception catch (e) {
      widget.onNotify?.call('$e');
    } finally {
      if (mounted) setState(() => _rotatingTgSecret = false);
    }
  }

  Future<void> _connectAndOpenTgProxy({
    String? customLink,
    String? entrySecret,
  }) async {
    if (_connectingTg) return;
    setState(() => _connectingTg = true);
    try {
      widget.settings.update(
        homeConnectionMode: 'proxy',
        stagedProxySubMode: 'telegram',
        homeDnsEnabled: false,
      );

      final stNow = widget.core.status;
      final alreadyRunning =
          (stNow?.proxyOn ?? false) &&
          stNow?.engineMode == 'tg_proxy' &&
          ((stNow?.telegramProxy?.running ?? false) ||
              (_tgStatus?.stats.running ?? false));

      if (!alreadyRunning) {
        if (Platform.isAndroid) {
          if (await AndroidCore.isDnsOnly()) {
            await AndroidCore.setDnsOn(false);
          }
          await AndroidCore.setMode('proxy');
        } else if (stNow?.systemDns?.active ?? false) {
          await widget.core.setSystemDns(active: false);
        }
        await widget.core.activateProfile('', engineMode: 'tg_proxy');
        await widget.core.setOn(true, browserProxy: false);

        for (var i = 0; i < 10; i++) {
          if (!mounted) return;
          final polled = await widget.core.tgProxyStatus();
          if (!mounted) return;
          setState(() => _tgStatus = polled);
          if (polled.stats.running) break;
          await Future<void>.delayed(const Duration(milliseconds: 220));
        }
        await widget.core.refresh();
      } else if (_tgStatus == null) {
        final polled = await widget.core.tgProxyStatus();
        if (mounted) {
          setState(() => _tgStatus = polled);
        }
      }

      var link = customLink ?? '';
      if (entrySecret != null &&
          entrySecret.isNotEmpty &&
          _tgStatus != null) {
        for (final entry in _tgStatus!.proxies) {
          if (entry.secret.toLowerCase() == entrySecret.toLowerCase() &&
              entry.tgLink.isNotEmpty) {
            link = entry.tgLink;
            break;
          }
        }
      }
      if (link.isEmpty) {
        final latestStats = widget.core.status?.telegramProxy ?? _tgStatus?.stats;
        if (_tgStatus != null && _tgStatus!.proxies.isNotEmpty) {
          link = _tgStatus!.proxies.first.tgLink;
        } else {
          link = latestStats?.mtprotoLink ?? '';
        }
      }
      if (link.isEmpty) {
        // Generate a clean FakeTLS secret if none existed yet.
        await widget.core.generateTgSecret('ee');
        final refreshed = await widget.core.tgProxyStatus();
        if (mounted) setState(() => _tgStatus = refreshed);
        link = refreshed.stats.mtprotoLink;
      }
      if (!mounted || link.isEmpty) return;
      await openTelegramDeepLink(context, link);
    } on Exception catch (e) {
      widget.onNotify?.call('$e');
    } finally {
      if (mounted) setState(() => _connectingTg = false);
    }
  }

  Future<void> _probeAutoOnly() async {
    if (_probingAuto) return;
    setState(() => _probingAuto = true);
    try {
      final res = await widget.core.probeAutoDns();
      if (res.healthyCount > 0) {
        widget.settings.update(
          stagedDnsPresetId: 'auto',
          homeDnsName: res.selectedName,
          homeDnsServers: res.resolverSpecs,
          homeDnsFallbackIps: res.udpServers,
          lastAutoDnsName: res.selectedName,
          lastAutoDnsProtocol: res.protocol,
          lastAutoDnsLatencyMs: res.latencyMs,
          lastAutoDnsLossPercent: res.lossPercent,
          lastAutoDnsEndpoint: res.endpoint,
        );
      }
    } on Exception catch (e) {
      widget.onNotify?.call('$e');
    } finally {
      if (mounted) setState(() => _probingAuto = false);
    }
  }

  Future<void> _loadData() async {
    if (widget.tab == PersianScrollTab.vpn) {
      if (_loadingProfiles) return;
      setState(() => _loadingProfiles = true);
      try {
        final list = await widget.core.listProfiles();
        LocationList? locs;
        try {
          locs = await widget.core.call((api) => api.locations());
        } on Exception {
          // Accounts may not be signed in yet.
        }
        if (mounted) {
          setState(() {
            _profileList = list;
            if (locs != null) _locationList = locs;
          });
        }
      } on Exception {
        // Core may still be starting.
      } finally {
        if (mounted) setState(() => _loadingProfiles = false);
      }
    } else if (widget.tab == PersianScrollTab.proxy) {
      if (_loadingTg) return;
      setState(() => _loadingTg = true);
      try {
        final st = await widget.core.tgProxyStatus();
        if (mounted) setState(() => _tgStatus = st);
      } on Exception {
        // Core may still be starting.
      } finally {
        if (mounted) setState(() => _loadingTg = false);
      }
    }
  }

  void _notifyStaged(String targetName) {
    final active = StagingOrchestrator.activeConnectedScroll(
      widget.core.status,
      widget.settings,
      androidDnsOnly: widget.androidDnsOnly,
    );
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final msg = active != null
        ? (isFa
              ? '«$targetName» انتخاب شد — برای اتصال، ابتدا دکمه خاموش/روشن بالا را بزنید.'
              : 'Staged "$targetName" — press the top Power button to disconnect first.')
        : (isFa
              ? '«$targetName» انتخاب شد — دکمه خاموش/روشن بالا را بزنید.'
              : 'Staged "$targetName" — press Power above to connect.');
    if (widget.onNotify != null) {
      widget.onNotify!(msg);
    } else if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(msg), duration: const Duration(seconds: 3)),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = PersianColors.of(context);
    final active = StagingOrchestrator.activeConnectedScroll(
      widget.core.status,
      widget.settings,
      androidDnsOnly: widget.androidDnsOnly,
    );
    final hasDiff = StagingOrchestrator.hasStagedDiffWhileConnected(
      widget.core.status,
      widget.settings,
      androidDnsOnly: widget.androidDnsOnly,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasDiff && active != null) ...[
          _DisconnectFirstBanner(activeTab: active, stagedTab: widget.tab),
          const SizedBox(height: 10),
        ],
        CustomPaint(
          size: const Size(double.infinity, 14),
          painter: TileworkFriezePainter(color: c.goldAccent),
        ),
        const SizedBox(height: 10),
        switch (widget.tab) {
          PersianScrollTab.vpn => _buildVpnScroll(context),
          PersianScrollTab.dns => _buildDnsScroll(context),
          PersianScrollTab.proxy => _buildProxyScroll(context),
        },
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 1. VPN SCROLL (Mozilla + WARP/MASQUE + V2Ray & Multi-Protocol)
  // ---------------------------------------------------------------------------
  Widget _buildVpnScroll(BuildContext context) {
    final c = PersianColors.of(context);
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final status = widget.core.status;
    final activeScroll = StagingOrchestrator.activeConnectedScroll(
      status,
      widget.settings,
      androidDnsOnly: widget.androidDnsOnly,
    );
    final isVpnConnected = activeScroll == PersianScrollTab.vpn;

    final profiles = _profileList?.profiles ?? const <VpnProfile>[];
    final warpProfiles = profiles
        .where((p) => p.protocol == 'warp' || p.protocol == 'masque')
        .toList();
    final v2rayProfiles = profiles
        .where((p) => p.protocol != 'warp' && p.protocol != 'masque')
        .toList();
    final countries = _locationList?.locations ?? const <Location>[];

    final stagedEngine = widget.settings.stagedVpnEngine.isEmpty
        ? (status?.engineMode == 'profiles' ? 'profiles' : 'mozilla')
        : widget.settings.stagedVpnEngine;
    final stagedCountry = widget.settings.stagedMozillaCountry;
    final stagedProfileId = widget.settings.stagedProfileId.isNotEmpty
        ? widget.settings.stagedProfileId
        : (_profileList?.activeProfileId ?? status?.activeProfile?.id ?? '');

    final q = _vpnSearch.trim().toLowerCase();
    bool matchesSearch(String text) =>
        q.isEmpty || text.toLowerCase().contains(q);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final item in [
              ('all', isFa ? 'همه' : 'All'),
              ('mozilla', 'Mozilla'),
              ('warp', 'WARP / MASQUE'),
              ('v2ray', 'V2Ray & Multi-Protocol'),
            ])
              ChoiceChip(
                key: Key('vpn_cat_${item.$1}'),
                label: Text(item.$2),
                selected: _vpnCategory == item.$1,
                onSelected: (_) => setState(() => _vpnCategory = item.$1),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                decoration: InputDecoration(
                  hintText: isFa
                      ? 'جستجوی کشور یا سرور…'
                      : 'Search country, server or protocol…',
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _vpnSearch = v),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: () async {
                await showProfileImportDialog(
                  context,
                  widget.core,
                  activateOnImport: false,
                );
                await _loadData();
                if (!mounted) return;
                final latest = _profileList?.profiles;
                if (latest != null && latest.isNotEmpty) {
                  final p = latest.last;
                  widget.settings.update(
                    stagedVpnEngine: 'profiles',
                    stagedProfileId: p.id,
                  );
                  _notifyStaged(p.name);
                }
              },
              icon: const Icon(Icons.add_link_rounded, size: 17),
              label: Text(isFa ? 'افزودن' : 'Import'),
            ),
          ],
        ),
        const SizedBox(height: 12),

        if (_vpnCategory == 'all' || _vpnCategory == 'warp') ...[
          _SectionTitle(
            title: isFa
                ? 'کلودفلر WARP و MASQUE (HTTP/3)'
                : 'Cloudflare WARP & MASQUE (HTTP/3)',
            ink: c.goldAccent,
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('home_register_warp_btn'),
                  onPressed: () async {
                    if (!await ensureFreeWarpQuota(
                      context,
                      widget.settings,
                      core: widget.core,
                    )) {
                      return;
                    }
                    try {
                      final p = await widget.core.registerWarp(
                        activate: false,
                        mode: 'wireguard',
                      );
                      widget.settings.recordWarpCreated();
                      if (!mounted) return;
                      await _loadData();
                      if (!mounted) return;
                      widget.settings.update(
                        stagedVpnEngine: 'profiles',
                        stagedProfileId: p.id,
                      );
                      _notifyStaged(p.name);
                    } on Exception catch (e) {
                      widget.onNotify?.call('$e');
                    }
                  },
                  icon: const Icon(Icons.cloud_outlined, size: 16),
                  label: Text(
                    isFa ? 'ثبت WARP رایگان' : 'Add WARP (WireGuard)',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('home_register_masque_btn'),
                  onPressed: () async {
                    if (!await ensureFreeWarpQuota(
                      context,
                      widget.settings,
                      core: widget.core,
                    )) {
                      return;
                    }
                    try {
                      final p = await widget.core.registerWarp(
                        activate: false,
                        mode: 'masque',
                      );
                      widget.settings.recordWarpCreated();
                      if (!mounted) return;
                      await _loadData();
                      if (!mounted) return;
                      widget.settings.update(
                        stagedVpnEngine: 'profiles',
                        stagedProfileId: p.id,
                      );
                      _notifyStaged(p.name);
                    } on Exception catch (e) {
                      widget.onNotify?.call('$e');
                    }
                  },
                  icon: const Icon(Icons.speed_rounded, size: 16),
                  label: Text(
                    isFa ? 'ثبت MASQUE' : 'Add MASQUE (HTTP/3)',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
          if (!widget.settings.proActive) ...[
            const SizedBox(height: 6),
            Text(
              isFa
                  ? 'سهمیه رایگان ساخت WARP امروز: ${widget.settings.warpCreatedTodayCount}/${AppSettings.maxFreeWarpPerDay}'
                  : 'Free WARP quota today: ${widget.settings.warpCreatedTodayCount}/${AppSettings.maxFreeWarpPerDay}',
              style: TextStyle(fontSize: 11, color: c.textMuted),
            ),
          ],
          const SizedBox(height: 8),
          for (final p in warpProfiles.where(
            (e) => matchesSearch('${e.name} ${e.protocol} ${e.server}'),
          ))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _VpnProfileTile(
                profile: p,
                isConnected:
                    isVpnConnected &&
                    status?.engineMode == 'profiles' &&
                    status?.activeProfile?.id == p.id,
                isStaged:
                    stagedEngine == 'profiles' && stagedProfileId == p.id,
                onTap: () {
                  widget.settings.update(
                    stagedVpnEngine: 'profiles',
                    stagedProfileId: p.id,
                  );
                  _notifyStaged(p.name);
                },
              ),
            ),
          const SizedBox(height: 8),
        ],

        if (_vpnCategory == 'all' || _vpnCategory == 'v2ray') ...[
          Row(
            children: [
              Expanded(
                child: _SectionTitle(
                  title: isFa
                      ? 'V2Ray و پروتکل‌های چندگانه (${v2rayProfiles.length})'
                      : 'V2Ray & Multi-Protocol (${v2rayProfiles.length})',
                  ink: c.goldAccent,
                ),
              ),
              if (v2rayProfiles.isNotEmpty)
                TextButton.icon(
                  onPressed: () async {
                    try {
                      await widget.core.pingProfiles(autoSelect: false);
                      if (!mounted) return;
                      await _loadData();
                    } on Exception catch (e) {
                      widget.onNotify?.call('$e');
                    }
                  },
                  icon: const Icon(Icons.network_ping_rounded, size: 15),
                  label: Text(isFa ? 'تست پینگ' : 'Ping All'),
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (v2rayProfiles.isEmpty && !_loadingProfiles)
            PersepolisColumnCard(
              child: Text(
                isFa
                    ? 'پروفیلی اضافه نشده است. دکمه افزودن را بزنید تا VLESS / VMess / Trojan / Hysteria2 / SSH / WireGuard اضافه شود.'
                    : 'No custom profiles yet. Use Import to add VLESS, VMess, Trojan, Shadowsocks, Hysteria2, TUIC, SSH, WireGuard, AmneziaWG or OpenVPN configs.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            )
          else
            for (final p in v2rayProfiles.where(
              (e) => matchesSearch('${e.name} ${e.protocol} ${e.server}'),
            ))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _VpnProfileTile(
                  profile: p,
                  isConnected:
                      isVpnConnected &&
                      status?.engineMode == 'profiles' &&
                      status?.activeProfile?.id == p.id,
                  isStaged:
                      stagedEngine == 'profiles' && stagedProfileId == p.id,
                  onTap: () {
                    widget.settings.update(
                      stagedVpnEngine: 'profiles',
                      stagedProfileId: p.id,
                    );
                    _notifyStaged(p.name);
                  },
                ),
              ),
          const SizedBox(height: 8),
        ],

        if (_vpnCategory == 'all' || _vpnCategory == 'mozilla') ...[
          _SectionTitle(
            title: isFa ? 'سرورهای موزیلا (Fastly)' : 'Mozilla VPN Locations',
            ink: c.goldAccent,
          ),
          const SizedBox(height: 6),
          for (final preset in [
            ('', isFa ? 'موقعیت پیشنهادی' : 'Recommended Location', 'REC'),
            ('fastest', isFa ? 'سریع‌ترین سرور' : 'Fastest Location', 'FASTEST'),
          ])
            if (matchesSearch(preset.$2))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: PersepolisColumnCard(
                  isConnected:
                      isVpnConnected &&
                      status?.engineMode == 'mozilla' &&
                      (status?.selection ?? '') == preset.$1,
                  isStaged:
                      stagedEngine == 'mozilla' &&
                      (stagedCountry == preset.$1 ||
                          (preset.$1.isEmpty && stagedCountry == 'REC')),
                  onTap: () {
                    widget.settings.update(
                      stagedVpnEngine: 'mozilla',
                      stagedMozillaCountry: preset.$1,
                    );
                    _notifyStaged(preset.$2);
                  },
                  child: Row(
                    children: [
                      Icon(
                        preset.$1 == 'fastest'
                            ? Icons.flash_on_rounded
                            : Icons.public_rounded,
                        color: c.goldAccent,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          preset.$2,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      StageStateBadge(
                        isConnected:
                            isVpnConnected &&
                            status?.engineMode == 'mozilla' &&
                            (status?.selection ?? '') == preset.$1,
                        isStaged:
                            stagedEngine == 'mozilla' &&
                            (stagedCountry == preset.$1 ||
                                (preset.$1.isEmpty && stagedCountry == 'REC')),
                      ),
                    ],
                  ),
                ),
              ),
          for (final loc in countries.where((loc) {
            final name = _localizedCountry(context, loc.code, loc.name);
            return matchesSearch('${loc.code} $name ${loc.city}');
          }))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: PersepolisColumnCard(
                isConnected:
                    isVpnConnected &&
                    status?.engineMode == 'mozilla' &&
                    (status?.selection ?? '').toUpperCase() ==
                        loc.code.toUpperCase(),
                isStaged:
                    stagedEngine == 'mozilla' &&
                    stagedCountry.toUpperCase() == loc.code.toUpperCase(),
                onTap: () {
                  widget.settings.update(
                    stagedVpnEngine: 'mozilla',
                    stagedMozillaCountry: loc.code.toUpperCase(),
                  );
                  _notifyStaged(_localizedCountry(context, loc.code, loc.name));
                },
                child: Row(
                  children: [
                    CountryFlag(code: loc.code, width: 26),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _localizedCountry(context, loc.code, loc.name),
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          if (loc.city.isNotEmpty)
                            Text(
                              loc.city,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                        ],
                      ),
                    ),
                    if (loc.pingMs > 0)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Text(
                          '${loc.pingMs} ms',
                          style: TextStyle(
                            color: c.emeraldActive,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    StageStateBadge(
                      isConnected:
                          isVpnConnected &&
                          status?.engineMode == 'mozilla' &&
                          (status?.selection ?? '').toUpperCase() ==
                              loc.code.toUpperCase(),
                      isStaged:
                          stagedEngine == 'mozilla' &&
                          stagedCountry.toUpperCase() == loc.code.toUpperCase(),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 2. DNS SCROLL (Legacy + New + Deterministic Automatic Mode)
  // ---------------------------------------------------------------------------
  Widget _buildDnsScroll(BuildContext context) {
    final c = PersianColors.of(context);
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final status = widget.core.status;
    final sysDns = status?.systemDns;
    final dnsActive =
        widget.androidDnsOnly ||
        (sysDns?.active ?? false) ||
        (widget.settings.homeDnsEnabled && !(status?.proxyOn ?? false));

    final stagedId = widget.settings.stagedDnsPresetId.isNotEmpty
        ? widget.settings.stagedDnsPresetId
        : DnsCatalog.matchPresetId(
            widget.settings.homeDnsName,
            widget.settings.homeDnsServers,
          );
    final activeId = (sysDns?.active ?? false)
        ? sysDns!.presetId
        : (dnsActive
              ? DnsCatalog.matchPresetId(
                  widget.settings.homeDnsName,
                  widget.settings.homeDnsServers,
                )
              : '');

    final autoProbe = sysDns?.autoProbe;
    final autoName = autoProbe?.selectedName.isNotEmpty == true
        ? autoProbe!.selectedName
        : widget.settings.lastAutoDnsName;
    final autoProto = autoProbe?.protocol.isNotEmpty == true
        ? autoProbe!.protocol
        : widget.settings.lastAutoDnsProtocol;
    final autoLatency = (autoProbe?.latencyMs ?? 0) > 0
        ? autoProbe!.latencyMs
        : widget.settings.lastAutoDnsLatencyMs;

    final filteredProviders = DnsCatalog.builtinProviders.where((p) {
      if (_dnsCategory == null) return true;
      return p.category == _dnsCategory;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (dnsActive) ...[
          PersepolisColumnCard(
            isConnected: true,
            accentColor: c.lapisAccent,
            child: Row(
              children: [
                Icon(Icons.verified_user_rounded, color: c.emeraldActive),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        sysDns?.scope == 'os_system'
                            ? (isFa
                                  ? 'DNS سیستم فعال است (سراسر سیستم)'
                                  : 'OS System DNS Active')
                            : (isFa
                                  ? 'DNS رمزگذاری‌شده هسته فعال است'
                                  : 'Core Failover DNS Active'),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        [
                          if (sysDns != null && sysDns.presetName.isNotEmpty)
                            sysDns.presetName
                          else if (widget.settings.homeDnsName.isNotEmpty)
                            widget.settings.homeDnsName,
                          if (sysDns != null && sysDns.protocol.isNotEmpty)
                            sysDns.protocol,
                          if (sysDns != null && sysDns.latencyMs > 0)
                            '${sysDns.latencyMs} ms',
                          if (sysDns != null && sysDns.listenAddr.isNotEmpty)
                            sysDns.listenAddr,
                        ].join(' · '),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],

        // Smart Automatic DNS card (Select-First + Probe Button)
        PersepolisColumnCard(
          key: const Key('dns_card_auto'),
          isConnected: dnsActive && activeId == 'auto',
          isStaged: stagedId == 'auto',
          accentColor: c.lapisAccent,
          onTap: () {
            widget.settings.update(
              stagedDnsPresetId: 'auto',
              homeDnsName: autoName.isNotEmpty ? autoName : 'Automatic',
            );
            _notifyStaged(DnsCatalog.automaticEntry.name);
            if (autoName.isEmpty && !_probingAuto) {
              _probeAutoOnly().ignore();
            }
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.auto_awesome_rounded, color: c.lapisAccent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      DnsCatalog.automaticEntry.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  StageStateBadge(
                    isConnected: dnsActive && activeId == 'auto',
                    isStaged: stagedId == 'auto',
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                DnsCatalog.automaticEntry.description,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (autoName.isNotEmpty)
                    Chip(
                      avatar: Icon(
                        Icons.bolt_rounded,
                        size: 16,
                        color: c.emeraldActive,
                      ),
                      label: Text(
                        '$autoName · ${autoProto.isEmpty ? "DoH" : autoProto}${autoLatency > 0 ? " · $autoLatency ms" : ""}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  OutlinedButton.icon(
                    key: const Key('dns_auto_probe_btn'),
                    onPressed: _probingAuto ? null : _probeAutoOnly,
                    icon: _probingAuto
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.radar_rounded, size: 16),
                    label: Text(
                      isFa ? 'سنجش سریع‌ترین سرور' : 'Probe Fastest DNS',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            ChoiceChip(
              label: Text(isFa ? 'همه (${DnsCatalog.builtinProviders.length})' : 'All (${DnsCatalog.builtinProviders.length})'),
              selected: _dnsCategory == null,
              onSelected: (_) => setState(() => _dnsCategory = null),
            ),
            for (final cat in [
              DnsCategory.fastGlobal,
              DnsCategory.privacy,
              DnsCategory.sanctionBypass,
              DnsCategory.ai,
              DnsCategory.gaming,
            ])
              ChoiceChip(
                label: Text(DnsCatalog.categoryLabel(cat)),
                selected: _dnsCategory == cat,
                onSelected: (_) => setState(() => _dnsCategory = cat),
              ),
          ],
        ),
        const SizedBox(height: 10),

        for (final entry in filteredProviders)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: PersepolisColumnCard(
              key: Key('dns_card_${entry.id}'),
              isConnected: dnsActive && activeId == entry.id,
              isStaged: stagedId == entry.id,
              accentColor: c.lapisAccent,
              onTap: () {
                widget.settings.update(
                  stagedDnsPresetId: entry.id,
                  homeDnsName: entry.name,
                  homeDnsServers: entry.resolverSpecs,
                  homeDnsFallbackIps: entry.fallbackIps,
                );
                _notifyStaged(entry.name);
              },
              child: Row(
                children: [
                  Builder(
                    builder: (context) {
                      final badgeBg = Color.alphaBlend(
                        c.lapisAccent.withValues(alpha: 0.16),
                        c.stoneSurface,
                      );
                      final badgeFg = PersianColors.ensureReadable(
                        c.lapisAccent,
                        badgeBg,
                      );
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: badgeBg,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          entry.protocolLabel,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: badgeFg,
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                entry.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                DnsCatalog.categoryLabel(entry.category),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: c.textMuted,
                                ),
                              ),
                            ),
                          ],
                        ),
                        Text(
                          entry.description,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        Text(
                          entry.resolverSpecs.take(2).join(' · '),
                          style: TextStyle(
                            fontSize: 11,
                            color: c.goldAccent,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  StageStateBadge(
                    isConnected: dnsActive && activeId == entry.id,
                    isStaged: stagedId == entry.id,
                  ),
                ],
              ),
            ),
          ),

        // User-saved custom DNS providers
        for (final custom in widget.settings.customDnsProviders)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _CustomSavedDnsTile(
              name: custom['name'] as String? ?? 'Custom',
              servers:
                  (custom['servers'] as List<Object?>?)
                      ?.whereType<String>()
                      .toList() ??
                  const [],
              isConnected:
                  dnsActive &&
                  stagedId == 'custom' &&
                  widget.settings.homeDnsName == (custom['name'] as String?),
              isStaged:
                  stagedId == 'custom' &&
                  widget.settings.homeDnsName == (custom['name'] as String?),
              accentColor: c.lapisAccent,
              onTap: () {
                final name = custom['name'] as String? ?? 'Custom';
                final servers =
                    (custom['servers'] as List<Object?>?)
                        ?.whereType<String>()
                        .toList() ??
                    const <String>[];
                widget.settings.update(
                  stagedDnsPresetId: 'custom',
                  homeDnsName: name,
                  homeDnsServers: servers,
                  homeDnsFallbackIps: servers
                      .where((s) => !s.contains('://'))
                      .toList(),
                );
                _notifyStaged(name);
              },
            ),
          ),

        // Add / Stage Custom DNS Card
        PersepolisColumnCard(
          key: const Key('dns_card_custom'),
          isStaged: stagedId == 'custom',
          isConnected: dnsActive && activeId == 'custom',
          accentColor: c.lapisAccent,
          onTap: () => _showCustomDnsDialog(context),
          child: Row(
            children: [
              Icon(Icons.tune_rounded, color: c.lapisAccent),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      DnsCatalog.customEntry.name,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      DnsCatalog.customEntry.description,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              StageStateBadge(
                isConnected: dnsActive && activeId == 'custom',
                isStaged: stagedId == 'custom',
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _showCustomDnsDialog(BuildContext context) async {
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    _customDnsNameCtrl.text = widget.settings.homeDnsName.isNotEmpty &&
            widget.settings.stagedDnsPresetId == 'custom'
        ? widget.settings.homeDnsName
        : 'Custom DNS';
    _customDnsServersCtrl.text =
        widget.settings.stagedDnsPresetId == 'custom'
        ? widget.settings.homeDnsServers.join(', ')
        : 'https://1.1.1.1/dns-query, 1.0.0.1';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isFa ? 'افزودن DNS سفارشی' : 'Stage Custom DNS'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _customDnsNameCtrl,
              decoration: InputDecoration(
                labelText: isFa ? 'نام پروفایل' : 'Provider Name',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _customDnsServersCtrl,
              decoration: InputDecoration(
                labelText: isFa
                    ? 'سرورها (با کاما جدا کنید)'
                    : 'Servers (comma-separated)',
                hintText: 'https://1.1.1.1/dns-query, tls://1.1.1.1, 8.8.8.8',
              ),
              maxLines: 2,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(AppLocalizations.of(context).cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(isFa ? 'انتخاب (آماده اتصال)' : 'Stage DNS'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final name = _customDnsNameCtrl.text.trim().isEmpty
        ? 'Custom DNS'
        : _customDnsNameCtrl.text.trim();
    final servers = _customDnsServersCtrl.text
        .split(RegExp(r'[\s,;]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (servers.isEmpty) return;

    final saved = List<Map<String, Object?>>.from(
      widget.settings.customDnsProviders,
    );
    final existingIdx = saved.indexWhere((e) => e['name'] == name);
    if (existingIdx >= 0) {
      saved[existingIdx] = {'name': name, 'servers': servers};
    } else {
      saved.add({'name': name, 'servers': servers});
    }
    widget.settings.update(
      stagedDnsPresetId: 'custom',
      homeDnsName: name,
      homeDnsServers: servers,
      homeDnsFallbackIps: servers.where((s) => !s.contains('://')).toList(),
      customDnsProviders: saved,
    );
    _notifyStaged(name);
  }

  // ---------------------------------------------------------------------------
  // 3. PROXY SCROLL (Standard Browser / Extension Proxy + Telegram Proxy)
  // ---------------------------------------------------------------------------
  Widget _buildProxyScroll(BuildContext context) {
    final c = PersianColors.of(context);
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final status = widget.core.status;
    final activeScroll = StagingOrchestrator.activeConnectedScroll(
      status,
      widget.settings,
      androidDnsOnly: widget.androidDnsOnly,
    );
    final isProxyConnected = activeScroll == PersianScrollTab.proxy;
    final isBrowserConnected =
        isProxyConnected && status?.engineMode != 'tg_proxy';
    final isTgConnected =
        isProxyConnected && status?.engineMode == 'tg_proxy';
    final isMobile = Platform.isAndroid || Platform.isIOS;
    final stagedSub = isMobile
        ? 'telegram'
        : widget.settings.stagedProxySubMode;

    final tgStats = status?.telegramProxy ?? _tgStatus?.stats;
    final tgRunning = (tgStats?.running ?? false) || isTgConnected;
    final mtprotoLink = tgStats?.mtprotoLink ?? '';
    final socksLink = tgStats?.socksLink ?? '';
    final tgEntries = <TgProxyEntry>[
      if (_tgStatus != null && _tgStatus!.proxies.isNotEmpty)
        ..._tgStatus!.proxies
      else ...[
        if (mtprotoLink.isNotEmpty)
          TgProxyEntry.fromJson({
            'id': 'primary',
            'label': (tgStats?.fakeTlsActive ?? false)
                ? 'FakeTLS · google.com'
                : 'MTProto (dd)',
            'kind': (tgStats?.fakeTlsActive ?? false) ? 'faketls' : 'padded',
            'tg_link': mtprotoLink,
            'primary': true,
          }),
        if (socksLink.isNotEmpty)
          TgProxyEntry.fromJson({
            'id': 'socks5',
            'label': 'SOCKS5 Relay',
            'kind': 'socks5',
            'tg_link': socksLink,
            'primary': false,
          }),
      ],
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!isMobile) ...[
        // 3A. Standard Browser / Extension Proxy
        PersepolisColumnCard(
          key: const Key('proxy_submode_browser'),
          isConnected: isBrowserConnected,
          isStaged: stagedSub == 'browser_extension',
          accentColor: isBrowserConnected ? c.emeraldActive : c.crimsonAccent,
          onTap: () {
            widget.settings.update(stagedProxySubMode: 'browser_extension');
            _notifyStaged(
              isFa
                  ? 'پروکسی استاندارد مرورگر / افزونه'
                  : 'Standard Browser / Extension Proxy',
            );
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (c.isAchaemenid)
                    AchaemenidSymbolBadge(
                      symbol: AchaemenidSymbol.immortalShield,
                      size: 30,
                      color: c.crimsonAccent,
                      backgroundColor: c.crimsonAccent.withValues(alpha: 0.12),
                      borderColor: c.stoneBorder,
                    )
                  else
                    Icon(Icons.language_rounded, color: c.crimsonAccent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      isFa
                          ? 'پروکسی اختصاصی افزونه مرورگر (Chrome / Firefox)'
                          : 'Browser Extension Proxy (Chrome / Firefox)',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  StageStateBadge(
                    isConnected: isBrowserConnected,
                    isStaged: stagedSub == 'browser_extension',
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                isFa
                    ? 'همگام‌سازی خودکار با افزونه کروم و فایرفاکس روی 127.0.0.1:10810. با قطع اتصال، تنظیمات پروکسی کروم فوراً پاک می‌شود.'
                    : 'Synced single-source-of-truth with Chrome & Firefox extensions (127.0.0.1:10810). Disconnecting or switching immediately clears chrome.proxy.settings.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  Chip(
                    avatar: Icon(
                      (status?.proxyReady ?? false) &&
                              (status?.browserProxyArmed ?? false)
                          ? Icons.sync_rounded
                          : Icons.sync_disabled_rounded,
                      size: 15,
                      color:
                          (status?.proxyReady ?? false) &&
                              (status?.browserProxyArmed ?? false)
                          ? c.emeraldActive
                          : c.textMuted,
                    ),
                    label: Text(
                      (status?.proxyReady ?? false) &&
                              (status?.browserProxyArmed ?? false)
                          ? (isFa
                                ? 'افزونه کروم: مسلح و همگام'
                                : 'Extension Sync: Armed & Active')
                          : (isFa
                                ? 'افزونه کروم: آزاد (بدون پروکسی)'
                                : 'Extension Sync: Disarmed (Direct)'),
                    ),
                  ),
                  Chip(
                    avatar: Icon(
                      Icons.route_rounded,
                      size: 15,
                      color: c.goldAccent,
                    ),
                    label: Text(
                      () {
                        final isProf =
                            widget.settings.stagedVpnEngine == 'profiles' ||
                            (widget.settings.stagedVpnEngine.isEmpty &&
                                status?.engineMode == 'profiles');
                        if (isProf) {
                          final pName =
                              widget.settings.stagedProfileName.isNotEmpty
                              ? widget.settings.stagedProfileName
                              : (status?.activeProfile?.name ?? 'V2Ray / WARP');
                          return isFa
                              ? 'سرور مسیر: $pName'
                              : 'Route: $pName';
                        }
                        final moz =
                            widget.settings.stagedMozillaCountry.isNotEmpty
                            ? widget.settings.stagedMozillaCountry
                            : (status?.selection ?? '');
                        final mozLabel = moz.isEmpty || moz == 'REC'
                            ? (isFa ? 'مکان پیشنهادی (Mozilla)' : 'Mozilla Auto')
                            : 'Mozilla · ${moz.toUpperCase()}';
                        return isFa
                            ? 'سرور مسیر: $mozLabel'
                            : 'Route: $mozLabel';
                      }(),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ],

        // 3B. Telegram Proxy (MTProto FakeTLS + SOCKS5)
        PersepolisColumnCard(
          key: const Key('proxy_submode_telegram'),
          isConnected: isTgConnected,
          isStaged: stagedSub == 'telegram',
          accentColor: isTgConnected ? c.emeraldActive : c.crimsonAccent,
          onTap: () {
            widget.settings.update(stagedProxySubMode: 'telegram');
            _notifyStaged(
              isFa
                  ? 'پروکسی اختصاصی تلگرام (MTProto + SOCKS5)'
                  : 'Telegram Proxy (MTProto + SOCKS5)',
            );
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (c.isAchaemenid)
                    AchaemenidSymbolBadge(
                      symbol: AchaemenidSymbol.simurgh,
                      size: 30,
                      color: isTgConnected ? c.emeraldActive : c.crimsonAccent,
                      backgroundColor: (isTgConnected ? c.emeraldActive : c.crimsonAccent).withValues(alpha: 0.12),
                      borderColor: c.stoneBorder,
                    )
                  else
                    Icon(
                      Icons.send_rounded,
                      color: isTgConnected ? c.emeraldActive : c.crimsonAccent,
                    ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      isFa
                          ? 'پروکسی تلگرام (MTProto FakeTLS + SOCKS5)'
                          : 'Telegram Proxy (MTProto + SOCKS5)',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  StageStateBadge(
                    isConnected: isTgConnected,
                    isStaged: stagedSub == 'telegram',
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                isFa
                    ? 'کافیست روی دکمه زیر بزنید تا سرور پروکسی تلگرام به صورت خودکار روشن شود و مستقیم وارد تلگرام شوید. همچنین می‌توانید چندین پروکسی مختلف بسازید.'
                    : 'Tap the button below to automatically start the local Telegram relay and connect directly inside Telegram. You can also create multiple proxies.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(
                    tgRunning ? Icons.check_circle_rounded : Icons.circle_outlined,
                    size: 14,
                    color: tgRunning ? c.emeraldActive : c.textMuted,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      isFa
                          ? (tgRunning
                                ? 'سرور پروکسی فعال است (${tgEntries.length} پروکسی آماده)'
                                : 'آماده اتصال با یک کلیک (${tgEntries.length} پروکسی)')
                          : (tgRunning
                                ? 'Relay active (${tgEntries.length} proxies ready)'
                                : 'Ready for 1-click connect (${tgEntries.length} proxies)'),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: tgRunning ? c.emeraldActive : c.textMuted,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    key: const Key('tg_add_proxy_btn'),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                    ),
                    onPressed: _rotatingTgSecret
                        ? null
                        : () async {
                            if (!await ensureFreeTgProxyCreateQuota(
                              context,
                              widget.settings,
                              core: widget.core,
                              existingCount: tgEntries
                                  .where((e) => e.kind != 'socks5')
                                  .length,
                            )) {
                              return;
                            }
                            // Alternate between FakeTLS (ee) with fresh SNI and Padded (dd)
                            // so users get diverse working proxies in one tap.
                            final nextType =
                                tgEntries.where((e) => e.kind == 'faketls').length <=
                                    tgEntries.where((e) => e.kind == 'padded').length
                                ? 'ee'
                                : 'dd';
                            await _rotateTgSecret(nextType);
                          },
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: Text(
                      isFa ? 'پروکسی جدید' : 'New Proxy',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              if (tgStats != null && tgStats.lastError.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  tgStats.lastError,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: c.crimsonAccent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              if (tgEntries.where((e) => e.kind != 'socks5').length > 1 ||
                  (!widget.settings.proActive &&
                      tgEntries.where((e) => e.kind != 'socks5').length >
                          AppSettings.maxFreeTgProxies)) ...[
                const SizedBox(height: 6),
                for (var idx = 0; idx < tgEntries.length; idx++) ...[
                  if (idx > 0) const SizedBox(height: 6),
                  Builder(
                    builder: (context) {
                      final mtprotoIdx = tgEntries
                          .take(idx)
                          .where((e) => e.kind != 'socks5')
                          .length;
                      final entryLocked =
                          !widget.settings.proActive &&
                          tgEntries[idx].kind != 'socks5' &&
                          mtprotoIdx >= AppSettings.maxFreeTgProxies;
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: c.stoneElevated.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: entryLocked
                                ? c.goldAccent.withValues(alpha: 0.35)
                                : tgEntries[idx].primary
                                ? c.goldAccent.withValues(alpha: 0.45)
                                : c.stoneBorder.withValues(alpha: 0.65),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              entryLocked
                                  ? Icons.lock_outline_rounded
                                  : tgEntries[idx].kind == 'socks5'
                                  ? Icons.hub_outlined
                                  : Icons.shield_outlined,
                              size: 16,
                              color: entryLocked
                                  ? c.goldAccent
                                  : tgEntries[idx].primary
                                  ? c.goldAccent
                                  : c.lapisAccent,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Builder(
                                builder: (context) {
                                  final entryPort = Uri.tryParse(
                                    tgEntries[idx].tgLink,
                                  )?.queryParameters['port'];
                                  final portSuffix =
                                      (entryPort != null && entryPort.isNotEmpty)
                                      ? ' · :$entryPort'
                                      : '';
                                  return Text(
                                    isFa
                                        ? 'پروکسی ${idx + 1} · ${tgEntries[idx].label}$portSuffix'
                                        : 'Proxy ${idx + 1} · ${tgEntries[idx].label}$portSuffix',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.2,
                                      fontWeight: FontWeight.w700,
                                      color: entryLocked ? c.textMuted : c.textPrimary,
                                    ),
                                  );
                                },
                              ),
                            ),
                            if (entryLocked)
                              Builder(
                                builder: (context) {
                                  final proBg = Color.alphaBlend(
                                    c.goldAccent.withValues(alpha: 0.16),
                                    c.stoneElevated,
                                  );
                                  final proFg = PersianColors.ensureReadable(
                                    c.goldAccent,
                                    proBg,
                                  );
                                  return Container(
                                    margin: const EdgeInsetsDirectional.only(end: 6),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: proBg,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      'PRO',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w900,
                                        color: proFg,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              iconSize: 16,
                              tooltip: isFa ? 'کپی لینک' : 'Copy link',
                              onPressed: () async {
                                if (tgEntries[idx].kind != 'socks5' &&
                                    !await ensureFreeTgProxyUseAllowed(
                                      context,
                                      widget.settings,
                                      core: widget.core,
                                      index: mtprotoIdx,
                                    )) {
                                  return;
                                }
                                await Clipboard.setData(
                                  ClipboardData(text: tgEntries[idx].tgLink),
                                );
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      AppLocalizations.of(context).saved,
                                    ),
                                    behavior: SnackBarBehavior.floating,
                                  ),
                                );
                              },
                              icon: Icon(Icons.copy_rounded, color: c.textMuted),
                            ),
                            if (!tgEntries[idx].primary &&
                                tgEntries[idx].secret.isNotEmpty)
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                iconSize: 16,
                                tooltip: isFa ? 'حذف' : 'Remove',
                                onPressed: _rotatingTgSecret
                                    ? null
                                    : () => _rotateTgSecret(
                                        'ee',
                                        deleteSecret: tgEntries[idx].secret,
                                      ),
                                icon: Icon(
                                  Icons.close_rounded,
                                  color: c.textMuted,
                                ),
                              ),
                            const SizedBox(width: 2),
                            FilledButton.tonal(
                              key: Key('tg_entry_connect_$idx'),
                              style: FilledButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              onPressed: _connectingTg
                                  ? null
                                  : () async {
                                      if (tgEntries[idx].kind != 'socks5' &&
                                          !await ensureFreeTgProxyUseAllowed(
                                            context,
                                            widget.settings,
                                            core: widget.core,
                                            index: mtprotoIdx,
                                          )) {
                                        return;
                                      }
                                      if (!mounted) return;
                                      await _connectAndOpenTgProxy(
                                        customLink: tgEntries[idx].tgLink,
                                        entrySecret: tgEntries[idx].secret,
                                      );
                                    },
                              child: Text(
                                entryLocked
                                    ? 'Pro'
                                    : (isFa ? 'اتصال' : 'Connect'),
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ],
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: Builder(
                  builder: (context) {
                    final btnBg = tgRunning
                        ? c.emeraldActive
                        : (c.isAchaemenid ? c.goldAccent : c.lapisAccent);
                    final btnFg = PersianColors.contrastForeground(btnBg);
                    return FilledButton.icon(
                      key: const Key('tg_open_direct_btn'),
                      style: FilledButton.styleFrom(
                        backgroundColor: btnBg,
                        foregroundColor: btnFg,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: _connectingTg
                          ? null
                          : () => _connectAndOpenTgProxy(),
                      icon: Icon(
                        _connectingTg
                            ? Icons.hourglass_top_rounded
                            : Icons.send_rounded,
                        size: 18,
                      ),
                      label: Text(
                        _connectingTg
                            ? (isFa
                                  ? 'در حال راه‌اندازی و باز کردن تلگرام...'
                                  : 'Starting & opening Telegram...')
                            : (isFa
                                  ? 'ساخت و اتصال مستقیم در تلگرام'
                                  : 'Build & Connect in Telegram'),
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DisconnectFirstBanner extends StatelessWidget {
  const _DisconnectFirstBanner({
    required this.activeTab,
    required this.stagedTab,
  });

  final PersianScrollTab activeTab;
  final PersianScrollTab stagedTab;

  @override
  Widget build(BuildContext context) {
    final c = PersianColors.of(context);
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    String label(PersianScrollTab t) => switch (t) {
      PersianScrollTab.vpn => 'VPN',
      PersianScrollTab.dns => 'DNS',
      PersianScrollTab.proxy => 'Proxy',
    };
    return Container(
      key: const Key('disconnect_first_banner'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: c.goldAccent.withValues(alpha: c.isDark ? 0.16 : 0.14),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.goldAccent, width: 1.2),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, color: c.goldAccent, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              isFa
                  ? 'در حال حاضر ${label(activeTab)} متصل است. هدف جدید (${label(stagedTab)}) آماده شد — برای تغییر، ابتدا دکمه خاموش/روشن بالا را بزنید تا قطع شود.'
                  : 'Connected via ${label(activeTab)}. New target staged (${label(stagedTab)}) — press the top Power button to disconnect first.',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: c.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, required this.ink});

  final String title;
  final Color ink;

  @override
  Widget build(BuildContext context) => Text(
    title,
    style: TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w800,
      letterSpacing: 0.4,
      color: ink,
    ),
  );
}

class _VpnProfileTile extends StatelessWidget {
  const _VpnProfileTile({
    required this.profile,
    required this.isConnected,
    required this.isStaged,
    required this.onTap,
  });

  final VpnProfile profile;
  final bool isConnected;
  final bool isStaged;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = PersianColors.of(context);
    return PersepolisColumnCard(
      isConnected: isConnected,
      isStaged: isStaged,
      onTap: onTap,
      child: Row(
        children: [
          ProfileFlagBadge(
            countryCode: profile.countryCode,
            name: profile.name,
            protocol: profile.protocol,
            width: 28,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  profile.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(
                  '${profile.protocol.toUpperCase()} · ${profile.server}:${profile.port}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          if (profile.latencyMs > 0)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(
                '${profile.latencyMs} ms',
                style: TextStyle(
                  color: c.emeraldActive,
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                ),
              ),
            ),
          StageStateBadge(isConnected: isConnected, isStaged: isStaged),
        ],
      ),
    );
  }
}

class _CustomSavedDnsTile extends StatelessWidget {
  const _CustomSavedDnsTile({
    required this.name,
    required this.servers,
    required this.isConnected,
    required this.isStaged,
    required this.accentColor,
    required this.onTap,
  });

  final String name;
  final List<String> servers;
  final bool isConnected;
  final bool isStaged;
  final Color accentColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => PersepolisColumnCard(
    isConnected: isConnected,
    isStaged: isStaged,
    accentColor: accentColor,
    onTap: onTap,
    child: Row(
      children: [
        Icon(Icons.dns_rounded, color: accentColor, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              Text(
                servers.join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        StageStateBadge(isConnected: isConnected, isStaged: isStaged),
      ],
    ),
  );
}

String _localizedCountry(BuildContext context, String code, String fallback) {
  final lang = Localizations.localeOf(context).languageCode;
  final upper = code.toUpperCase();
  return localCountryNames[lang]?[upper] ??
      countryNames[upper] ??
      (fallback.isNotEmpty ? fallback : upper);
}
