import 'pro_page.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_info.dart';
import '../app_settings.dart';
import '../core/android_core.dart';
import '../core/core_api.dart';
import '../core/core_controller.dart';
import '../core/models.dart';
import '../core/ports.dart';
import '../core/tun_service.dart';
import '../desktop/desktop_bridge.dart';
import '../l10n/app_localizations.dart';
import '../mobile/connection_doctor.dart';
import '../mobile/dns_catalog.dart';
import '../mobile/mobile_strings.dart';
import '../platform.dart';
import 'achaemenid_symbols.dart';
import 'app_tour_anchor.dart';
import 'bypass_apps_page.dart';
import 'connection_mode.dart';
import 'feature_guide_page.dart';
import 'format.dart';
import 'multi_engine_sections.dart';
import 'persian_theme_widgets.dart';
import 'port_dialog.dart';
import 'relay_test_dialog.dart';
import 'welcome_page.dart';
import 'widgets.dart';

/// The program file the user picks in the system's open dialog (title, the
/// kind of file); tests replace it.
Future<String?> Function(String title, String label) pickProgramFile = (
  title,
  label,
) => DesktopBridge.pickProgram(title: title, label: label);

/// The DNS presets: legacy dashboard presets merged with the consolidated SmartDNS catalog.
final Map<String, List<String>> _dnsPresets = () {
  final out = <String, List<String>>{
    'system': const [],
    'auto': const [
      'https://1.1.1.1/dns-query',
      'https://8.8.8.8/dns-query',
      'https://9.9.9.9/dns-query',
    ],
  };
  for (final e in DnsCatalog.builtinProviders) {
    out[e.id] = e.resolverSpecs;
  }
  const legacy = <String, List<String>>{
    'cloudflare': ['https://1.1.1.1/dns-query', 'https://1.0.0.1/dns-query'],
    'google': ['https://8.8.8.8/dns-query', 'https://8.8.4.4/dns-query'],
    'quad9': ['https://9.9.9.9/dns-query', 'https://149.112.112.112/dns-query'],
    'cloudflare_dot': ['tls://1.1.1.1', 'tls://1.0.0.1'],
    'opendns': ['208.67.222.222', '208.67.220.220'],
    'cleanbrowsing': ['185.228.168.9', '185.228.169.9'],
    'shecan': ['178.22.122.100', '185.51.200.2'],
    'electro': ['78.157.42.100', '78.157.42.101'],
    'begzar': ['185.55.226.26', '185.55.225.25'],
    'radar_game': ['10.202.10.10'],
  };
  for (final e in legacy.entries) {
    out.putIfAbsent(e.key, () => e.value);
  }
  return out;
}();

const _legacyDnsSpecs = <String, List<String>>{
  'cloudflare': ['https://1.1.1.1/dns-query', 'https://1.0.0.1/dns-query'],
  'google': ['https://8.8.8.8/dns-query', 'https://8.8.4.4/dns-query'],
  'quad9': ['https://9.9.9.9/dns-query', 'https://149.112.112.112/dns-query'],
  'cloudflare_dot': ['tls://1.1.1.1', 'tls://1.0.0.1'],
  'opendns': ['208.67.222.222', '208.67.220.220'],
  'cleanbrowsing': ['185.228.168.9', '185.228.169.9'],
  'shecan': ['178.22.122.100', '185.51.200.2'],
  'electro': ['78.157.42.100', '78.157.42.101'],
  'begzar': ['185.55.226.26', '185.55.225.25'],
  'radar_game': ['10.202.10.10'],
};

bool _validDnsServer(String server) {
  try {
    final separator = server.indexOf('://');
    if (separator >= 0) {
      final scheme = server.substring(0, separator).toLowerCase();
      if (!const {'https', 'tls', 'udp', 'tcp'}.contains(scheme)) return false;
      final uri = Uri.tryParse(server);
      if (uri == null ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty ||
          (uri.hasPort && (uri.port < 1 || uri.port > 65535))) {
        return false;
      }
      if (scheme == 'udp' || scheme == 'tcp') {
        return InternetAddress.tryParse(uri.host) != null &&
            uri.path.isEmpty &&
            !uri.hasQuery &&
            !uri.hasFragment;
      }
      return scheme != 'tls' ||
          (uri.path.isEmpty && !uri.hasQuery && !uri.hasFragment);
    }

    if (InternetAddress.tryParse(server) != null) return true;
    final bracketed = RegExp(r'^\[([^\]]+)\](?::(\d+))?$').firstMatch(server);
    if (bracketed != null) {
      final address = InternetAddress.tryParse(bracketed.group(1)!);
      final port = bracketed.group(2);
      return address?.type == InternetAddressType.IPv6 &&
          (port == null || _validDnsPort(port));
    }
    final hostPort = RegExp(r'^([^:]+):(\d+)$').firstMatch(server);
    if (hostPort == null ||
        InternetAddress.tryParse(hostPort.group(1)!) == null) {
      return false;
    }
    return _validDnsPort(hostPort.group(2)!);
  } on FormatException {
    return false;
  }
}

bool _validDnsPort(String value) {
  final port = int.tryParse(value);
  return port != null && port >= 1 && port <= 65535;
}

/// The app's preferences and the core's settings (config.json, edited
/// through the API so that every field the app does not show is kept).
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.core,
    required this.settings,
    this.section,
    this.opening,
    this.onOpenAccounts,
    this.onOpenLogs,
    this.onOpenAbout,
  });

  final CoreController core;
  final AppSettings settings;

  final VoidCallback? onOpenAccounts;

  /// Opens the logs, which the computer's side menu has too: a row beside
  /// Advanced, which would otherwise stand alone.
  final VoidCallback? onOpenLogs;

  final VoidCallback? onOpenAbout;

  /// The section open at first, with the way back to the list (the
  /// computer's home page opens Connection).
  final SettingsSection? opening;

  /// Shows only this section, on a page of its own (Android's settings).
  final SettingsSection? section;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

/// The groups of settings, each on its own page.
enum SettingsSection {
  general,
  protocols,
  telegramProxy,
  connection,
  relay,
  upstreamProxy,
  fragment,
  autoPilot,
  dns,
  routing,
  tun,
  extension,
  advanced,
  guide,
}

/// A section's icon and name.
typedef SettingsEntry = (SettingsSection, IconData, String);

/// The sections in the order a computer's list shows them, by group with its
/// title; TUN settings where the computer has the TUN mode ([tun]). Servers,
/// accounts, logs, and About are in the side menu there; the phone's list has
/// them among these groups.
List<(String, List<SettingsEntry>)> settingsGroups(
  AppLocalizations l, {
  bool tun = false,
}) {
  return [
    (
      l.sectionGeneral,
      [
        (SettingsSection.general, Icons.tune_rounded, l.sectionGeneral),
        (SettingsSection.connection, Icons.computer_rounded, l.sectionConnection),
        (SettingsSection.routing, Icons.alt_route_rounded, l.sectionRouting),
        (SettingsSection.dns, Icons.dns_rounded, l.sectionDns),
        if (tun) (SettingsSection.tun, Icons.vpn_lock_rounded, l.sectionTun),
      ],
    ),
    (
      l.sectionBypass,
      [
        (SettingsSection.relay, Icons.cloud_outlined, l.apiRelay),
        (SettingsSection.fragment, Icons.content_cut_rounded, l.tlsFragment),
        (SettingsSection.upstreamProxy, Icons.lan_outlined, l.upstreamProxy),
      ],
    ),
    // The app's port, the browser extension, and the web dashboard: computers only.
    if (!Platform.isAndroid && !Platform.isIOS)
      (
        l.groupApp,
        [
          (
            SettingsSection.extension,
            Icons.extension_rounded,
            _ExtensionL10n.ofLang(l.localeName).title,
          ),
          (SettingsSection.advanced, Icons.build_outlined, l.sectionAdvanced),
        ],
      ),
  ];
}

/// Maps each Settings section to its curated 2,500-year Achaemenid / Shahnameh emblem.
AchaemenidSymbol symbolForSettingsSection(SettingsSection section) =>
    switch (section) {
      SettingsSection.general => AchaemenidSymbol.lotusRosette,
      SettingsSection.protocols => AchaemenidSymbol.derafsh,
      SettingsSection.telegramProxy => AchaemenidSymbol.royalMessenger,
      SettingsSection.connection => AchaemenidSymbol.immortalShield,
      SettingsSection.relay => AchaemenidSymbol.simurgh,
      SettingsSection.upstreamProxy => AchaemenidSymbol.khajuBridge,
      SettingsSection.fragment => AchaemenidSymbol.zahhak,
      SettingsSection.autoPilot => AchaemenidSymbol.arash,
      SettingsSection.dns => AchaemenidSymbol.jamshidCup,
      SettingsSection.routing => AchaemenidSymbol.compassAstrolabe,
      SettingsSection.tun => AchaemenidSymbol.qanatTunnel,
      SettingsSection.extension => AchaemenidSymbol.persepolisGate,
      SettingsSection.advanced => AchaemenidSymbol.goldenGearRosette,
      SettingsSection.guide => AchaemenidSymbol.scrollParchment,
    };

/// A group in a list of settings: its title over a carved Persepolis stone tablet
/// (in Achaemenid mode) or crisp card (in Original IceDragon mode).
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, required this.title, required this.tiles});

  final String title;
  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = PersianColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(8, 20, 8, 8),
          child: Row(
            children: [
              if (p.isAchaemenid) ...[
                AchaemenidSymbolIcon(
                  symbol: AchaemenidSymbol.lotusRosette,
                  size: 16,
                  color: p.goldAccent,
                  accentColor: p.bronzeAccent,
                ),
                const SizedBox(width: 7),
              ],
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: p.isAchaemenid
                        ? p.goldAccent
                        : theme.colorScheme.primary,
                    fontWeight: p.isAchaemenid ? FontWeight.w700 : null,
                    letterSpacing: p.isAchaemenid ? 0.5 : null,
                  ),
                ),
              ),
            ],
          ),
        ),
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              if (p.isAchaemenid)
                SizedBox(
                  height: 5,
                  width: double.infinity,
                  child: CustomPaint(
                    painter: PersepolisMerlonFriezePainter(
                      color: p.goldAccent.withValues(alpha: 0.30),
                      inverted: true,
                    ),
                  ),
                ),
              for (var i = 0; i < tiles.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    indent: p.isAchaemenid ? 64 : 56,
                    color: p.isAchaemenid
                        ? p.stoneBorder.withValues(alpha: 0.5)
                        : null,
                  ),
                tiles[i],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _SettingsPageState extends State<SettingsPage> {
  /// The section shown; null for the list of sections.
  late SettingsSection? _open = widget.section ?? widget.opening;

  /// The core's config.json as raw JSON; null until read.
  Map<String, Object?>? _config;
  bool _saving = false;
  String? _dnsPreset;

  CoreController get _core => widget.core;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final config = await _core.settings();
      if (mounted) setState(() => _config = config);
    } on CoreApiException catch (e) {
      if (mounted) showError(context, e.message);
    } on CoreUnavailable {
      // The shell shows the problem.
    }
  }

  /// A value at [path] in the config, such as ['proxy', 'transport'].
  Object? _get(List<String> path) {
    Object? node = _config;
    for (final key in path) {
      if (node is! Map<String, Object?>) return null;
      node = node[key];
    }
    return node;
  }

  String _str(List<String> path) => _get(path) as String? ?? '';

  bool _bool(List<String> path) => _get(path) == true;

  List<String> _list(List<String> path) => [
    for (final v in (_get(path) as List<Object?>? ?? const [])) '$v',
  ];

  /// Saves [values] (path → value) through the core and reads the config
  /// again; true when the core accepted it.
  Future<bool> _save(Map<List<String>, Object?> values) async {
    setState(() => _saving = true);
    final ok = await runShowingErrors(
      context,
      () => _core.editSettings((config) {
        values.forEach((path, value) {
          var node = config;
          for (final key in path.take(path.length - 1)) {
            node = switch (node[key]) {
              final Map<String, Object?> m => m,
              _ => node[key] = <String, Object?>{},
            };
          }
          node[path.last] = value;
        });
      }),
    );
    if (!mounted) return ok;
    setState(() => _saving = false);
    if (ok) {
      await _load();
      if (mounted) _toast(AppLocalizations.of(context).saved);
    }
    return ok;
  }

  void _toast(String text) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(text),
      behavior: SnackBarBehavior.floating,
      width: 320,
      duration: const Duration(seconds: 2),
    ),
  );

  /// Removes the TUN service; in TUN mode the core first goes back to proxy
  /// only, so the computer is not left without its connection mode.
  Future<void> _removeTunService() async {
    final l = AppLocalizations.of(context);
    if (_core.status?.tunMode ?? false) {
      if (!await runShowingErrors(
        context,
        () => _core.setSystemProxy('clear'),
      )) {
        return;
      }
    }
    final result = await _core.removeTunService(prompt: l.tunRemovePrompt);
    if (!mounted) return;
    switch (result) {
      case TunServiceDone():
        showError(context, l.tunServiceRemoved);
      case TunServiceCancelled():
        break;
      case TunServiceFailed(:final error):
        showError(context, l.tunRemoveFailed(error));
    }
  }

  Future<void> _changePort(
    String listen,
    Future<void> Function(int port) apply,
  ) async {
    final port = await showPortDialog(context, current: listen);
    if (port == null || !mounted) return;
    final ok = await runShowingErrors(context, () => apply(port));
    if (!mounted || !ok) return;
    // A moved API answers at its new address after a moment.
    await Future<void>.delayed(const Duration(seconds: 1));
    await _load();
    if (mounted) _toast(AppLocalizations.of(context).saved);
  }

  /// Android changes only the UI language. Desktop also offers the routing
  /// most of its speakers want (Persian: Iran, Chinese: China, Russian: Russia).
  Future<void> _pickLanguage(String language) async {
    widget.settings.update(language: language);
    if (Platform.isAndroid) return;
    final region = AppSettings.regionForLanguage(language);
    if (region == null ||
        (_bool(['routing', 'enabled']) &&
            _str(['routing', 'region']) == region)) {
      return;
    }
    // Let the page rebuild in the new language first.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (!mounted) return;
    final l = AppLocalizations.of(context);
    final country = regionName(l, region);
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.alt_route_rounded),
        title: Text(l.routingSuggestTitle(country)),
        content: SizedBox(
          width: 380,
          child: Text(l.routingSuggestBody(country)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l.notNow),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.yes),
          ),
        ],
      ),
    );
    if (yes == true && mounted) {
      await _save({
        ['routing', 'enabled']: true,
        ['routing', 'region']: region,
      });
    }
  }

  /// The TUN settings have something to show: the programs that skip the
  /// VPN (Windows and Linux).
  bool get _hasTunSection {
    final status = _core.status;
    return (status?.tunSupported ?? false) &&
        (status?.tun?.programsSupported ?? false);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final s = widget.settings;
    final groups = settingsGroups(l, tun: _hasTunSection);
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final extraEntries = <SettingsEntry>[
      (
        SettingsSection.protocols,
        Icons.hub_rounded,
        isFa ? 'پروتکل‌های V2Ray و VPN' : 'V2Ray & Multi-VPN',
      ),
      (
        SettingsSection.telegramProxy,
        Icons.send_rounded,
        isFa ? 'پروکسی تلگرام (MTProto)' : 'Telegram Proxy',
      ),
      (
        SettingsSection.autoPilot,
        Icons.auto_mode_rounded,
        isFa ? 'اتوپایلت و SmartDNS' : 'Auto-Pilot & SmartDNS',
      ),
      (
        SettingsSection.guide,
        Icons.menu_book_rounded,
        isFa ? 'راهنمای قابلیت‌ها' : 'Features & Guide',
      ),
    ];
    final sections = [
      for (final group in groups) ...group.$2,
      ...extraEntries,
    ];
    // A page of its own shows its section. The TUN mode went away (another
    // core): back to the list.
    final open =
        widget.section ?? (sections.any((e) => e.$1 == _open) ? _open : null);
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        if (open == null) {
          final onOpenAccounts = widget.onOpenAccounts;
          final onOpenLogs = widget.onOpenLogs;
          final onOpenAbout = widget.onOpenAbout;
          final p = PersianColors.of(context);
          Widget row(
            IconData icon,
            String name,
            VoidCallback onTap, {
            bool isNew = false,
            AchaemenidSymbol? symbol,
          }) =>
              ListTile(
                leading: p.isAchaemenid && symbol != null
                    ? AchaemenidSymbolBadge(
                        symbol: symbol,
                        size: 36,
                        color: p.goldAccent,
                        backgroundColor: p.goldAccent.withValues(alpha: 0.11),
                        borderColor: p.stoneBorder,
                      )
                    : Icon(icon),
                title: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (isNew) ...[
                      const SizedBox(width: 8),
                      const _NewBadge(),
                    ],
                  ],
                ),
                // Mirrors itself in right-to-left languages.
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  color: p.isAchaemenid ? p.bronzeAccent : null,
                ),
                onTap: onTap,
              );
          return ListView(
            padding: pagePadding(context),
            children: [
              PageTitle(l.settingsTitle),
              for (final (title, entries) in groups)
                SettingsGroup(
                  title: title,
                  tiles: [
                    for (final (section, icon, name) in entries)
                      row(
                        icon,
                        name,
                        () => setState(() => _open = section),
                        isNew: section == SettingsSection.extension,
                        symbol: symbolForSettingsSection(section),
                      ),
                    if (onOpenAccounts != null &&
                        entries.last.$1 == SettingsSection.advanced)
                      row(
                        Icons.people_outline_rounded,
                        l.navAccounts,
                        onOpenAccounts,
                        symbol: AchaemenidSymbol.cyrusCylinder,
                      ),
                    if (onOpenLogs != null &&
                        entries.last.$1 == SettingsSection.advanced)
                      row(
                        Icons.receipt_long_outlined,
                        l.navLogs,
                        onOpenLogs,
                        symbol: AchaemenidSymbol.cuneiform,
                      ),
                    if (onOpenAbout != null &&
                        entries.last.$1 == SettingsSection.advanced)
                      row(
                        Icons.info_outline_rounded,
                        l.navAbout,
                        onOpenAbout,
                        symbol: AchaemenidSymbol.shirdal,
                      ),
                  ],
                ),
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(8, 20, 8, 8),
                child: Row(
                  children: [
                    if (p.isAchaemenid) ...[
                      AchaemenidSymbolIcon(
                        symbol: AchaemenidSymbol.lotusRosette,
                        size: 16,
                        color: p.goldAccent,
                        accentColor: p.bronzeAccent,
                      ),
                      const SizedBox(width: 7),
                    ],
                    Expanded(
                      child: Text(
                        isFa
                            ? 'ابزارهای چندپروتکلی و تلگرام'
                            : 'Multi-Protocol & Telegram Tools',
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: p.isAchaemenid
                              ? p.goldAccent
                              : Theme.of(context).colorScheme.primary,
                          fontWeight: p.isAchaemenid ? FontWeight.w700 : null,
                          letterSpacing: p.isAchaemenid ? 0.5 : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Card(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    if (p.isAchaemenid)
                      SizedBox(
                        height: 5,
                        width: double.infinity,
                        child: CustomPaint(
                          painter: PersepolisMerlonFriezePainter(
                            color: p.goldAccent.withValues(alpha: 0.30),
                            inverted: true,
                          ),
                        ),
                      ),
                    for (var i = 0; i < extraEntries.length; i++) ...[
                      if (i > 0)
                        Divider(
                          height: 1,
                          indent: p.isAchaemenid ? 64 : 56,
                          color: p.isAchaemenid
                              ? p.stoneBorder.withValues(alpha: 0.5)
                              : null,
                        ),
                      row(
                        extraEntries[i].$2,
                        extraEntries[i].$3,
                        () => setState(() => _open = extraEntries[i].$1),
                        isNew: true,
                        symbol: symbolForSettingsSection(extraEntries[i].$1),
                      ),
                    ],
                    Divider(
                      height: 1,
                      indent: p.isAchaemenid ? 64 : 56,
                      color: p.isAchaemenid
                          ? p.stoneBorder.withValues(alpha: 0.5)
                          : null,
                    ),
                    KeyedSubtree(
                      key: const Key('settings_tutorial_tile'),
                      child: row(
                        Icons.school_rounded,
                        isFa
                            ? 'آموزش گام‌به‌گام برنامه'
                            : 'App Tutorial (Step-by-Step)',
                        () {
                          if (AppTourController.hasHost) {
                            AppTourController.requestReplay();
                          } else {
                            showInteractiveAppTour(
                              context,
                              core: _core,
                              settings: s,
                            );
                          }
                        },
                        isNew: true,
                        symbol: AchaemenidSymbol.mithraTorch,
                      ),
                    ),
                  ],
                ),
              ),
              if (Platform.isAndroid)
                SettingsGroup(
                  title: Localizations.localeOf(context).languageCode == 'fa'
                      ? 'ارتباط و پشتیبانی'
                      : 'Community',
                  tiles: [
                    ListTile(
                      leading: const Icon(Icons.send_rounded),
                      title: Text(
                        Localizations.localeOf(context).languageCode == 'fa'
                            ? 'کانال تلگرام'
                            : 'Telegram Channel',
                      ),
                      subtitle: const Text(telegramChannelHandle),
                      trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                      onTap: () => openLink(context, telegramChannelUrl),
                    ),
                  ],
                ),
            ],
          );
        }
        final fixed = widget.section != null;
        // A page of its own has the title in its top bar.
        final title = fixed ? '' : sections.firstWhere((e) => e.$1 == open).$3;
        final page = ListView(
          padding: fixed
              ? pagePadding(context)
              : const EdgeInsets.fromLTRB(20, 16, 28, 28),
          children: [
            if (!fixed)
              Row(
                children: [
                  IconButton(
                    tooltip: MaterialLocalizations.of(context)
                        .backButtonTooltip,
                    icon: const BackButtonIcon(),
                    onPressed: () => setState(() => _open = null),
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.headlineSmall,
                    ),
                  ),
                  if (open == SettingsSection.extension) ...[
                    const SizedBox(width: 8),
                    const _NewBadge(),
                  ],
                ],
              ),
            if (!fixed) const SizedBox(height: 16),
            if (open == SettingsSection.general)
              _general(l, s)
            else if (open == SettingsSection.guide)
              const FeatureGuidePage(embedded: true)
            else if (_config == null)
              const LinearProgressIndicator()
            else
              switch (open) {
                SettingsSection.protocols => ProtocolsSettingsPanel(
                  core: _core,
                  config: _config!,
                  onSaveConfig: _save,
                  settings: widget.settings,
                ),
                SettingsSection.telegramProxy => TelegramProxySettingsPanel(
                  core: _core,
                  config: _config!,
                  onSaveConfig: _save,
                  settings: widget.settings,
                ),
                SettingsSection.autoPilot => AutoPilotSmartDnsPanel(
                  core: _core,
                  config: _config!,
                  onSaveConfig: _save,
                ),
                SettingsSection.connection => _connection(l),
                SettingsSection.relay => _bypass(l),
                SettingsSection.upstreamProxy => _upstreamProxy(l),
                SettingsSection.fragment => _fragment(l),
                SettingsSection.routing => _routing(l),
                SettingsSection.tun => _tun(l),
                SettingsSection.dns => _dns(l),
                SettingsSection.extension => _extension(l),
                _ => _advanced(l),
              },
          ],
        );
        if (fixed) return page;
        // Esc goes back to the list of sections, like the back arrow.
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                setState(() => _open = null),
          },
          child: Focus(autofocus: true, child: page),
        );
      },
    );
  }

  Widget _general(AppLocalizations l, AppSettings s) {
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    return Panel(
      title: l.sectionGeneral,
      icon: Icons.tune_rounded,
      symbol: AchaemenidSymbol.faravahar,
      child: Column(
        children: [
          _Choice<String>(
            icon: Icons.translate_rounded,
            title: l.language,
            value: s.language,
            onChanged: _pickLanguage,
            options: [
              ('', l.languageSystem, null),
              for (final code in AppSettings.supportedLanguages)
                (code, languageNames[code]!, languageStyle(code)),
            ],
          ),
          _Choice<AppDesignTheme>(
            key: const Key('design_theme_choice'),
            icon: Icons.account_balance_outlined,
            title: isFa ? 'سبک طراحی برنامه' : 'Visual Design Style',
            value: s.designTheme,
            onChanged: (v) => s.update(designTheme: v),
            options: [
              (
                AppDesignTheme.achaemenid,
                isFa
                    ? 'ایران باستان و شاهنامه — ۲۵۰۰ ساله (پیش‌فرض)'
                    : 'Ancient Persia & Shahnameh — 2,500y (Default)',
                null,
              ),
              (
                AppDesignTheme.original,
                isFa
                    ? 'طرح کلاسیک (اختیاری)'
                    : 'Classic Modern (Optional)',
                null,
              ),
            ],
          ),
          _Choice<AppThemeStyle>(
            icon: Icons.palette_outlined,
            title: MobileStrings.of(context).themeStyleTitle,
            value: s.themeStyle,
            onChanged: (v) {
              s.update(
                themeStyle: v,
                themeMode: switch (v) {
                  AppThemeStyle.aurora => ThemeMode.dark,
                  AppThemeStyle.dark => ThemeMode.dark,
                  AppThemeStyle.light => ThemeMode.light,
                },
              );
            },
            options: [
              (
                AppThemeStyle.aurora,
                s.designTheme == AppDesignTheme.achaemenid
                    ? (isFa ? 'بازالت شب تخت‌جمشید (آرامش چشم)' : 'Persepolis Night Basalt')
                    : MobileStrings.of(context).themeAurora,
                null,
              ),
              (
                AppThemeStyle.dark,
                s.designTheme == AppDesignTheme.achaemenid
                    ? (isFa ? 'سنگ تیره پاسارگاد' : 'Pasargadae Deep Stone')
                    : MobileStrings.of(context).themeClassicDark,
                null,
              ),
              (
                AppThemeStyle.light,
                s.designTheme == AppDesignTheme.achaemenid
                    ? (isFa ? 'تراورتن مات روز (ضدخستگی)' : 'Warm Matte Travertine')
                    : MobileStrings.of(context).themeCrispLight,
                null,
              ),
            ],
          ),
        _Choice<ThemeMode>(
          icon: Icons.brightness_6_outlined,
          title: l.theme,
          value: s.themeMode,
          onChanged: (v) => s.update(themeMode: v),
          options: [
            (ThemeMode.system, l.themeSystem, null),
            (ThemeMode.light, l.themeLight, null),
            (ThemeMode.dark, l.themeDark, null),
          ],
        ),
        if (!Platform.isAndroid)
          _Choice<CloseAction>(
            icon: Icons.close_rounded,
            title: l.closeBehavior,
            value: s.closeAction,
            onChanged: (v) => s.update(closeAction: v),
            options: [
              (CloseAction.ask, l.closeAsk, null),
              (CloseAction.tray, l.closeTray, null),
              (CloseAction.quit, l.closeQuit, null),
            ],
          ),
        _Row(
          icon: Icons.visibility_outlined,
          label: l.showPublicIp,
          child: Switch(
            value: s.showPublicIp,
            onChanged: (v) => s.update(showPublicIp: v),
          ),
        ),
        if (Platform.isAndroid)
          ValueListenableBuilder(
            valueListenable: AndroidCore.showSpeed,
            builder: (context, on, _) => _Row(
              icon: Icons.speed_rounded,
              label: l.speedInNotification,
              child: Switch(
                value: on,
                onChanged: (v) => runShowingErrors(
                  context,
                  () => AndroidCore.setShowSpeed(v),
                ),
              ),
            ),
          ),
        _Row(
          icon: Icons.show_chart_rounded,
          label: MobileStrings.of(context).showSpeedChartLabel,
          child: Switch(
            value: s.showSpeedChart,
            onChanged: (v) => s.update(showSpeedChart: v),
          ),
        ),
        _Row(
          icon: Icons.school_outlined,
          label: Localizations.localeOf(context).languageCode == 'fa'
              ? 'آموزش تصویری تمام بخش‌های برنامه'
              : MobileStrings.of(context).appTourTitle,
          child: FilledButton.tonalIcon(
            key: const Key('general_tutorial_btn'),
            onPressed: () {
              if (AppTourController.hasHost) {
                AppTourController.requestReplay();
              } else {
                showInteractiveAppTour(
                  context,
                  core: widget.core,
                  settings: s,
                );
              }
            },
            icon: const Icon(Icons.play_circle_outline_rounded, size: 17),
            label: Text(
              Localizations.localeOf(context).languageCode == 'fa'
                  ? 'مشاهده آموزش'
                  : 'Watch Tutorial',
            ),
          ),
        ),
        if (Platform.isWindows || Platform.isLinux || Platform.isMacOS)
          _Row(
            icon: Icons.power_settings_new_rounded,
            label: l.startOnBoot,
            child: Switch(
              value: s.autostart,
              onChanged: (v) => s.update(autostart: v),
            ),
          ),
        // Only with the start at sign-in: dimmed without it.
        if (Platform.isWindows || Platform.isLinux || Platform.isMacOS)
          Opacity(
            opacity: s.autostart ? 1 : 0.5,
            child: _Row(
              icon: Icons.link_rounded,
              label: l.connectOnStartup,
              child: Switch(
                value: s.autoConnect,
                onChanged: s.autostart ? (v) => s.update(autoConnect: v) : null,
              ),
            ),
          ),
      ],
    ),
  );
  }

  Widget _connection(AppLocalizations l) {
    final status = _core.status;
    final proxyListen = _str(['proxy', 'listen']);
    final port = portOf(proxyListen) ?? 10810;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // How the app reaches Mozilla.
        Panel(
          title: l.sectionConnection,
          icon: Icons.cloud_outlined,
          child: Column(
            children: [
              _Choice<String>(
                icon: Icons.http_rounded,
                title: l.transport,
                value: switch (_str(['proxy', 'transport'])) {
                  'h3' => 'h3',
                  'h1' => 'h1',
                  _ => 'h2',
                },
                onChanged: _saving
                    ? null
                    : (v) => _save({
                        ['proxy', 'transport']: v,
                      }),
                // In the order of the protocols; HTTP/2 stays the default.
                options: [
                  // A TLS connection per site connection: for networks
                  // that slow or cut long connections.
                  ('h1', l.transportH1, null),
                  ('h2', l.transportH2, null),
                  ('h3', l.transportH3, null),
                ],
              ),
              // The connection to Mozilla's servers alone: the sign-in and
              // the DNS keep their own way.
              _Choice<String>(
                icon: Icons.lan_outlined,
                title: l.ipVersion,
                value: switch (_str(['proxy', 'ip_version'])) {
                  final v
                      when const [
                        'dual',
                        'ipv6_first',
                        'ipv4',
                        'ipv6',
                      ].contains(v) =>
                    v,
                  _ => 'auto',
                },
                onChanged: _saving
                    ? null
                    : (v) => _save({
                        ['proxy', 'ip_version']: v,
                      }),
                options: [
                  ('auto', l.ipVersionAuto, null),
                  ('dual', l.ipVersionDual, null),
                  ('ipv6_first', l.ipVersionV6First, null),
                  ('ipv4', l.ipVersionV4, null),
                  ('ipv6', l.ipVersionV6, null),
                ],
              ),
              // tun.mtu: the VPN interface's MTU (the phone's VPN, the
              // computer's TUN); empty keeps each one's own.
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: _TextSetting(
                  label: l.tunMtu,
                  hint: l.tunMtuHint,
                  // Unset, the field shows this device's own MTU: the
                  // phone's VPN 1500, the computer's TUN 9000.
                  value: switch (_get(['tun', 'mtu'])) {
                    final num n when n > 0 => '${n.toInt()}',
                    _ => Platform.isAndroid ? '1500' : '9000',
                  },
                  validator: (v) {
                    final n = int.tryParse(v.trim());
                    return v.trim().isEmpty ||
                            (n != null && n >= 1280 && n <= 9000)
                        ? null
                        : l.tunMtuInvalid;
                  },
                  onSave: (v) => _save({
                    ['tun', 'mtu']: int.tryParse(v.trim()) ?? 0,
                  }),
                ),
              ),
              // The phone never sleeps (the core turns it off there).
              if (!Platform.isAndroid) _sleepChoice(l),
            ],
          ),
        ),
        const SizedBox(height: 16),
        // Where apps on this device (and the network) connect.
        Panel(
          title: l.localProxy,
          icon: Icons.computer_rounded,
          child: Column(
            children: [
              if (Platform.isAndroid)
                ValueListenableBuilder(
                  valueListenable: AndroidCore.mode,
                  builder: (context, mode, _) => _Choice<String>(
                    icon: Icons.vpn_lock_outlined,
                    title: l.connectionMode,
                    value: mode,
                    onChanged: (v) =>
                        runShowingErrors(context, () => AndroidCore.setMode(v)),
                    options: [
                      ('vpn', l.modeVpn, null),
                      ('proxy', l.modeProxyOnly, null),
                    ],
                  ),
                ),
              // Proxy only, and what else this computer has: a desktop
              // without a system proxy setting may still have TUN.
              if (status != null &&
                  (status.systemProxySupported || status.tunSupported))
                _Choice<String>(
                  icon: Icons.tune_rounded,
                  title: l.connectionMode,
                  value: connectionModeShown(status),
                  onChanged: _core.installingTun
                      ? null
                      : (v) => chooseConnectionMode(context, _core, v),
                  options: [
                    ('clear', l.modeProxy, null),
                    if (status.systemProxySupported)
                      ('set', l.systemProxy, null),
                    if (status.tunSupported) ('tun', l.modeTun, null),
                  ],
                ),
              _PortRow(
                icon: Icons.call_split_rounded,
                label: l.proxyPort,
                listen: proxyListen,
                onChange: () => _changePort(proxyListen, _core.setProxyPort),
              ),
              // Who may connect: this device only, or other devices too (all
              // interfaces). A login is optional either way; the core warns
              // in its log when the proxy is open to the network without one.
              _Choice<bool>(
                icon: Icons.share_outlined,
                title: l.listenAddress,
                value: sharedWithLan(proxyListen),
                onChanged: _saving
                    ? null
                    : (all) => _save({
                        ['proxy', 'listen']: all
                            ? '0.0.0.0:$port'
                            : '127.0.0.1:$port',
                      }),
                options: [
                  (false, l.listenLocal, null),
                  (true, l.listenAll, null),
                ],
              ),
              if (sharedWithLan(proxyListen))
                _LanPreviewRow(port: port),
              if (Platform.isAndroid)
                ListTile(
                  leading: const Icon(Icons.security_rounded),
                  title: Text(MobileStrings.of(context).killSwitchTitle),
                  subtitle: Text(MobileStrings.of(context).killSwitchSubtitle),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                  onTap: () => AndroidCore.openVpnSettings(),
                ),
              if (!Platform.isAndroid && (_core.status?.tunSupported ?? false))
                SwitchListTile(
                  key: const Key('windows_kill_switch_connection_toggle'),
                  secondary: const Icon(Icons.security_rounded),
                  title: Text(
                    Localizations.localeOf(context).languageCode == 'fa'
                        ? 'قطع خودکار اینترنت (Kill Switch) و محافظت از نشت DNS'
                        : 'Windows Kill Switch & DNS Leak Guard',
                  ),
                  subtitle: Text(
                    Localizations.localeOf(context).languageCode == 'fa'
                        ? 'در حالت TUN، تمام ترافیک غیرتونل و درخواست‌های مستقیم DNS/DoT (پورت ۵۳ و ۸۵۳) از فایروال ویندوز (WFP) مسدود می‌شود.'
                        : 'Blocks non-tunnel traffic and direct DNS/DoT (ports 53 & 853) via Windows WFP while TUN is active.',
                  ),
                  value: _bool(['tun', 'kill_switch']),
                  onChanged: _saving
                      ? null
                      : (v) => _save({
                            ['tun', 'kill_switch']: v,
                          }),
                ),
              _Expand(
                icon: Icons.key_outlined,
                title: l.proxyLogin,
                children: [
                  // Both are saved together: the core takes both or neither.
                  _ProxyLogin(
                    username: _str(['proxy', 'username']),
                    password: _str(['proxy', 'password']),
                    onSave: (username, password) => _save({
                      ['proxy', 'username']: username,
                      ['proxy', 'password']: password,
                    }),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Panel(
          title: MobileStrings.of(context).smartDoctor,
          icon: Icons.auto_fix_high_rounded,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                MobileStrings.of(context).smartDoctorIntro,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton.tonalIcon(
                  onPressed: () => showConnectionDoctorSheet(context, _core),
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                  label: Text(MobileStrings.of(context).doctorStart),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _speedLimiterPanel(context, l, widget.settings),
      ],
    );
  }

  Widget _speedLimiterPanel(BuildContext context, AppLocalizations l, AppSettings s) {
    const presetValues = <int>[128, 256, 512, 1024, 2048, 5120, 10240, 0];
    const presetLabelsFa = <String>[
      '۱۲۸ کیلوبایت',
      '۲۵۶ کیلوبایت',
      '۵۱۲ کیلوبایت',
      '۱ مگابایت',
      '۲ مگابایت',
      '۵ مگابایت',
      '۱۰ مگابایت',
      'نامحدود',
    ];
    const presetDescsFa = <String>[
      'صرفه‌جویی حداکثری / چت و پیام‌رسانی',
      'صرفه‌جویی بالا / وب‌گردی سبک',
      'صرفه‌جویی متوسط / شبکه‌های اجتماعی',
      'سرعت متناسب / اینستاگرام و تصاویر',
      'پخش روان ویدیو SD و آهنگ',
      'کیفیت HD و استریم',
      'دانلود سریع با سقف امن',
      'بدون محدودیت سرعت',
    ];

    final isFa = l.localeName.startsWith('fa');
    final enabled = s.speedLimitEnabled;
    final currentKbps = s.speedLimitKbps;

    var sliderIndex = presetValues.indexOf(currentKbps);
    if (sliderIndex < 0) {
      if (currentKbps <= 0) {
        sliderIndex = 7;
      } else {
        sliderIndex = 3;
      }
    }

    final activeLabel = isFa
        ? presetLabelsFa[sliderIndex]
        : (presetValues[sliderIndex] == 0
            ? 'Unlimited'
            : '${presetValues[sliderIndex] >= 1024 ? (presetValues[sliderIndex] / 1024).round() : presetValues[sliderIndex]} ${presetValues[sliderIndex] >= 1024 ? "MB/s" : "KB/s"}');
    final activeDesc = isFa
        ? presetDescsFa[sliderIndex]
        : (presetValues[sliderIndex] == 0
            ? 'No bandwidth cap applied'
            : 'Bandwidth throttle applied');

    return Panel(
      title: isFa ? 'محدودیت سرعت اینترنت (صرفه‌جویی حجم)' : 'Speed Limiter & Data Saver',
      icon: Icons.speed_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isFa ? 'کنترل مصرف و سقف سرعت' : 'Data Saver & Speed Limit',
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isFa
                          ? 'جلوگیری از تمام شدن ناگهانی حجم اینترنت در دانلودها و پس‌زمینه'
                          : 'Prevent accidental high data usage in background downloads',
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: enabled,
                onChanged: (on) {
                  final targetKbps = on ? (currentKbps > 0 ? currentKbps : 1024) : 0;
                  s.update(speedLimitEnabled: on, speedLimitKbps: targetKbps);
                  _save({['proxy', 'speed_limit_kbps']: on ? targetKbps : 0});
                },
              ),
            ],
          ),
          if (enabled) ...[
            const SizedBox(height: 16),
            Builder(
              builder: (context) {
                final p = PersianColors.of(context);
                final accent = p.isAchaemenid ? p.goldAccent : p.lapisAccent;
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(p.isAchaemenid ? 10 : 12),
                    border: Border.all(color: accent.withValues(alpha: 0.35)),
                  ),
                  child: Row(
                    children: [
                      if (p.isAchaemenid)
                        AchaemenidSymbolIcon(
                          symbol: AchaemenidSymbol.arash,
                          size: 22,
                          color: accent,
                          accentColor: p.bronzeAccent,
                        )
                      else
                        Icon(Icons.bolt_rounded, color: accent, size: 24),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${isFa ? "سقف سرعت انتخابی:" : "Active Limit:"} $activeLabel',
                              style: TextStyle(
                                color: accent,
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                              ),
                            ),
                            Text(
                              activeDesc,
                              style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(context).colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  isFa ? '۱۲۸ KB/s (کمترین)' : '128 KB/s',
                  style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
                Text(
                  isFa ? 'نامحدود (بیشترین)' : 'Unlimited',
                  style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ],
            ),
            Slider(
              value: sliderIndex.toDouble(),
              min: 0,
              max: 7,
              divisions: 7,
              label: activeLabel,
              onChanged: (val) {
                final idx = val.round();
                final kbps = presetValues[idx];
                s.update(speedLimitEnabled: true, speedLimitKbps: kbps);
              },
              onChangeEnd: (val) {
                final idx = val.round();
                final kbps = presetValues[idx];
                _save({['proxy', 'speed_limit_kbps']: kbps});
              },
            ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var i = 0; i < presetValues.length; i++)
                  ChoiceChip(
                    label: Text(
                      isFa
                          ? presetLabelsFa[i]
                          : (presetValues[i] == 0
                              ? 'Max'
                              : '${presetValues[i] >= 1024 ? (presetValues[i] / 1024).round() : presetValues[i]}${presetValues[i] >= 1024 ? "M" : "K"}'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: sliderIndex == i ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                    selected: sliderIndex == i,
                    onSelected: (selected) {
                      if (selected) {
                        final kbps = presetValues[i];
                        s.update(speedLimitEnabled: true, speedLimitKbps: kbps);
                        _save({['proxy', 'speed_limit_kbps']: kbps});
                      }
                    },
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// Getting past a network that filters Mozilla: the user's own relay
  /// for the sign-in, accounts, and server list (network.api_relay). The
  /// core hides its name with Encrypted Client Hello by itself where the
  /// relay's name has a key (network.api_relay_ech, config.json only).
  /// Personal and shared relays have independent switches. A personal
  /// relay needs an address; shared recovery is available without one.
  Widget _bypass(AppLocalizations l) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Panel(
        title: l.sharedRelay,
        icon: Icons.groups_outlined,
        trailing: Semantics(
          label: l.sharedRelay,
          child: Switch(
            value: _bool(['network', 'shared_relay_enabled']),
            onChanged: _saving
                ? null
                : (on) => _save({
                    ['network', 'shared_relay_enabled']: on,
                  }),
          ),
        ),
        child: Text(
          l.sharedRelayHint,
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ),
      const SizedBox(height: 16),
      Panel(
        title: l.personalRelay,
        icon: Icons.shield_outlined,
        trailing: Semantics(
          label: l.apiRelayUse,
          child: Switch(
            value:
                _bool(['network', 'api_relay_enabled']) &&
                _str(['network', 'api_relay']).isNotEmpty,
            onChanged: _saving || _str(['network', 'api_relay']).isEmpty
                ? null
                : (on) => _save({
                    ['network', 'api_relay_enabled']: on,
                  }),
          ),
        ),
        child: _TextSetting(
          label: l.apiRelay,
          hint: l.apiRelayHint,
          value: _str(['network', 'api_relay']),
          validator: (v) {
            final u = Uri.tryParse(v.trim());
            return v.trim().isEmpty ||
                    (u != null && u.scheme == 'https' && u.host.isNotEmpty)
                ? null
                : l.apiRelayInvalid;
          },
          onSave: (v) => _save({
            ['network', 'api_relay']: v.trim(),
          }),
          testLabel: l.testRelay,
          onTest: (v) => showRelayTestDialog(context, _core, v.trim()),
        ),
      ),
    ],
  );

  /// The way to Mozilla through the user's own SOCKS5 proxy, for a network
  /// that blocks or slows it (network.upstream_proxy).
  Widget _upstreamProxy(AppLocalizations l) => _UpstreamProxy(
    enabled: _bool(['network', 'upstream_proxy_enabled']),
    address: _str(['network', 'upstream_proxy']),
    username: _str(['network', 'upstream_proxy_username']),
    password: _str(['network', 'upstream_proxy_password']),
    ownListen: _str(['proxy', 'listen']),
    onSave: (enabled, address, username, password) => _save({
      ['network', 'upstream_proxy_enabled']: enabled,
      ['network', 'upstream_proxy']: address,
      ['network', 'upstream_proxy_username']: username,
      ['network', 'upstream_proxy_password']: password,
    }),
    onTurnOff: () => _save({
      ['network', 'upstream_proxy_enabled']: false,
    }),
  );

  /// How the TLS connections to Mozilla and the relay start, for a network
  /// that filters by server name (network.hello_split).
  Widget _fragment(AppLocalizations l) {
    final mode = _str(['network', 'hello_split']);
    return Panel(
      title: l.tlsFragment,
      icon: Icons.content_cut_rounded,
      child: RadioGroup<String>(
        groupValue: mode.isEmpty ? 'off' : mode,
        onChanged: (v) {
          if (v == null || _saving) return;
          _save({
            ['network', 'hello_split']: v,
          });
        },
        child: Column(
          children: [
            for (final (value, label, hint) in [
              ('off', l.tlsFragmentOff, l.tlsFragmentOffHint),
              (
                'first-byte',
                l.tlsFragmentFirstByte,
                l.tlsFragmentFirstByteHint,
              ),
              ('sni', l.tlsFragmentSni, l.tlsFragmentSniHint),
              ('record', l.tlsFragmentRecord, l.tlsFragmentRecordHint),
            ])
              RadioListTile<String>(
                value: value,
                title: Text(label),
                subtitle: Text(hint),
                contentPadding: EdgeInsets.zero,
              ),
          ],
        ),
      ),
    );
  }

  Widget _routing(AppLocalizations l) {
    final on = _bool(['routing', 'enabled']);
    final region = _str(['routing', 'region']);
    // Separate sections: the switch and country, the rules, the geo
    // files, and the destination test.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          title: l.sectionRouting,
          icon: Icons.alt_route_rounded,
          child: Column(
            children: [
              _Choice<String>(
                icon: Icons.flag_outlined,
                title: l.region,
                value: AppSettings.regions.contains(region) ? region : '',
                onChanged: _saving || !on
                    ? null
                    : (v) => _save({
                        ['routing', 'region']: v,
                      }),
                options: [
                  for (final r in AppSettings.regions)
                    (r, regionName(l, r), null),
                ],
              ),
              if (Platform.isAndroid)
                _Row(
                  icon: Icons.apps_rounded,
                  label: l.bypassApps,
                  child: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => BypassAppsPage(
                        region: on && region.isNotEmpty
                            ? regionName(l, region)
                            : null,
                      ),
                    ),
                  ),
                ),
              _Row(
                icon: Icons.alt_route_rounded,
                label: l.routingDirect,
                child: Switch(
                  value: on,
                  onChanged: _saving
                      ? null
                      : (v) => _save({
                          ['routing', 'enabled']: v,
                        }),
                ),
              ),
              // A shortcut for one Block rule, which the list shows too.
              _Row(
                icon: Icons.block_rounded,
                label: l.blockAds,
                child: Switch(
                  value: on && _blocksAds,
                  onChanged: _saving || !on ? null : _setBlockAds,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Panel(
          title: l.rulesTitle,
          icon: Icons.rule_rounded,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The region's rules are in the Direct list itself: the user can
              // change or remove them; another region replaces them.
              _TextSetting(
                label: l.directRules,
                hint: l.directRulesHint,
                value: _list(['routing', 'direct']).join('\n'),
                multiline: true,
                onSave: (v) => _save({
                  ['routing', 'direct']: _lines(v),
                }),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: _saving ? null : _restoreRegionRules,
                  icon: const Icon(Icons.restore_rounded, size: 18),
                  label: Text(l.restoreRegionRules),
                ),
              ),
              const SizedBox(height: 16),
              _TextSetting(
                label: l.blockRules,
                hint: l.blockRulesHint,
                value: _list(['routing', 'block']).join('\n'),
                multiline: true,
                onSave: (v) => _save({
                  ['routing', 'block']: _lines(v),
                }),
              ),
              _Expand(
                title: l.ruleSyntaxTitle,
                children: const [_RuleSyntax()],
              ),
              const Divider(height: 24),
              _Row(
                icon: Icons.travel_explore_rounded,
                label: l.resolveDomains,
                child: Switch(
                  value: _bool(['routing', 'resolve_domains']),
                  onChanged: _saving
                      ? null
                      : (v) => _save({
                          ['routing', 'resolve_domains']: v,
                        }),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Panel(
          title: l.routingLists,
          icon: Icons.public_rounded,
          child: _RoutingLists(
            // Read again after the source changes.
            key: ValueKey(_str(['routing', 'geosite_url'])),
            core: _core,
            onSource: (geosite, geoip) => _save({
              ['routing', 'geosite_url']: geosite,
              ['routing', 'geoip_url']: geoip,
            }),
          ),
        ),
        const SizedBox(height: 16),
        Panel(
          title: l.testDestination,
          icon: Icons.science_outlined,
          child: _DestinationTest(core: _core),
        ),
      ],
    );
  }

  /// The Block rule for ads, in both geo sources.
  static const _adsRule = 'geosite:category-ads-all';

  bool _isAdsRule(String rule) => rule.trim().toLowerCase() == _adsRule;

  bool get _blocksAds => _list(['routing', 'block']).any(_isAdsRule);

  Future<void> _setBlockAds(bool on) => _save({
    ['routing', 'block']: [
      for (final r in _list(['routing', 'block']))
        if (!_isAdsRule(r)) r,
      if (on) _adsRule,
    ],
  });

  /// Puts the region's rules back in the Direct list, before the user's
  /// own (the ones removed come back; nothing else changes).
  Future<void> _restoreRegionRules() async {
    RoutingInfo? info;
    final ok = await runShowingErrors(context, () async {
      info = await _core.call((api) => api.routing());
    });
    final presets = info?.regionRules;
    if (!ok || presets == null || !mounted) return;
    final current = _list(['routing', 'direct']);
    final seen = {for (final r in presets) r.toLowerCase()};
    await _save({
      ['routing', 'direct']: [
        ...presets,
        for (final r in current)
          if (!seen.contains(r.trim().toLowerCase())) r,
      ],
    });
  }

  /// The programs that skip the VPN (the core's tun.programs), in order;
  /// path is where one was chosen from ("" for a name typed by hand). Only
  /// the name decides, so one that moved still matches.
  List<({String name, bool udpOnly, String path})> get _programs => [
    for (final p in (_get(['tun', 'programs']) as List<Object?>? ?? const []))
      if (p is Map<String, Object?> && p['name'] is String)
        (
          name: p['name'] as String,
          udpOnly: p['udp_only'] == true,
          path: p['path'] as String? ?? '',
        ),
  ];

  Future<bool> _savePrograms(
    List<({String name, bool udpOnly, String path})> programs,
  ) => _save({
    ['tun', 'programs']: [
      for (final p in programs)
        {
          'name': p.name,
          if (p.udpOnly) 'udp_only': true,
          if (p.path.isNotEmpty) 'path': p.path,
        },
    ],
  });

  /// Adds a program by its file name (or a pattern with *), all its traffic
  /// skipping the VPN, with where it was chosen from; one already there
  /// stays as it is.
  Future<void> _addProgramNamed(String name, {String path = ''}) async {
    name = name.trim().split(RegExp(r'[/\\]')).last;
    final programs = _programs;
    if (name.isEmpty ||
        programs.any((p) => p.name.toLowerCase() == name.toLowerCase())) {
      return;
    }
    await _savePrograms([
      ...programs,
      (name: name, udpOnly: false, path: path.trim()),
    ]);
  }

  /// A program from the system's open dialog.
  Future<void> _addProgramFile() async {
    final l = AppLocalizations.of(context);
    String? path;
    try {
      path = await pickProgramFile(l.addProgram, l.programFiles);
    } on PlatformException catch (e) {
      if (mounted) showError(context, e.message ?? e.code);
      return;
    }
    if (path != null && mounted) await _addProgramNamed(path, path: path);
  }

  /// A program from the ones running now, which the core lists.
  Future<void> _addRunningProgram() async {
    List<RunningProgram>? running;
    final ok = await runShowingErrors(context, () async {
      running = await _core.call((api) => api.runningPrograms());
    });
    final list = running;
    if (!ok || list == null || !mounted) return;
    final picked = await showDialog<RunningProgram>(
      context: context,
      builder: (_) => _RunningProgramsDialog(
        programs: list,
        added: {for (final p in _programs) p.name.toLowerCase()},
      ),
    );
    if (picked != null && mounted) {
      await _addProgramNamed(picked.name, path: picked.path);
    }
  }

  /// A program by a name the user types, * for any text.
  Future<void> _addProgramByName() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const _ProgramNameDialog(),
    );
    if (name != null && mounted) await _addProgramNamed(name);
  }

  /// Asks first: a click by mistake would cost the administrator's prompt
  /// to put the service back.
  Future<void> _confirmRemoveTunService() async {
    final l = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: Icon(Icons.delete_outline_rounded, color: colors.error),
        title: Text(l.removeTunService),
        content: SizedBox(width: 380, child: Text(l.removeTunServiceHint)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: colors.error,
              foregroundColor: colors.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.remove),
          ),
        ],
      ),
    );
    if (yes == true && mounted) await _removeTunService();
  }

  Widget _tun(AppLocalizations l) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final s = widget.settings;
    final tun = _core.status?.tun;
    final programsHere = tun?.programsSupported ?? false;
    final programs = _programs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (programsHere) ...[
          Panel(
            title: l.sectionTun,
            icon: Icons.vpn_lock_rounded,
            // The home page's card when a program's call or game was
            // refused.
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Row(
                  icon: Icons.security_rounded,
                  label: Localizations.localeOf(context).languageCode == 'fa'
                      ? 'Kill Switch و محافظت از نشت DNS (فایروال WFP)'
                      : 'Kill Switch & DNS Leak Guard (WFP)',
                  value: Localizations.localeOf(context).languageCode == 'fa'
                      ? 'مسدودسازی ترافیک غیرتونل و پورت‌های DNS/DoT (53 و 853) هنگام روشن بودن TUN'
                      : 'Block non-tunnel traffic and direct DNS/DoT (53/853) while TUN is active',
                  child: Switch(
                    key: const Key('windows_kill_switch_tun_toggle'),
                    value: _bool(['tun', 'kill_switch']),
                    onChanged: _saving
                        ? null
                        : (v) => _save({
                              ['tun', 'kill_switch']: v,
                            }),
                  ),
                ),
                const Divider(height: 1),
                _Row(
                  icon: Icons.call_rounded,
                  label: l.udpNoticeSetting,
                  child: Switch(
                    value: s.udpNotice,
                    onChanged: (v) => s.update(udpNotice: v),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Panel(
            title: l.tunPrograms,
            icon: Icons.apps_rounded,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l.tunProgramsHint,
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
                const SizedBox(height: 8),
                if (programs.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 12,
                      horizontal: 4,
                    ),
                    child: Text(
                      l.tunProgramsEmpty,
                      style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                    ),
                  ),
                for (final p in programs)
                  _ProgramRow(
                    name: p.name,
                    path: p.path,
                    udpOnly: p.udpOnly,
                    onMode: _saving
                        ? null
                        : (udpOnly) => _savePrograms([
                            for (final q in programs)
                              q.name == p.name
                                  ? (
                                      name: q.name,
                                      udpOnly: udpOnly,
                                      path: q.path,
                                    )
                                  : q,
                          ]),
                    onRemove: _saving
                        ? null
                        : () => _savePrograms([
                            for (final q in programs)
                              if (q.name != p.name) q,
                          ]),
                  ),
                // Three ways: what runs now (the names the TUN sees), a
                // file, or a name with *.
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: MenuAnchor(
                    menuChildren: [
                      MenuItemButton(
                        leadingIcon: const Icon(Icons.apps_rounded),
                        onPressed: _addRunningProgram,
                        child: Text(l.addRunningProgram),
                      ),
                      MenuItemButton(
                        leadingIcon: const Icon(Icons.folder_open_rounded),
                        onPressed: _addProgramFile,
                        child: Text(l.addProgramFile),
                      ),
                      MenuItemButton(
                        leadingIcon: const Icon(Icons.edit_rounded),
                        onPressed: _addProgramByName,
                        child: Text(l.addProgramName),
                      ),
                    ],
                    builder: (context, menu, _) => TextButton.icon(
                      onPressed: _saving
                          ? null
                          : () => menu.isOpen ? menu.close() : menu.open(),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: Text(l.addProgram),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _dns(AppLocalizations l) {
    final servers = _list(['dns', 'servers']);
    final joined = servers.join(',');
    final saved =
        _dnsPresets.entries
            .where((e) => e.value.join(',') == joined)
            .firstOrNull
            ?.key ??
        _legacyDnsSpecs.entries
            .where((e) => e.value.join(',') == joined)
            .firstOrNull
            ?.key ??
        'custom';
    final preset = _dnsPreset ?? saved;
    final names = <String, String>{
      'system': l.dnsSystem,
      'auto': l.dnsAuto,
      for (final e in DnsCatalog.builtinProviders)
        e.id: '${e.name} (${e.protocolLabel})',
      'custom': l.dnsCustom,
    };
    names.putIfAbsent('cloudflare', () => 'Cloudflare');
    names.putIfAbsent('google', () => 'Google');
    names.putIfAbsent('quad9', () => 'Quad9');
    names.putIfAbsent('cloudflare_dot', () => 'Cloudflare (DNS over TLS)');
    names.putIfAbsent('opendns', () => 'OpenDNS');
    names.putIfAbsent('cleanbrowsing', () => 'CleanBrowsing');
    names.putIfAbsent('shecan', () => 'Shecan');
    names.putIfAbsent('electro', () => 'Electro');
    names.putIfAbsent('begzar', () => 'Begzar');
    names.putIfAbsent('radar_game', () => 'Radar Game');
    return Panel(
      title: l.sectionDns,
      icon: Icons.dns_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Choice<String>(
            icon: Icons.dns_outlined,
            title: l.dnsPreset,
            value: preset,
            onChanged: _saving
                ? null
                : (v) {
                    setState(() => _dnsPreset = v);
                    if (v != 'custom') {
                      _save({
                        ['dns', 'servers']: _dnsPresets[v]!,
                      }).then((_) {
                        if (mounted) setState(() => _dnsPreset = null);
                      });
                    }
                  },
            options: [for (final e in names.entries) (e.key, e.value, null)],
          ),
          if (preset == 'custom') ...[
            const SizedBox(height: 16),
            _TextSetting(
              label: l.dnsCustom,
              hint: l.dnsCustomHint,
              value: servers.join('\n'),
              multiline: true,
              onSave: (v) async {
                await _save({
                  ['dns', 'servers']: _lines(v),
                });
                if (mounted) setState(() => _dnsPreset = null);
              },
            ),
          ],
          _Row(
            icon: Icons.settings_backup_restore_rounded,
            label: l.dnsFallback,
            child: Switch(
              value: _bool(['dns', 'fallback_to_system']),
              onChanged: _saving
                  ? null
                  : (v) => _save({
                      ['dns', 'fallback_to_system']: v,
                    }),
            ),
          ),
          const Divider(height: 24),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              MobileStrings.of(context).dnsProviderHint,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 8),
          for (final provider in widget.settings.customDnsProviders)
            _SavedDnsProvider(
              name: provider['name'] as String,
              servers: [
                for (final server in provider['servers'] as List<Object?>)
                  '$server',
              ],
              active: servers.join(',') ==
                  (provider['servers'] as List<Object?>).join(','),
              onApply: () => _save({
                ['dns', 'servers']: [
                  for (final server in provider['servers'] as List<Object?>)
                    '$server',
                ],
              }),
              onEdit: () => _editDnsProvider(provider),
              onRemove: () => _removeDnsProvider(provider),
              core: _core,
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: _saving ? null : () => _editDnsProvider(null),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(MobileStrings.of(context).dnsAddProvider),
            ),
          ),
          const Divider(height: 24),
          _DnsTest(core: _core, servers: servers),
        ],
      ),
    );
  }

  Future<void> _editDnsProvider(Map<String, Object?>? existing) async {
    if (existing == null &&
        !widget.settings.proActive &&
        widget.settings.customDnsProviders.isNotEmpty) {
      final isFa = widget.settings.language == 'fa';
      final p = PersianColors.of(context);
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Row(
            children: [
              if (p.isAchaemenid)
                AchaemenidSymbolIcon(
                  symbol: AchaemenidSymbol.royalCrown,
                  size: 22,
                  color: p.goldAccent,
                  accentColor: p.bronzeAccent,
                )
              else
                Icon(Icons.workspace_premium_rounded, color: p.goldAccent),
              const SizedBox(width: 8),
              Text(isFa ? 'محدودیت نسخه عادی' : 'Free Version Limit'),
            ],
          ),
          content: Text(
            isFa
                ? 'در نسخه عادی حداکثر می‌توانید ۱ سرور DNS سفارشی داشته باشید. برای افزودن نامحدود DNS و دسترسی به امکانات VIP، اشتراک Pro را فعال کنید.'
                : 'Free users can add at most 1 custom DNS server. Activate Pro for unlimited custom DNS and full VIP access.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(isFa ? 'متوجه شدم' : 'Dismiss'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(ctx);
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      appBar: AppBar(title: const Text('هخامنش Pro')),
                      body: AchaemenidBackdrop(
                        enabled: p.isAchaemenid,
                        watermark: AchaemenidSymbol.royalCrown,
                        secondaryWatermark: AchaemenidSymbol.shirdal,
                        child: SafeArea(
                          child: ProPage(
                            settings: widget.settings,
                            core: widget.core,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
              child: Text(isFa ? 'مشاهده اشتراک Pro' : 'View Pro'),
            ),
          ],
        ),
      );
      return;
    }
    final picked = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => _DnsProviderDialog(provider: existing),
    );
    if (picked == null || !mounted) return;
    final providers = [...widget.settings.customDnsProviders];
    if (existing != null) providers.remove(existing);
    providers.add(picked);
    widget.settings.update(customDnsProviders: providers);
  }

  Future<void> _removeDnsProvider(Map<String, Object?> provider) async {
    final providers = [...widget.settings.customDnsProviders]..remove(provider);
    widget.settings.update(customDnsProviders: providers);
  }

  /// After how long without traffic the connection to Mozilla sleeps.
  Widget _sleepChoice(AppLocalizations l) {
    final current = _shortDuration(_str(['proxy', 'idle_sleep']));
    final options = [
      ('0s', l.sleepNever, null),
      for (final m in const [5, 15, 30]) ('${m}m', l.sleepMinutes(m), null),
      ('1h', l.sleepHour, null),
    ];
    return _Choice<String>(
      icon: Icons.bedtime_outlined,
      title: l.idleSleep,
      value: current,
      onChanged: _saving
          ? null
          : (v) => _save({
              ['proxy', 'idle_sleep']: v,
            }),
      options: [
        ...options,
        // A value set elsewhere (the dashboard) stays visible.
        if (!options.any((o) => o.$1 == current)) (current, current, null),
      ],
    );
  }

  Widget _advanced(AppLocalizations l) {
    final theme = Theme.of(context);
    final error = theme.colorScheme.error;
    final appListen = _str(['dashboard', 'listen']);
    final dashboard = CoreLocator.listenUri(appListen).replace(path: '/app/');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PortRow(
                icon: Icons.hub_outlined,
                label: l.appPort,
                listen: appListen,
                onChange: () => _changePort(appListen, _core.setAppPort),
              ),
              _Row(
                icon: Icons.dashboard_outlined,
                label: l.webDashboard,
                // An address reads left to right in a right-to-left language.
                value: ltr('$dashboard'),
                child: const Icon(Icons.open_in_new_rounded, size: 20),
                onTap: () => runShowingErrors(
                  context,
                  () async => openUrl('${await _core.dashboardLink()}'),
                ),
              ),
            ],
          ),
        ),
        // The TUN mode's service, which no uninstaller removes from a
        // portable copy on Windows, or on Linux and macOS: here, out of the
        // way, red, and asked first, since it is rarely meant.
        if (_core.status?.tun?.installed ?? false) ...[
          const SizedBox(height: 16),
          Panel(
            title: l.removeTunService,
            icon: Icons.delete_outline_rounded,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l.removeTunServiceHint,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: error,
                      side: BorderSide(color: error),
                    ),
                    onPressed: _core.removingTun || _core.installingTun
                        ? null
                        : _confirmRemoveTunService,
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: Text(l.remove),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _extension(AppLocalizations l) {
    final theme = Theme.of(context);
    final extL10n = _ExtensionL10n.ofLang(l.localeName);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          title: extL10n.guideTitle,
          icon: Icons.menu_book_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _romanStepItem(
                context,
                roman: 'I',
                title: extL10n.step1Title,
                desc: extL10n.step1Desc,
                action: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                    ),
                    icon: const Icon(Icons.folder_open_rounded, size: 16),
                    label: Text(extL10n.openFolderBtn),
                    onPressed: _openExtensionFolder,
                  ),
                ),
              ),
              const Divider(height: 20),
              _romanStepItem(
                context,
                roman: 'II',
                title: extL10n.step2Title,
                desc: extL10n.step2Desc,
              ),
              const Divider(height: 20),
              _romanStepItem(
                context,
                roman: 'III',
                title: extL10n.step3Title,
                desc: extL10n.step3Desc,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Panel(
          title: extL10n.statusTitle,
          icon: Icons.lan_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                extL10n.statusDesc,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.4,
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    const Expanded(
                      child: SelectableText(
                        '127.0.0.1:10810 (SOCKS5 / HTTP)',
                        style: TextStyle(fontFamily: 'monospace', fontSize: 13),
                      ),
                    ),
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        foregroundColor: theme.colorScheme.primary,
                      ),
                      onPressed: () {
                        Clipboard.setData(
                          const ClipboardData(text: '127.0.0.1:10810'),
                        );
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(extL10n.copiedToast),
                            behavior: SnackBarBehavior.floating,
                            duration: const Duration(seconds: 2),
                          ),
                        );
                      },
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: Text(extL10n.copyPortBtn),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _openExtensionFolder() {
    try {
      final appDir = File(Platform.resolvedExecutable).parent.path;
      final sep = Platform.pathSeparator;
      final candidates = <Directory>[
        if (Platform.isMacOS)
          Directory('$appDir$sep..${sep}Resources${sep}extension'),
        Directory('$appDir${sep}extension'),
      ];
      for (final extDir in candidates) {
        if (!extDir.existsSync()) continue;
        if (Platform.isWindows) {
          Process.run('explorer.exe', [extDir.path]);
          return;
        } else if (Platform.isMacOS) {
          Process.run('open', [extDir.path]);
          return;
        } else {
          Process.run('xdg-open', [extDir.path]);
          return;
        }
      }
    } catch (_) {}
    _core.openFolder();
  }

  Widget _romanStepItem(
    BuildContext context, {
    required String roman,
    required String title,
    required String desc,
    Widget? action,
  }) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 28,
          child: Text(
            roman,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w900,
              fontFamily: 'serif',
              color: theme.colorScheme.primary,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                desc,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  height: 1.35,
                ),
              ),
              ?action,
            ],
          ),
        ),
      ],
    );
  }
}

/// Non-empty trimmed lines.
List<String> _lines(String text) => [
  for (final line in text.split('\n'))
    if (line.trim().isNotEmpty) line.trim(),
];

/// Go's "1h0m0s" as "1h", "15m0s" as "15m".
String _shortDuration(String go) {
  var s = go;
  if (s.endsWith('m0s')) s = s.substring(0, s.length - 2);
  if (s.endsWith('h0m')) s = s.substring(0, s.length - 2);
  return s;
}

/// The values to choose from in a dialog in the middle of the window, one
/// radio button each, with its line from [hints]; null when cancelled.
Future<T?> _pickOne<T>(
  BuildContext context, {
  required String title,
  required T value,
  required List<(T, String, TextStyle?)> options,
  List<String>? hints,
}) => showDialog<T>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(title),
    contentPadding: const EdgeInsets.symmetric(vertical: 12),
    content: SizedBox(
      width: 360,
      child: SingleChildScrollView(
        child: RadioGroup<T>(
          groupValue: value,
          onChanged: (v) => Navigator.pop(context, v),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (i, (v, label, style)) in options.indexed)
                RadioListTile<T>(
                  value: v,
                  title: Text(label, style: style),
                  subtitle: hints == null ? null : Text(hints[i]),
                ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(AppLocalizations.of(context).cancel),
      ),
    ],
  ),
);

/// A program that skips the VPN: its file name and the path it was chosen
/// from, left to right from the left in every language (file names read
/// so), then how much of it skips the VPN, which a tap changes, and a
/// remove button.
class _ProgramRow extends StatelessWidget {
  const _ProgramRow({
    required this.name,
    required this.path,
    required this.udpOnly,
    required this.onMode,
    required this.onRemove,
  });

  final String name;
  final String path;
  final bool udpOnly;
  final ValueChanged<bool>? onMode;
  final VoidCallback? onRemove;

  Future<void> _chooseMode(BuildContext context) async {
    final l = AppLocalizations.of(context);
    final picked = await _pickOne<bool>(
      context,
      title: ltr(name),
      value: udpOnly,
      options: [(false, l.tunProgramAll, null), (true, l.tunProgramUdp, null)],
      hints: [l.tunProgramAllHint, l.tunProgramUdpHint],
    );
    if (picked != null && picked != udpOnly) onMode?.call(picked);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        textDirection: TextDirection.ltr,
        children: [
          Icon(Icons.apps_rounded, color: muted),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              textDirection: TextDirection.ltr,
              children: [
                Text(
                  name,
                  textDirection: TextDirection.ltr,
                  style: theme.textTheme.bodyLarge,
                ),
                if (path.isNotEmpty)
                  Tooltip(
                    message: path,
                    child: Text(
                      path,
                      textDirection: TextDirection.ltr,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: onMode == null ? null : () => _chooseMode(context),
            child: Text(udpOnly ? l.tunProgramUdp : l.tunProgramAll),
          ),
          IconButton(
            tooltip: l.remove,
            icon: const Icon(Icons.close_rounded),
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}

/// A choice among a few values, shown as the current one; a tap opens the
/// values in a dialog in the middle of the window (not a menu at the
/// control), one radio button each.
class _Choice<T> extends StatelessWidget {
  const _Choice({
    super.key,
    required this.icon,
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final T value;

  /// Each value with its label and the label's style (a language in its
  /// own font).
  final List<(T, String, TextStyle?)> options;
  final ValueChanged<T>? onChanged;

  Future<void> _open(BuildContext context) async {
    final picked = await _pickOne<T>(
      context,
      title: title,
      value: value,
      options: options,
    );
    if (picked != null && picked != value) onChanged?.call(picked);
  }

  @override
  Widget build(BuildContext context) {
    final current = options.where((o) => o.$1 == value).firstOrNull;
    return _Row(
      icon: icon,
      label: title,
      value: current?.$2 ?? '',
      onTap: onChanged == null ? null : () => _open(context),
    );
  }
}

/// A setting as one row, as in Hiddify: its icon, its name with the
/// current value under it, and a switch (or nothing) at the end. A tap
/// opens the choices, the port dialog, or the page it names.
class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.label,
    this.value,
    this.child,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String? value;
  final Widget? child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final value = this.value;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Row(
          children: [
            Icon(icon, color: muted),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: theme.textTheme.bodyLarge),
                  if (value != null && value.isNotEmpty)
                    Text(
                      value,
                      style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    ),
                ],
              ),
            ),
            if (child case final child?) ...[const SizedBox(width: 12), child],
          ],
        ),
      ),
    );
  }
}

/// The programs running now, to pick one that skips the VPN, by the file
/// name the TUN sees, with a search; the ones already chosen are marked.
class _RunningProgramsDialog extends StatefulWidget {
  const _RunningProgramsDialog({required this.programs, required this.added});

  final List<RunningProgram> programs;

  /// The chosen programs' names, in lower case.
  final Set<String> added;

  @override
  State<_RunningProgramsDialog> createState() => _RunningProgramsDialogState();
}

class _RunningProgramsDialogState extends State<_RunningProgramsDialog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final q = _query.trim().toLowerCase();
    final shown = [
      for (final p in widget.programs)
        if (q.isEmpty ||
            p.name.toLowerCase().contains(q) ||
            p.path.toLowerCase().contains(q))
          p,
    ];
    return AlertDialog(
      title: Text(l.addProgram),
      contentPadding: const EdgeInsets.only(top: 12),
      content: SizedBox(
        width: 480,
        height: 420,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: TextField(
                autofocus: true,
                // Program names read left to right, from the left.
                textDirection: TextDirection.ltr,
                textAlign: TextAlign.left,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded),
                  hintText: l.search,
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: widget.programs.isEmpty
                  ? Center(
                      child: Text(
                        l.runningProgramsEmpty,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: muted,
                        ),
                      ),
                    )
                  // Names and paths read left to right, from the left, in
                  // every language.
                  : Directionality(
                      textDirection: TextDirection.ltr,
                      child: ListView(
                        children: [
                          for (final p in shown)
                            ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 24,
                              ),
                              leading: Icon(
                                widget.added.contains(p.name.toLowerCase())
                                    ? Icons.check_rounded
                                    : Icons.apps_rounded,
                              ),
                              title: Text(p.name),
                              subtitle: Tooltip(
                                message: p.path,
                                child: Text(
                                  p.path,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              enabled: !widget.added.contains(
                                p.name.toLowerCase(),
                              ),
                              onTap: () => Navigator.pop(context, p),
                            ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
      ],
    );
  }
}

/// A program's file name typed by hand, or a pattern with *.
class _ProgramNameDialog extends StatefulWidget {
  const _ProgramNameDialog();

  @override
  State<_ProgramNameDialog> createState() => _ProgramNameDialogState();
}

class _ProgramNameDialogState extends State<_ProgramNameDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isNotEmpty) Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l.addProgram),
      content: SizedBox(
        width: 400,
        child: TextField(
          controller: _controller,
          autofocus: true,
          // A file name reads left to right, from the left, in every
          // language.
          textDirection: TextDirection.ltr,
          textAlign: TextAlign.left,
          decoration: InputDecoration(
            hintText: 'steam.exe',
            helperText: l.programNameHint,
            helperMaxLines: 3,
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _submit(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        FilledButton(
          onPressed: _controller.text.trim().isEmpty ? null : _submit,
          child: Text(l.addProgram),
        ),
      ],
    );
  }
}

/// A collapsed group of settings.
class _Expand extends StatelessWidget {
  const _Expand({required this.title, required this.children, this.icon});

  final String title;
  final List<Widget> children;

  /// Lines the group up with the rows (_Row) above it.
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: icon == null
            ? EdgeInsets.zero
            : const EdgeInsetsDirectional.only(start: 4),
        leading: icon == null
            ? null
            : Icon(icon, color: theme.colorScheme.onSurfaceVariant),
        title: Text(
          title,
          style: icon == null
              ? theme.textTheme.titleSmall
              : theme.textTheme.bodyLarge,
        ),
        childrenPadding: const EdgeInsets.only(top: 8, bottom: 8),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

/// A text setting with its own Save button, enabled once the text changes.
class _TextSetting extends StatefulWidget {
  const _TextSetting({
    required this.label,
    required this.value,
    required this.onSave,
    this.hint,
    this.multiline = false,
    this.validator,
    this.testLabel,
    this.onTest,
  });

  final String label;
  final String value;
  final Future<void> Function(String value) onSave;
  final String? hint;
  final bool multiline;
  final String? Function(String value)? validator;
  final String? testLabel;
  final Future<void> Function(String value)? onTest;

  @override
  State<_TextSetting> createState() => _TextSettingState();
}

class _TextSettingState extends State<_TextSetting> {
  late final _controller = TextEditingController(text: widget.value);
  String? _error;
  bool _saving = false;

  @override
  void didUpdateWidget(_TextSetting old) {
    super.didUpdateWidget(old);
    // A saved value comes back from the core; keep unsaved typing. A field
    // emptied and saved shows what the empty value stands for (MTU: this
    // device's own).
    if (old.value != widget.value &&
        (_controller.text == old.value || _controller.text.trim().isEmpty)) {
      _controller.text = widget.value;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _dirty => _controller.text != widget.value;

  Future<void> _submit() async {
    final error = widget.validator?.call(_controller.text);
    setState(() => _error = error);
    if (error != null || !_dirty) return;
    setState(() => _saving = true);
    await widget.onSave(_controller.text);
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final field = TextField(
      controller: _controller,
      minLines: widget.multiline ? 3 : 1,
      maxLines: widget.multiline ? 8 : 1,
      textDirection: TextDirection.ltr,
      style: widget.multiline
          ? const TextStyle(fontFamily: 'Consolas', fontSize: 13)
          : null,
      decoration: InputDecoration(
        labelText: widget.label,
        helperText: widget.hint,
        helperMaxLines: 6,
        errorText: _error,
        isDense: true,
        border: const OutlineInputBorder(),
      ),
      onChanged: (_) => setState(() => _error = null),
      onSubmitted: widget.multiline ? null : (_) => _submit(),
    );
    final button = _saving
        ? const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : FilledButton(onPressed: _dirty ? _submit : null, child: Text(l.save));
    // The button goes under the field, which keeps the whole width.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        field,
        const SizedBox(height: 8),
        Row(
          children: [
            if (widget.onTest != null)
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: OutlinedButton.icon(
                    onPressed: _saving || _controller.text.trim().isEmpty
                        ? null
                        : () {
                            final error = widget.validator?.call(
                              _controller.text,
                            );
                            setState(() => _error = error);
                            if (error == null) {
                              FocusScope.of(context).unfocus();
                              widget.onTest!(_controller.text);
                            }
                          },
                    icon: const Icon(Icons.health_and_safety_outlined),
                    label: Text(widget.testLabel ?? ''),
                  ),
                ),
              )
            else
              const Spacer(),
            const SizedBox(width: 8),
            button,
          ],
        ),
      ],
    );
  }
}

/// The proxy's username and password, saved together with one button: the
/// core accepts both or neither, never one alone.
class _ProxyLogin extends StatefulWidget {
  const _ProxyLogin({
    required this.username,
    required this.password,
    required this.onSave,
  });

  final String username;
  final String password;
  final Future<void> Function(String username, String password) onSave;

  @override
  State<_ProxyLogin> createState() => _ProxyLoginState();
}

class _ProxyLoginState extends State<_ProxyLogin> {
  late final _user = TextEditingController(text: widget.username);
  late final _pass = TextEditingController(text: widget.password);
  bool _show = false;
  bool _saving = false;
  String? _error;

  @override
  void didUpdateWidget(_ProxyLogin old) {
    super.didUpdateWidget(old);
    // Saved values come back from the core; keep unsaved typing.
    if (old.username != widget.username && _user.text == old.username) {
      _user.text = widget.username;
    }
    if (old.password != widget.password && _pass.text == old.password) {
      _pass.text = widget.password;
    }
  }

  @override
  void dispose() {
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  bool get _dirty =>
      _user.text.trim() != widget.username || _pass.text != widget.password;

  Future<void> _submit() async {
    final user = _user.text.trim();
    final pass = _pass.text;
    if (user.isEmpty != pass.isEmpty) {
      setState(() => _error = AppLocalizations.of(context).loginBothOrNone);
      return;
    }
    if (!_dirty) return;
    setState(() => _saving = true);
    await widget.onSave(user, pass);
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    void changed(String _) => setState(() => _error = null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l.proxyLoginHint, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 12),
        TextField(
          controller: _user,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(
            labelText: l.proxyUsername,
            isDense: true,
            border: const OutlineInputBorder(),
          ),
          onChanged: changed,
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _pass,
          obscureText: !_show,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(
            labelText: l.proxyPassword,
            errorText: _error,
            isDense: true,
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              icon: Icon(
                _show ? Icons.visibility_off : Icons.visibility,
                size: 18,
              ),
              onPressed: () => setState(() => _show = !_show),
            ),
          ),
          onChanged: changed,
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 12),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: _saving
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : FilledButton(
                  onPressed: _dirty ? _submit : null,
                  child: Text(l.save),
                ),
        ),
      ],
    );
  }
}

/// The upstream proxy's card: a switch, and the address, port, and login, saved
/// together. Off keeps them; on needs an address. What a paste may bring goes by
/// itself: spaces, a scheme, the port with the address.
class _UpstreamProxy extends StatefulWidget {
  const _UpstreamProxy({
    required this.enabled,
    required this.address,
    required this.username,
    required this.password,
    required this.ownListen,
    required this.onSave,
    required this.onTurnOff,
  });

  /// network.upstream_proxy_enabled.
  final bool enabled;

  /// network.upstream_proxy: host:port.
  final String address;
  final String username;
  final String password;

  /// This app's own proxy (proxy.listen), which cannot be the upstream one.
  final String ownListen;
  final Future<void> Function(
    bool enabled,
    String address,
    String username,
    String password,
  )
  onSave;
  final Future<void> Function() onTurnOff;

  @override
  State<_UpstreamProxy> createState() => _UpstreamProxyState();
}

class _UpstreamProxyState extends State<_UpstreamProxy> {
  late final _host = TextEditingController(
    text: splitAddress(widget.address).$1,
  );
  late final _port = TextEditingController(
    text: splitAddress(widget.address).$2,
  );
  late final _user = TextEditingController(text: widget.username);
  late final _pass = TextEditingController(text: widget.password);
  bool _show = false;
  bool _saving = false;
  String? _hostError;
  String? _portError;
  String? _loginError;

  @override
  void didUpdateWidget(_UpstreamProxy old) {
    super.didUpdateWidget(old);
    // Saved values come back from the core; keep unsaved typing.
    if (old.address != widget.address &&
        joinAddress(_host.text, _port.text) == old.address) {
      final (host, port) = splitAddress(widget.address);
      _host.text = host;
      _port.text = port;
    }
    if (old.username != widget.username && _user.text == old.username) {
      _user.text = widget.username;
    }
    if (old.password != widget.password && _pass.text == old.password) {
      _pass.text = widget.password;
    }
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  bool get _dirty =>
      joinAddress(_host.text, _port.text) != widget.address ||
      _user.text.trim() != widget.username ||
      _pass.text.trim() != widget.password;

  // A field left as it is keeps its caret: the user may go on typing.
  void _clean(TextEditingController field, String text) {
    if (field.text == text) return;
    field.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  /// Saves the fields; [turnOn] also turns the proxy on, which needs an address.
  Future<void> _submit({bool turnOn = false}) async {
    final l = AppLocalizations.of(context);
    // The port may have come with the address.
    final (host, withHost) = splitAddress(_host.text);
    final port = withHost.isNotEmpty ? withHost : _port.text;
    final user = _user.text.trim();
    final pass = _pass.text.trim();
    final number = int.tryParse(port);
    const loopback = {'127.0.0.1', 'localhost', '::1', '0.0.0.0', '::'};
    final empty = !turnOn && host.isEmpty && port.isEmpty;
    setState(() {
      _clean(_host, host);
      _clean(_port, port);
      _clean(_user, user);
      _clean(_pass, pass);
      _hostError = empty
          ? null
          : host.isEmpty
          ? l.upstreamProxyInvalid
          : loopback.contains(host) && number == portOf(widget.ownListen)
          ? l.upstreamProxyOwn
          : null;
      _portError = empty || (number != null && number >= 1 && number <= 65535)
          ? null
          : l.upstreamProxyInvalidPort;
      _loginError = user.isEmpty != pass.isEmpty ? l.loginBothOrNone : null;
    });
    if (_hostError != null || _portError != null || _loginError != null) return;
    if (!turnOn && !_dirty) return;
    setState(() => _saving = true);
    await widget.onSave(
      turnOn || widget.enabled,
      joinAddress(host, port),
      user,
      pass,
    );
    if (mounted) setState(() => _saving = false);
  }

  Future<void> _toggle(bool on) async {
    if (on) return _submit(turnOn: true);
    setState(() {
      _clearErrors();
      _saving = true;
    });
    await widget.onTurnOff();
    if (mounted) setState(() => _saving = false);
  }

  void _clearErrors() {
    _hostError = null;
    _portError = null;
    _loginError = null;
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    void changed(String _) => setState(_clearErrors);
    // Fainter than the theme's hints, which pass for values here: Save would stay
    // off under what looks like a filled-in address.
    final example = TextStyle(
      color: Theme.of(context).colorScheme.onSurfaceVariant
          .withValues(alpha: 0.45),
    );
    // An address reads left to right in a right-to-left language too: the host,
    // then the port, as in 127.0.0.1:1080. Tab goes in that order.
    return Panel(
      title: l.upstreamProxy,
      icon: Icons.lan_outlined,
      trailing: Semantics(
        label: l.upstreamProxy,
        child: Switch(
          value: widget.enabled,
          onChanged: _saving ? null : _toggle,
        ),
      ),
      child: FocusTraversalGroup(
        policy: WidgetOrderTraversalPolicy(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l.upstreamProxyHint,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Row(
              textDirection: TextDirection.ltr,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 5,
                  child: TextField(
                    controller: _host,
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.left,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    inputFormatters: [
                      FilteringTextInputFormatter.deny(RegExp(r'\s')),
                    ],
                    decoration: InputDecoration(
                      labelText: l.upstreamProxyAddress,
                      hintText: '127.0.0.1',
                      hintStyle: example,
                      floatingLabelBehavior: FloatingLabelBehavior.always,
                      errorText: _hostError,
                      errorMaxLines: 3,
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: changed,
                    onSubmitted: (_) => _submit(),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _port,
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.left,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      labelText: l.upstreamProxyPort,
                      hintText: '1080',
                      hintStyle: example,
                      floatingLabelBehavior: FloatingLabelBehavior.always,
                      errorText: _portError,
                      errorMaxLines: 4,
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: changed,
                    onSubmitted: (_) => _submit(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _user,
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.left,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: l.proxyUsername,
                isDense: true,
                border: const OutlineInputBorder(),
              ),
              onChanged: changed,
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _pass,
              obscureText: !_show,
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.left,
              decoration: InputDecoration(
                labelText: l.proxyPassword,
                errorText: _loginError,
                isDense: true,
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: Icon(
                    _show ? Icons.visibility_off : Icons.visibility,
                    size: 18,
                  ),
                  onPressed: () => setState(() => _show = !_show),
                ),
              ),
              onChanged: changed,
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: _saving
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : FilledButton(
                      onPressed: _dirty ? _submit : null,
                      child: Text(l.save),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A port setting: the current port and a button that changes it.
class _PortRow extends StatelessWidget {
  const _PortRow({
    required this.icon,
    required this.label,
    required this.listen,
    required this.onChange,
  });

  final IconData icon;
  final String label;
  final String listen;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) => _Row(
    icon: icon,
    label: label,
    value: '${portOf(listen) ?? '—'}',
    onTap: listen.isEmpty ? null : onChange,
  );
}

/// The routing lists: their state and Update now.
class _RoutingLists extends StatefulWidget {
  const _RoutingLists({super.key, required this.core, required this.onSource});

  final CoreController core;

  /// Saves another list set (its two URLs); the core downloads it.
  final Future<bool> Function(String geosite, String geoip) onSource;

  @override
  State<_RoutingLists> createState() => _RoutingListsState();
}

class _RoutingListsState extends State<_RoutingLists> {
  RoutingInfo? _info;
  bool _updating = false;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    try {
      final info = await widget.core.call((api) => api.routing());
      if (mounted) setState(() => _info = info);
    } on Exception {
      // Shown as unknown.
    }
  }

  Future<void> _update() async {
    final l = AppLocalizations.of(context);
    setState(() => _updating = true);
    try {
      final info = await widget.core.call((api) => api.updateRoutingLists());
      if (!mounted) return;
      setState(() => _info = info);
      showError(context, l.listsUpdated);
    } on CoreApiException catch (e) {
      if (mounted) showError(context, e.message);
    } on CoreUnavailable catch (e) {
      if (mounted) showError(context, describeProblem(l, e));
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final info = _info;
    // When the files were updated ("5 days ago": the oldest), and their
    // names and size.
    final files =
        info?.lists ?? const <({String name, int size, DateTime? updatedAt})>[];
    final dates = [
      for (final f in files)
        if (f.updatedAt != null) f.updatedAt!,
    ]..sort();
    final lines = [
      if (info != null && info.error.isNotEmpty) info.error,
      if (dates.isNotEmpty) l.listsUpdatedAgo(formatSince(l, dates.first)),
      if (files.isNotEmpty)
        [
          ltr(files.map((f) => f.name).join(', ')),
          formatBytes(files.fold(0, (sum, f) => sum + f.size)),
        ].join(' · '),
    ];
    final sources = info?.sources ?? const [];
    // A tap downloads the lists again.
    final lists = _Row(
      icon: Icons.folder_outlined,
      label: l.updateLists,
      value: lines.join('\n'),
      onTap: _updating ? null : _update,
      child: _updating
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.download_rounded),
    );
    if (info == null || sources.isEmpty) return lists;
    return Column(
      children: [
        // Where the lists come from, as in v2rayNG; the country picks its
        // usual one by itself.
        _Choice<String>(
          icon: Icons.cloud_outlined,
          title: l.listSource,
          value: info.source,
          onChanged: (id) {
            final s = sources.firstWhere((s) => s.id == id);
            widget.onSource(s.geositeUrl, s.geoipUrl);
          },
          options: [
            for (final s in sources) (s.id, s.name, null),
            if (info.source.isEmpty) ('', l.listSourceCustom, null),
          ],
        ),
        lists,
      ],
    );
  }
}

/// A rule as written, left to right in a small monospace box.
class _RuleChip extends StatelessWidget {
  const _RuleChip(this.rule);

  final String rule;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          rule,
          style: theme.textTheme.bodySmall?.copyWith(
            fontFamily: 'Consolas',
            fontFamilyFallback: const ['monospace'],
          ),
        ),
      ),
    );
  }
}

/// The rules the chosen country adds by itself, so they are no surprise.
/// How to write a rule, one example per kind.
class _RuleSyntax extends StatelessWidget {
  const _RuleSyntax();

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    // The rules are English, so the guide reads left to right in every
    // language: the rule first, then what it means (in the app's own
    // direction).
    final direction = Directionality.of(context);
    final examples = [
      ('domain:example.com', l.ruleDomain),
      ('full:www.example.com', l.ruleFull),
      ('keyword:bank', l.ruleKeyword),
      ('geosite:ir', l.ruleGeosite),
      ('geoip:ir', l.ruleGeoip),
      ('1.2.3.4  10.0.0.0/8', l.ruleIp),
    ];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        textDirection: TextDirection.ltr,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l.rulesSyntaxTitle,
            textDirection: direction,
            style: theme.textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          for (final (rule, what) in examples)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Wrap(
                textDirection: TextDirection.ltr,
                spacing: 8,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _RuleChip(rule),
                  Text(what, textDirection: direction, style: small),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Where a destination goes, and which rule decides it.
class _DestinationTest extends StatefulWidget {
  const _DestinationTest({required this.core});

  final CoreController core;

  @override
  State<_DestinationTest> createState() => _DestinationTestState();
}

class _DestinationTestState extends State<_DestinationTest> {
  final _target = TextEditingController();
  DestinationTest? _result;
  bool _testing = false;

  @override
  void dispose() {
    _target.dispose();
    super.dispose();
  }

  Future<void> _test() async {
    final target = _target.text.trim();
    if (target.isEmpty) return;
    final l = AppLocalizations.of(context);
    setState(() => _testing = true);
    try {
      final result = await widget.core.call(
        (api) => api.testDestination(target),
      );
      if (mounted) setState(() => _result = result);
    } on CoreApiException catch (e) {
      if (mounted) showError(context, e.message);
    } on CoreUnavailable catch (e) {
      if (mounted) showError(context, describeProblem(l, e));
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final r = _result;
    final (text, color) = switch (r?.route) {
      'direct' => (l.routeDirect, StatusColors.good),
      'block' => (l.routeBlock, StatusColors.bad),
      _ => (l.routeProxy, theme.colorScheme.primary),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _target,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                  labelText: l.testDestination,
                  hintText: l.destinationHint,
                  isDense: true,
                  border: const OutlineInputBorder(),
                ),
                onSubmitted: (_) => _test(),
              ),
            ),
            const SizedBox(width: 12),
            _testing
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : FilledButton.tonal(onPressed: _test, child: Text(l.check)),
          ],
        ),
        if (r != null) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Pill(text, color: color),
              if (r.rule.isNotEmpty)
                Text(l.ruleMatched(r.rule), style: theme.textTheme.bodySmall),
              if (r.resolved.isNotEmpty)
                Text('→ ${r.resolved}', style: theme.textTheme.bodySmall),
              if (r.portRefused)
                Text(
                  l.portRefusedNote,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: StatusColors.bad,
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _DnsProviderDialog extends StatefulWidget {
  const _DnsProviderDialog({this.provider});

  final Map<String, Object?>? provider;

  @override
  State<_DnsProviderDialog> createState() => _DnsProviderDialogState();
}

class _DnsProviderDialogState extends State<_DnsProviderDialog> {
  late final _name = TextEditingController(
    text: widget.provider?['name'] as String? ?? '',
  );
  late final _servers = TextEditingController(
    text: [
      for (final server
          in (widget.provider?['servers'] as List<Object?>? ?? const []))
        '$server',
    ].join('\n'),
  );
  final _form = GlobalKey<FormState>();

  @override
  void dispose() {
    _name.dispose();
    _servers.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = MobileStrings.of(context);
    return AlertDialog(
      icon: const Icon(Icons.dns_rounded),
      title: Text(widget.provider == null
          ? strings.dnsAddProvider
          : strings.dnsEditProvider),
      content: SizedBox(
        width: 400,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _name,
                autofocus: true,
                decoration: InputDecoration(labelText: strings.dnsProviderName),
                validator: (value) => (value ?? '').trim().isEmpty
                    ? strings.dnsProviderNameRequired
                    : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _servers,
                minLines: 2,
                maxLines: 5,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(
                  labelText: strings.dnsProviderServers,
                  hintText: 'https://1.1.1.1/dns-query\n tls://1.1.1.1',
                  helperText: strings.dnsProviderServersHint,
                ),
                validator: (value) {
                  final servers = _lines(value ?? '');
                  if (servers.isEmpty) return strings.dnsProviderServersRequired;
                  for (final server in servers) {
                    if (!_validDnsServer(server)) {
                      return strings.dnsProviderServerInvalid;
                    }
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(AppLocalizations.of(context).cancel),
        ),
        FilledButton(
          onPressed: () {
            if (!_form.currentState!.validate()) return;
            Navigator.pop(context, <String, Object?>{
              'name': _name.text.trim(),
              'servers': _lines(_servers.text),
            });
          },
          child: Text(AppLocalizations.of(context).save),
        ),
      ],
    );
  }
}

class _SavedDnsProvider extends StatefulWidget {
  const _SavedDnsProvider({
    required this.name,
    required this.servers,
    required this.active,
    required this.onApply,
    required this.onEdit,
    required this.onRemove,
    required this.core,
  });

  final String name;
  final List<String> servers;
  final bool active;
  final VoidCallback onApply;
  final VoidCallback onEdit;
  final VoidCallback onRemove;
  final CoreController core;

  @override
  State<_SavedDnsProvider> createState() => _SavedDnsProviderState();
}

class _SavedDnsProviderState extends State<_SavedDnsProvider> {
  bool _testing = false;
  int? _averageMs;
  String? _error;

  Future<void> _benchmark() async {
    setState(() {
      _testing = true;
      _error = null;
      _averageMs = null;
    });
    try {
      final results = await widget.core.call(
        (api) => api.testDns(widget.servers),
      );
      final times = [
        for (final result in results)
          if (result.error.isEmpty) result.ms,
      ];
      if (!mounted) return;
      setState(() {
        if (times.isEmpty) {
          _error = MobileStrings.of(context).dnsBenchmarkFailed;
        } else {
          _averageMs = times.reduce((a, b) => a + b) ~/ times.length;
        }
      });
    } on CoreApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on CoreUnavailable catch (e) {
      if (mounted) {
        setState(() => _error = describeProblem(AppLocalizations.of(context), e));
      }
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = MobileStrings.of(context);
    final theme = Theme.of(context);
    final average = _averageMs;
    final error = _error;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  widget.active ? Icons.check_circle_rounded : Icons.dns_outlined,
                  size: 18,
                  color: widget.active ? StatusColors.good : null,
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(widget.name, style: theme.textTheme.titleSmall)),
                IconButton(
                  tooltip: strings.dnsEditProvider,
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onEdit,
                  icon: const Icon(Icons.edit_outlined, size: 18),
                ),
                IconButton(
                  tooltip: AppLocalizations.of(context).remove,
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onRemove,
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                ),
              ],
            ),
            Text(
              ltr(widget.servers.join(' · ')),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: widget.active ? null : widget.onApply,
                  icon: const Icon(Icons.check_rounded, size: 16),
                  label: Text(strings.dnsUseProvider),
                ),
                TextButton.icon(
                  onPressed: _testing ? null : _benchmark,
                  icon: _testing
                      ? const SizedBox.square(
                          dimension: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.speed_rounded, size: 16),
                  label: Text(strings.dnsBenchmark),
                ),
              ],
            ),
            if (average != null)
              Text(strings.dnsBenchmarkResult(average), style: theme.textTheme.bodySmall),
            if (error != null)
              Text(error, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
          ],
        ),
      ),
    );
  }
}

/// Resolves the program's own names through the chosen DNS servers and the
/// system's, side by side.
class _DnsTest extends StatefulWidget {
  const _DnsTest({required this.core, required this.servers});

  final CoreController core;
  final List<String> servers;

  @override
  State<_DnsTest> createState() => _DnsTestState();
}

class _DnsTestState extends State<_DnsTest> {
  List<DnsTestHost>? _results;
  bool _testing = false;

  Future<void> _test() async {
    final l = AppLocalizations.of(context);
    setState(() => _testing = true);
    try {
      final results = await widget.core.call(
        (api) => api.testDns(widget.servers),
      );
      if (mounted) setState(() => _results = results);
    } on CoreApiException catch (e) {
      if (mounted) showError(context, e.message);
    } on CoreUnavailable catch (e) {
      if (mounted) showError(context, describeProblem(l, e));
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final results = _results;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton.icon(
            onPressed: _testing ? null : _test,
            icon: _testing
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.play_arrow_rounded, size: 18),
            label: Text(l.testDns),
          ),
        ),
        if (results != null && results.isNotEmpty) ...[
          const SizedBox(height: 12),
          _DnsSummary(results: results),
          const SizedBox(height: 8),
          for (final r in results)
            Directionality(
              textDirection: TextDirection.ltr,
              child: _DnsResultRow(result: r),
            ),
        ],
      ],
    );
  }
}

/// Whether the network's DNS answered [r] with a filtering address (the
/// core decides). Other differences are normal: large services answer by
/// location.
bool _filteredAnswer(DnsTestHost r) => r.filtered;

/// A DNS server's name for people: the well-known ones by their company.
String _dnsServerName(String source) {
  if (source.isEmpty || source == 'system') return '';
  const known = {
    '1.1.1.1': 'Cloudflare',
    '1.0.0.1': 'Cloudflare',
    '8.8.8.8': 'Google',
    '8.8.4.4': 'Google',
    '9.9.9.9': 'Quad9',
    '149.112.112.112': 'Quad9',
  };
  for (final e in known.entries) {
    if (source.contains(e.key)) return e.value;
  }
  return Uri.tryParse(source)?.host.isNotEmpty == true
      ? Uri.parse(source).host
      : source;
}

/// The test in one line: whether the chosen servers answered, through
/// which, and whether the network's own DNS answered otherwise.
class _DnsSummary extends StatelessWidget {
  const _DnsSummary({required this.results});

  final List<DnsTestHost> results;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final failed = results.where((r) => r.error.isNotEmpty).length;
    final differs = results.where(_filteredAnswer).length;
    final server = results
        .map((r) => _dnsServerName(r.source))
        .firstWhere((n) => n.isNotEmpty, orElse: () => '');
    final (icon, color, title) = failed > 0
        ? (
            Icons.error_outline_rounded,
            StatusColors.bad,
            l.dnsSummaryFailed(failed),
          )
        : differs > 0
        ? (Icons.shield_outlined, StatusColors.busy, l.dnsSummaryOk)
        : (Icons.verified_outlined, StatusColors.good, l.dnsSummaryOk);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  [title, if (server.isNotEmpty) l.dnsVia(server)].join(' · '),
                  style: theme.textTheme.titleSmall,
                ),
                if (differs > 0) ...[
                  const SizedBox(height: 4),
                  Text(
                    l.dnsSummaryDiffers(differs),
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One name of the test: what it is for, the address found and how fast,
/// and the network's own DNS beside it when it answered otherwise.
class _DnsResultRow extends StatelessWidget {
  const _DnsResultRow({required this.result});

  final DnsTestHost result;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final r = result;
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final ok = r.error.isEmpty;
    final filtered = _filteredAnswer(r);
    String addrs(List<String> a) => a.isEmpty
        ? '—'
        : [a.first, if (a.length > 1) '+${a.length - 1}'].join(' ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              !ok
                  ? Icons.cancel_rounded
                  : filtered
                  ? Icons.warning_amber_rounded
                  : Icons.check_circle_rounded,
              size: 18,
              color: !ok
                  ? StatusColors.bad
                  : filtered
                  ? StatusColors.busy
                  : StatusColors.good,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  r.role.isNotEmpty ? r.role : r.host,
                  style: theme.textTheme.titleSmall,
                ),
                Text(ltr(r.host), style: muted),
                const SizedBox(height: 4),
                Text(
                  ok
                      ? '${l.dnsAnswer} ${ltr(addrs(r.addrs))}'
                      : '${l.dnsAnswer} ${r.error}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: ok ? null : StatusColors.bad,
                  ),
                ),
                // The network's own answer when it differs; a warning only
                // when it is a filtering address.
                if (r.differs && r.systemAddrs.isNotEmpty)
                  Text(
                    [
                      '${l.dnsNetworkAnswer} ${ltr(addrs(r.systemAddrs))}',
                      if (filtered) l.dnsFiltered,
                    ].join(' · '),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: filtered
                          ? StatusColors.busy
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          if (ok)
            Text(
              l.milliseconds(r.ms),
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}

/// Shows the device's local Wi-Fi/Hotspot IP and copyable proxy port when
/// listening on all interfaces (`0.0.0.0:<port>`).
class _LanPreviewRow extends StatefulWidget {
  const _LanPreviewRow({required this.port});

  final int port;

  @override
  State<_LanPreviewRow> createState() => _LanPreviewRowState();
}

class _LanPreviewRowState extends State<_LanPreviewRow> {
  String? _ip;

  @override
  void initState() {
    super.initState();
    lanAddress().then((ip) {
      if (mounted) setState(() => _ip = ip);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final ms = MobileStrings.of(context);
    final ip = _ip;
    final addr = ip == null ? null : '$ip:${widget.port}';
    return ListTile(
      leading: const Icon(Icons.wifi_tethering_rounded),
      title: Text(ms.hotspotShareTitle),
      subtitle: Text(
        addr == null
            ? ms.hotspotShareNoIp
            : ms.hotspotShareAddress(ltr(addr)),
      ),
      trailing: addr == null
          ? null
          : IconButton(
              tooltip: l.copyAll,
              icon: const Icon(Icons.copy_rounded, size: 18),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: addr));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(l.copied(addr)),
                    behavior: SnackBarBehavior.floating,
                    duration: const Duration(seconds: 2),
                  ),
                );
              },
            ),
    );
  }
}

class _NewBadge extends StatelessWidget {
  const _NewBadge();

  @override
  Widget build(BuildContext context) {
    final p = PersianColors.of(context);
    if (p.isAchaemenid) {
      final bg = Color.alphaBlend(
        p.goldAccent.withValues(alpha: 0.22),
        p.stoneSurface,
      );
      final fg = PersianColors.ensureReadable(p.goldAccent, bg);
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: fg.withValues(alpha: 0.6)),
        ),
        child: Text(
          'NEW',
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w900,
            color: fg,
            letterSpacing: 0.6,
            height: 1.1,
          ),
        ),
      );
    }

    final start = p.goldAccent;
    final fg = PersianColors.contrastForeground(start);
    final end = PersianColors.ensureReadable(p.lapisAccent, fg, minRatio: 4.5);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [start, end],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        'NEW',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w900,
          color: fg,
          letterSpacing: 0.6,
          height: 1.1,
        ),
      ),
    );
  }
}

class _ExtensionL10n {
  _ExtensionL10n(this.lang);
  final String lang;

  static _ExtensionL10n ofLang(String localeName) {
    final code = localeName.split('_').first.toLowerCase();
    return _ExtensionL10n(code);
  }

  String get title => switch (lang) {
    'fa' => 'افزونه مرورگر',
    'ar' => 'إضافة المتصفح',
    'ru' => 'Расширение для браузера',
    'tr' => 'Tarayıcı Eklentisi',
    'zh' => '浏览器扩展',
    'de' => 'Browser-Erweiterung',
    'fr' => 'Extension de navigateur',
    'es' => 'Extensión de navegador',
    _ => 'Browser Extension',
  };

  String get guideTitle => switch (lang) {
    'fa' => 'راهنمای راه‌اندازی گام‌به‌گام',
    'ar' => 'دليل الإعداد خطوة بخطوة',
    'ru' => 'Пошаговое руководство по настройке',
    'tr' => 'Adım Adım Kurulum Kılavuzu',
    _ => 'Step-by-Step Setup Guide',
  };

  String get step1Title => switch (lang) {
    'fa' => 'نصب افزونه در مرورگر',
    'ar' => 'تثبيت الإضافة في المتصفح',
    'ru' => 'Установите расширение в браузер',
    'tr' => 'Eklentiyi Tarayıcıya Yükleyin',
    _ => 'Install Extension in Browser',
  };

  String get step1Desc => switch (lang) {
    'fa' => 'فایل افزونه IceDragon را از پوشه برنامه بردارید و در مرورگر Chrome یا Firefox لود کنید.',
    'ar' => 'قم بتحميل ملف إضافة IceDragon من مجلد التطبيق في متصفح Chrome أو Firefox.',
    'ru' => 'Загрузите файл расширения IceDragon из папки приложения в Chrome или Firefox.',
    'tr' => 'Uygulama klasöründeki IceDragon eklenti dosyasını Chrome veya Firefox\'a yükleyin.',
    _ => 'Load the IceDragon extension from the app folder into Chrome or Firefox.',
  };

  String get openFolderBtn => switch (lang) {
    'fa' => 'باز کردن پوشه افزونه',
    'ar' => 'فتح مجلد الإضافة',
    'ru' => 'Открыть папку расширения',
    'tr' => 'Eklenti Klasörünü Aç',
    'zh' => '打开扩展文件夹',
    'de' => 'Erweiterungsordner öffnen',
    'fr' => 'Ouvrir le dossier de l\'extension',
    'es' => 'Abrir carpeta de la extensión',
    _ => 'Open Extension Folder',
  };

  String get step2Title => switch (lang) {
    'fa' => 'روشن بودن اپلیکیشن دسکتاپ',
    'ar' => 'إبقاء التطبيق قيد التشغيل',
    'ru' => 'Запустите приложение IceDragon',
    'tr' => 'IceDragon Uygulamasını Açık Tutun',
    'zh' => '保持桌面应用运行',
    'de' => 'Desktop-App aktiv halten',
    'fr' => 'Garder l\'application active',
    'es' => 'Mantener la aplicación activa',
    _ => 'Keep IceDragon App Running',
  };

  String get step2Desc => switch (lang) {
    'fa' => 'نیازی به هیچ کد ورود یا توکنی نیست! با روشن بودن برنامه، افزونه به طور کاملاً خودکار و مستقل متصل می‌شود.',
    'ar' => 'لا حاجة لأي رمز دخول أو إعدادات! تتصل الإضافة تلقائيًا بالكامل طالما أن هذا التطبيق قيد التشغيل.',
    'ru' => 'Никаких токенов не требуется! Расширение подключается полностью автоматически при запущенном приложении.',
    'tr' => 'Herhangi bir giriş koduna gerek yok! Uygulama açık olduğu sürece eklenti otomatik olarak bağlanır.',
    'zh' => '无需任何登录令牌或设置！只要此应用处于运行状态，扩展程序就会完全自动连接。',
    'de' => 'Kein Token oder Setup erforderlich! Die Erweiterung verbindet sich völlig automatisch.',
    'fr' => 'Aucun jeton requis ! L\'extension se connecte automatiquement tant que l\'application est active.',
    'es' => '¡No se requiere ningún token! La extensión se conecta automáticamente mientras la app esté abierta.',
    _ => 'No login token or setup needed! The extension connects completely automatically while this app is running.',
  };

  String get step3Title => switch (lang) {
    'fa' => 'اتصال امن و سریع',
    'ar' => 'اتصال آمن وسريع',
    'ru' => 'Безопасное и быстрое подключение',
    'tr' => 'Güvenli ve Hızlı Bağlantı',
    'zh' => '安全快速连接',
    'de' => 'Sicher und schnell verbinden',
    'fr' => 'Connexion sécurisée et rapide',
    'es' => 'Conexión segura y rápida',
    _ => 'Connect and Enjoy',
  };

  String get step3Desc => switch (lang) {
    'fa' => 'روی دکمه پاور در افزونه کلیک کنید تا فقط ترافیک مرورگر با دور زدن فیلترینگ آزاد شود.',
    'ar' => 'انقر على زر الطاقة في الإضافة لتمرير حركة مرور المتصفح فقط بأمان وسرعة.',
    'ru' => 'Нажмите кнопку питания в расширении, чтобы проксировать только трафик браузера.',
    'tr' => 'Yalnızca tarayıcı trafiğinizi yönlendirmek için eklentideki güç düğmesine tıklayın.',
    'zh' => '点击扩展程序中的电源按钮，仅代理浏览器流量并畅享网络。',
    'de' => 'Klicken Sie auf den Power-Button in der Extension, um nur Browser-Traffic zu tunneln.',
    'fr' => 'Cliquez sur le bouton d\'alimentation de l\'extension pour router uniquement le trafic du navigateur.',
    'es' => 'Haz clic en el botón de encendido de la extensión para enrutar solo el tráfico del navegador.',
    _ => 'Click the power button in the extension to route only your browser traffic securely.',
  };

  String get statusTitle => switch (lang) {
    'fa' => 'پروکسی محلی فعال و آماده اتصال',
    'ar' => 'البروكسي المحلي نشط وجاهز للاتصال',
    'ru' => 'Локальный прокси активен и готов',
    'tr' => 'Yerel Proxy Aktif ve Bağlantıya Hazır',
    'zh' => '本地代理已激活并就绪',
    'de' => 'Lokaler Proxy aktiv & bereit',
    'fr' => 'Proxy local actif et prêt',
    'es' => 'Proxy local activo y listo',
    _ => 'Local Proxy Active & Ready',
  };

  String get statusDesc => switch (lang) {
    'fa' => 'اتصال خودکار بدون نیاز به توکن • ترافیک فقط از داخل مرورگر عبور می‌کند',
    'ar' => 'اتصال تلقائي دون الحاجة لرمز • يمرر حركة مرور المتصفح فقط دون المساس بالنظام',
    'ru' => 'Автоподключение без токенов • Проксирует только трафик браузера',
    'tr' => 'Token olmadan otomatik bağlantı • Yalnızca tarayıcı trafiği yönlendirilir',
    'zh' => '无需令牌自动连接 • 仅代理浏览器流量，系统其余部分不受影响',
    'de' => 'Automatische Verbindung ohne Token • Leitet nur Browser-Datenverkehr weiter',
    'fr' => 'Connexion automatique sans jeton • Reste transparent pour le reste du système',
    'es' => 'Conexión automática sin token • Solo enruta el tráfico del navegador',
    _ => 'Auto-connects without tokens • Routes only browser traffic',
  };

  String get copyPortBtn => switch (lang) {
    'fa' => 'کپی آدرس',
    'ar' => 'نسخ العنوان',
    'ru' => 'Копировать',
    'tr' => 'Kopyala',
    'zh' => '复制地址',
    'de' => 'Kopieren',
    'fr' => 'Copier',
    'es' => 'Copiar',
    _ => 'Copy Address',
  };

  String get copiedToast => switch (lang) {
    'fa' => 'آدرس پروکسی در کلیپ‌بورد کپی شد!',
    'ar' => 'تم نسخ عنوان البروكسي إلى الحافظة!',
    'ru' => 'Адрес прокси скопирован в буфер обмена!',
    'tr' => 'Proxy adresi panoya kopyalandı!',
    'zh' => '代理地址已复制到剪贴板！',
    'de' => 'Proxy-Adresse in die Zwischenablage kopiert!',
    'fr' => 'Adresse du proxy copiée dans le presse-papiers !',
    'es' => '¡Dirección del proxy copiada al portapapeles!',
    _ => 'Proxy address copied to clipboard!',
  };
}
