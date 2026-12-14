import '../mobile/connection_timer.dart';
import 'dart:io';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_settings.dart';
import '../core/android_core.dart';
import '../core/core_controller.dart';
import '../core/license_service.dart';
import '../core/updates.dart';
import '../core/models.dart';
import '../core/ports.dart';
import '../l10n/app_localizations.dart';
import '../mobile/connection_doctor.dart';
import '../mobile/location_ping_cache.dart';
import '../mobile/mobile_strings.dart';
import '../mobile/mobile_theme.dart';
import '../mobile/speed_sparkline.dart';
import '../platform.dart';
import 'browser_signin.dart';
import 'connection_mode.dart';
import 'dns_servers_page.dart';
import 'format.dart';
import 'multi_engine_sections.dart';
import 'port_dialog.dart';
import 'qr_code.dart';
import 'widgets.dart';

const _homeDnsPresets = <String, List<String>>{
  'Automatic': [
    'https://1.1.1.1/dns-query',
    'https://8.8.8.8/dns-query',
    'https://9.9.9.9/dns-query',
  ],
  'Cloudflare': ['https://1.1.1.1/dns-query', 'https://1.0.0.1/dns-query'],
  'Google': ['https://8.8.8.8/dns-query', 'https://8.8.4.4/dns-query'],
  'Quad9': ['https://9.9.9.9/dns-query', 'https://149.112.112.112/dns-query'],
  'OpenDNS': ['208.67.222.222', '208.67.220.220'],
  'CleanBrowsing': ['185.228.168.9', '185.228.169.9'],
  'Shecan': ['178.22.122.100', '185.51.200.2'],
  'Electro': ['78.157.42.100', '78.157.42.101'],
  'Begzar': ['185.55.226.26', '185.55.225.25'],
  'Radar Game': ['10.202.10.10'],
  'AdGuard': ['94.140.14.14', '94.140.15.15'],
  'AdGuard Family': ['94.140.14.15', '94.140.15.16'],
  'NextDNS': ['45.90.28.0', '45.90.30.0'],
  'Verisign': ['64.6.64.6', '64.6.65.6'],
  'Comodo Secure': ['8.26.56.26', '8.20.247.20'],
  'UncensoredDNS': ['91.239.100.100', '89.233.43.71'],
  'Control D': ['76.76.2.0', '76.76.10.0'],
  'Neustar': ['156.154.70.1', '156.154.71.1'],
};

Future<void> _saveHomeDns(CoreController core, List<String> servers) async {
  await core.editSettings((config) {
    final dns = config['dns'];
    if (dns is Map<String, Object?>) {
      dns['servers'] = servers;
    } else {
      config['dns'] = {'servers': servers};
    }
  });
}

Future<void> _chooseHomeDns(
  BuildContext context,
  CoreController core,
  AppSettings settings, {
  bool findFastest = false,
}) async {
  final providers = <({String name, List<String> servers})>[
    for (final entry in _homeDnsPresets.entries)
      (name: entry.key, servers: entry.value),
    for (final provider in settings.customDnsProviders)
      (
        name: provider['name'] as String,
        servers: [
          for (final server in provider['servers'] as List<Object?>) '$server',
        ],
      ),
  ];
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => DnsServersPage(
        core: core,
        settings: settings,
        providers: providers,
        findFastest: findFastest,
        onChoose: (chosen) async {
          await _saveHomeDns(core, chosen.servers);
          settings.update(
            homeDnsName: chosen.name,
            homeDnsServers: chosen.servers,
            homeConnectionMode: 'dns',
            homeDnsEnabled: true,
          );
        },
      ),
    ),
  );
}

/// The home page: the switch, the state, where the traffic goes, and the
/// data used; the phone's (_PhoneHome) and the computer's (_DesktopHome)
/// share the look, not the logic. Developer mode adds the details.
class OverviewPage extends StatelessWidget {
  const OverviewPage({
    super.key,
    required this.core,
    required this.settings,
    this.onOpenServers,
    this.onOpenAccounts,
    this.onOpenConnection,
    this.onOpenUpstreamProxy,
    this.onOpenDns,
    this.onOpenPro,
    this.onOpenSettings,
    this.onOpenExtension,
    this.phone = false,
  });

  final CoreController core;
  final AppSettings settings;

  /// The phone layout: a colored hero and the data left (_PhoneHome).
  final bool phone;

  /// Opens the server list and the accounts from the home page's cards (a
  /// page on the phone, a tab on the computer).
  final VoidCallback? onOpenServers;
  final VoidCallback? onOpenAccounts;

  /// Opens the connection settings, when Mozilla's servers are blocked.
  final VoidCallback? onOpenConnection;
  final VoidCallback? onOpenUpstreamProxy;
  final VoidCallback? onOpenDns;
  final VoidCallback? onOpenPro;
  final VoidCallback? onOpenSettings;

  /// Opens the browser extension section in settings.
  final VoidCallback? onOpenExtension;

  @override
  Widget build(BuildContext context) {
    final status = core.status;
    if (status == null) {
      return const SizedBox.shrink();
    }
    final showIp = settings.showPublicIp;
    if (phone) {
      return _PhoneHome(
        core: core,
        status: status,
        showIp: showIp,
        settings: settings,
        onOpenServers: onOpenServers,
        onOpenAccounts: onOpenAccounts,
        onOpenConnection: onOpenConnection,
        onOpenUpstreamProxy: onOpenUpstreamProxy,
        onOpenDns: onOpenDns,
        onOpenPro: onOpenPro,
        onOpenSettings: onOpenSettings,
        onOpenExtension: onOpenExtension,
      );
    }
    return _DesktopHome(
      core: core,
      status: status,
      showIp: showIp,
      settings: settings,
      onOpenServers: onOpenServers,
      onOpenAccounts: onOpenAccounts,
      onOpenConnection: onOpenConnection,
      onOpenUpstreamProxy: onOpenUpstreamProxy,
      onOpenDns: onOpenDns,
      onOpenPro: onOpenPro,
      onOpenExtension: onOpenExtension,
    );
  }
}

/// Opens the connection settings under "Mozilla's servers are blocked":
/// HTTP/2, HTTP/3, or HTTP/1.1, one of which a network may let through.
class _ConnectionSettingsButton extends StatelessWidget {
  const _ConnectionSettingsButton({required this.onPressed, this.label});

  final VoidCallback onPressed;

  /// The button's text; "Connection settings" without it.
  final String? label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Center(
      child: TextButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.tune_rounded, size: 18),
        label: Text(label ?? AppLocalizations.of(context).connectionSettings),
      ),
    ),
  );
}

/// Under "This location isn't available for your account": switches to
/// Mozilla's recommended location (an empty `proxy.country`).
class _RecommendedLocationButton extends StatelessWidget {
  const _RecommendedLocationButton({required this.core});

  final CoreController core;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Center(
      child: TextButton.icon(
        onPressed: () => runShowingErrors(context, () => core.setLocation('')),
        icon: const Icon(Icons.public_rounded, size: 18),
        label: Text(AppLocalizations.of(context).useRecommendedLocation),
      ),
    ),
  );
}

/// An amber box when another program (another VPN or proxy) replaced the
/// system proxy the core set, so applications no longer use the VPN; the
/// button takes it back. The core never does that by itself.
class _SystemProxyTakenNote extends StatelessWidget {
  const _SystemProxyTakenNote({required this.core, required this.by});

  final CoreController core;

  /// What the system proxy points at now; empty when it was turned off.
  final String by;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ProblemBox(
            text: by.isEmpty
                ? l.systemProxyTakenOff
                : l.systemProxyTakenBy(ltr(by)),
            color: StatusColors.busy,
            icon: Icons.warning_amber_rounded,
          ),
          const SizedBox(height: 6),
          TextButton.icon(
            onPressed: () =>
                runShowingErrors(context, () => core.setSystemProxy('set')),
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: Text(l.setSystemProxyAgain),
          ),
        ],
      ),
    );
  }
}

/// An amber box when the public IP is in another country than the chosen
/// one: a hint, not an error; the connection works.
class _ExitMismatchNote extends StatelessWidget {
  const _ExitMismatchNote({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: _ProblemBox(
      text: text,
      color: StatusColors.busy,
      icon: Icons.warning_amber_rounded,
    ),
  );
}

/// The widest a [_ProblemBox] grows.
const _problemBoxWidth = 460.0;

/// A home-page problem in a tinted box, so it stands out from the ordinary
/// A clear expandable banner for connection failures and diagnostic notes.
/// Tapping reveals technical error details inline without overlapping nearby buttons.
class _ProblemBox extends StatefulWidget {
  const _ProblemBox({
    required this.text,
    required this.color,
    required this.icon,
    this.tooltip = '',
  });

  final String text;
  final Color color;
  final IconData icon;

  /// Technical reason shown cleanly inline when expanded or tapped.
  final String tooltip;

  @override
  State<_ProblemBox> createState() => _ProblemBoxState();
}

class _ProblemBoxState extends State<_ProblemBox> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = Color.lerp(widget.color, dark ? Colors.white : Colors.black, 0.25)!;
    final hasDetail = widget.tooltip.trim().isNotEmpty;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _problemBoxWidth),
        child: Material(
          color: widget.color.withValues(alpha: dark ? 0.16 : 0.10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: widget.color.withValues(alpha: 0.42)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: hasDetail ? () => setState(() => _expanded = !_expanded) : null,
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(12, 9, 12, 9),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(widget.icon, size: 18, color: widget.color),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.text,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: ink, fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (hasDetail)
                        Icon(
                          _expanded
                              ? Icons.expand_less_rounded
                              : Icons.info_outline_rounded,
                          size: 16,
                          color: widget.color,
                        ),
                    ],
                  ),
                  if (hasDetail && _expanded) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: (dark ? Colors.black : Colors.white)
                            .withValues(alpha: 0.25),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: SelectableText(
                        widget.tooltip,
                        textDirection: TextDirection.ltr,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: ink.withValues(alpha: 0.9),
                          fontFamily: 'monospace',
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The accounts page, from the power button without an account; the
/// sign-in form when no page is given.
void _openAccounts(
  BuildContext context,
  CoreController core,
  AppSettings settings,
  VoidCallback? onOpenAccounts,
) {
  if (onOpenAccounts != null) {
    onOpenAccounts();
  } else {
    startAddAccount(context, core, settings);
  }
}

/// The core handles the initial connection while an explicit attempt is pending.
void _testAfterPowerOn(CoreController core) {
  final status = core.status;
  if (status != null && status.proxyOn && !status.connectPending) {
    unawaited(core.runTest().catchError((_) {}));
  }
}

/// The computer's home: the phone's look with the computer's logic. The
/// button turns the proxy on or off (off closes its port and gives Windows
/// its own proxy setting back); the mode chooses who uses it: Proxy, apps
/// set up by hand, or System proxy, Windows too. Switching modes never
/// disconnects. "Connecting" in orange until a test confirms the
/// connection. Where the traffic goes and the data used are in cards; the
/// email is on the accounts page.
class _DesktopHome extends StatelessWidget {
  const _DesktopHome({
    required this.core,
    required this.status,
    required this.showIp,
    required this.settings,
    this.onOpenServers,
    this.onOpenAccounts,
    this.onOpenConnection,
    this.onOpenUpstreamProxy,
    this.onOpenDns,
    this.onOpenPro,
    this.onOpenExtension,
  });

  final CoreController core;
  final CoreStatus status;

  /// Settings, Show the public IP.
  final bool showIp;
  final AppSettings settings;
  final VoidCallback? onOpenServers;
  final VoidCallback? onOpenAccounts;
  final VoidCallback? onOpenConnection;
  final VoidCallback? onOpenUpstreamProxy;
  final VoidCallback? onOpenDns;
  final VoidCallback? onOpenPro;
  final VoidCallback? onOpenExtension;

  /// The connection mode shown as chosen; changing it (chooseConnectionMode)
  /// keeps the proxy running and connected.
  String get _mode => connectionModeShown(status);

  /// The button: off, or on with a test that confirms the connection.
  Future<void> _power(bool on) async {
    if (on && Updates.isCriticalLocked) return;
    if (on && defaultTargetPlatform == TargetPlatform.android) {
      if (settings.homeConnectionMode == 'dns') {
        settings.update(homeConnectionMode: 'vpn', homeDnsEnabled: false);
      }
    }
    await core.setOn(on);
    if (on) {
      _testAfterPowerOn(core);
      unawaited(LicenseService.syncStatus(settings));
    }
  }

  Future<void> _setDnsMode(BuildContext context, bool on) async {
    if (on && Updates.isCriticalLocked) return;
    if (on && settings.homeDnsServers.isEmpty) {
      await _chooseHomeDns(context, core, settings);
      return;
    }
    settings.update(homeConnectionMode: 'dns', homeDnsEnabled: on);
    if (on) {
      unawaited(LicenseService.syncStatus(settings));
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        await AndroidCore.setDnsOn(on);
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    SpeedHistory.record(status);
    final base = Theme.of(context);
    final p = _HomePalette.resolve(base.brightness, settings.themeStyle);
    final page = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [p.top, p.bottom],
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            top: -140,
            left: -120,
            child: _Glow(
              color: _accent(p),
              size: 420,
              alpha: p.dark ? 0.22 : 0.18,
            ),
          ),
          Positioned(
            top: 120,
            right: -160,
            child: _Glow(
              color: p.second,
              size: 360,
              alpha: p.dark ? 0.14 : 0.15,
            ),
          ),
          Positioned(
            bottom: -120,
            left: 40,
            child: _Glow(
              color: p.third,
              size: 320,
              alpha: p.dark ? 0.10 : 0.10,
            ),
          ),
          Positioned.fill(
            child: LayoutBuilder(
              builder: (context, viewport) => SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 14, 22, 24),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: viewport.maxWidth >= 820 ? 980 : 620,
                    ),
                    child: _content(context, p, wide: viewport.maxWidth >= 740),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    return page;
  }

  bool get _running => status.state.phase == Phase.running;

  /// The core is connecting, or the proxy still needs a passing test.
  bool get _confirming =>
      status.connectPending ||
      (status.proxyOn && _running && !status.confirmedBy(core.lastTest));

  Color _accent(_HomePalette p) => switch (status.state.phase) {
    _ when status.connectPending => p.busy,
    _ when !status.proxyOn => p.idle,
    Phase.error => p.error,
    Phase.running when _confirming => p.busy,
    Phase.running => p.connected,
    Phase.starting => p.busy,
    _ => p.idle,
  };

  Widget _content(BuildContext context, _HomePalette p, {bool wide = false}) {
    final l = AppLocalizations.of(context);
    final ms = MobileStrings.of(context);
    final theme = Theme.of(context);
    final look = PhaseLook.of(l, status);
    final proxy = status.proxy;
    final on = status.proxyOn;
    final confirming = _confirming;
    final test = status.isCurrentTest(core.lastTest) ? core.lastTest : null;
    final noNetwork = !status.connectPending && status.noNetwork && on;
    final failing =
        !status.connectPending &&
        confirming &&
        ((proxy?.wakeError.isNotEmpty ?? false) || test?.ok == false);
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final isProfileEngine = status.engineMode == 'profiles';
    final profName = status.activeProfile?.name;
    final failure = failing
        ? failureText(
            l,
            proxy,
            test,
            isProfileEngine: isProfileEngine,
            profileName: profName,
            isFa: isFa,
          )
        : null;
    final gaveUp = !on && status.connectFailure.isNotEmpty;
    final dnsMode = settings.homeConnectionMode == 'dns';
    final dnsOn = dnsMode && settings.homeDnsEnabled;
    final connected = !dnsMode && on && _running && !confirming;
    final accent = dnsMode ? p.second : _accent(p);
    final ip = !showIp
        ? ''
        : status.exit?.ipv4.isNotEmpty == true
        ? status.exit!.ipv4
        : status.exit?.ipv6 ?? '';
    final place = homeLocation(l, status, connected: connected);
    final mismatch = exitMismatchText(l, status);
    final cards = [
      _PlaceCard(
        palette: p,
        compact: true,
        place: place,
        accent: accent,
        onTap: onOpenServers,
      ),
      _HomeData(
        status: status,
        palette: p,
        onTap: onOpenAccounts,
        compact: true,
      ),
    ];

    final engineBadgeText = dnsMode
        ? 'DNS'
        : status.engineMode == 'tg_proxy'
        ? 'TG PROXY'
        : isProfileEngine && status.activeProfile != null
        ? status.activeProfile!.protocol.toUpperCase()
        : 'MOZILLA';

    final timerActive =
        settings.connectionTimerEndMillis > DateTime.now().millisecondsSinceEpoch;

    final topBar = Row(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: p.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: accent.withValues(alpha: 0.45)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
              ),
              const SizedBox(width: 7),
              Text(
                engineBadgeText,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: p.text,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (connected && proxy != null && proxy.transport.isNotEmpty) ...[
                const SizedBox(width: 6),
                Text(
                  '· ${ltr(proxy.transport.toUpperCase())}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: accent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ],
          ),
        ),
        const Spacer(),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerEnd,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (onOpenExtension != null) ...[
                  _ExtensionPill(palette: p, onTap: onOpenExtension!),
                  const SizedBox(width: 8),
                ],
                if (status.totalAccounts > 0 || isProfileEngine) ...[
                  _HomePill(
                    palette: p,
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () => showConnectionDoctorSheet(context, core),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.auto_fix_high_rounded, size: 16, color: p.second),
                            const SizedBox(width: 6),
                            Text(
                              ms.smartDoctorShort,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: p.text,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _HomePill(
                    palette: p,
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () {
                          if (!settings.proActive) {
                            onOpenPro?.call();
                            return;
                          }
                          showConnectionTimerSheet(
                            context: context,
                            settings: settings,
                            core: core,
                          );
                        },
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.timer_outlined,
                              size: 16,
                              color: timerActive ? p.busy : p.second,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              timerActive
                                  ? ConnectionTimerManager.remainingFormatted(
                                      settings.connectionTimerEndMillis,
                                    )
                                  : (isFa ? 'تایمر' : 'Timer'),
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: timerActive ? p.busy : p.text,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
                if (onOpenPro != null) ...[
                  const SizedBox(width: 8),
                  _ProPill(palette: p, onTap: onOpenPro!),
                ],
              ],
            ),
          ),
        ),
      ],
    );

    final heroDeck = Container(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: (dnsMode ? dnsOn : on)
              ? accent.withValues(alpha: 0.45)
              : p.cardBorder,
        ),
        boxShadow: [
          BoxShadow(
            color: (p.dark ? Colors.black : const Color(0xFF1E293B))
                .withValues(alpha: p.dark ? 0.35 : 0.06),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: _PowerOrb(
              palette: p,
              on: dnsMode ? dnsOn : on,
              confirming: !dnsMode && confirming,
              accent: accent,
              busy: core.switchingProxy,
              scale: wide ? 0.94 : 1.0,
              tooltip: dnsMode ? ms.modeDnsHint : on ? l.tapToDisconnect : l.tapToConnect,
              onPressed: () {
                if (dnsMode) {
                  runShowingErrors(context, () => _setDnsMode(context, !dnsOn));
                } else if (status.engineMode == 'mozilla' &&
                    status.totalAccounts == 0 &&
                    status.activeProfile == null) {
                  _openAccounts(context, core, settings, onOpenAccounts);
                } else {
                  runShowingErrors(context, () => _power(!on));
                }
              },
            ),
          ),
          const SizedBox(height: 10),
          Text(
            dnsMode
                ? dnsOn ? ms.dnsModeEnabled : ms.dnsModeDisabled
                : confirming
                ? l.stateConnecting
                : connected
                ? l.stateConnected
                : look.label,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: (dnsMode ? dnsOn : on) ? accent : p.text,
            ),
          ),
          const SizedBox(height: 8),
          if (connected)
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                _HomeDelay(core: core, palette: p),
                if (proxy?.startedAt != null)
                  _HomePill(
                    palette: p,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.timer_outlined, size: 15, color: p.muted),
                        const SizedBox(width: 5),
                        SessionDurationText(
                          startedAt: proxy!.startedAt,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: p.text,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (ip.isNotEmpty)
                  _HomePill(
                    palette: p,
                    child: Text(
                      '${l.publicIp} ${ltr(ip)}',
                      style: theme.textTheme.labelLarge?.copyWith(color: p.muted),
                    ),
                  ),
                if (status.upstreamProxy.isNotEmpty)
                  _UpstreamProxyPill(
                    address: status.upstreamProxy,
                    palette: p,
                    onPressed: onOpenUpstreamProxy,
                  ),
              ],
            )
          else if (!dnsMode && (failing || noNetwork || gaveUp)) ...[
            _ProblemBox(
              text: noNetwork
                  ? l.noNetwork
                  : failure != null
                  ? failure.text
                  : failureCodeText(
                      l,
                      status.connectFailure,
                      isProfileEngine: isProfileEngine,
                      profileName: profName,
                      isFa: isFa,
                    ),
              color: p.error,
              icon: Icons.error_outline_rounded,
              tooltip: noNetwork ? '' : failure?.detail ?? '',
            ),
            if (!noNetwork && (status.totalAccounts > 0 || isProfileEngine)) ...[
              const SizedBox(height: 10),
              Center(
                child: FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    backgroundColor: accent.withValues(alpha: 0.18),
                    foregroundColor: p.dark ? Colors.white : p.idle,
                  ),
                  onPressed: () =>
                      showConnectionDoctorSheet(context, core, autoStart: true),
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                  label: Text(ms.autoFixAndConnect),
                ),
              ),
            ],
          ] else if (!dnsMode)
            Text(
              !on ? l.tapToConnect : look.hint,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: p.muted),
            ),
          if (!dnsMode && !isProfileEngine && failure?.code == Failure.unreachable && onOpenConnection != null)
            _ConnectionSettingsButton(onPressed: onOpenConnection!),
          if (!dnsMode && failure?.code == Failure.upstreamProxy && onOpenUpstreamProxy != null)
            _ConnectionSettingsButton(
              onPressed: onOpenUpstreamProxy!,
              label: AppLocalizations.of(context).upstreamProxy,
            ),
          if (!dnsMode &&
              !connected &&
              status.upstreamProxy.isNotEmpty &&
              failure?.code != Failure.upstreamProxy)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Center(
                child: _UpstreamProxyPill(
                  address: status.upstreamProxy,
                  palette: p,
                  onPressed: onOpenUpstreamProxy,
                ),
              ),
            ),
          if (!dnsMode &&
              (isLocationRefused(failure?.code ?? '') ||
                  (gaveUp && isLocationRefused(status.connectFailure))))
            _RecommendedLocationButton(core: core),
          if (connected && mismatch != null) _ExitMismatchNote(text: mismatch),
          if (!dnsMode && status.systemProxySet && status.systemProxyTakenBy != null)
            _SystemProxyTakenNote(core: core, by: status.systemProxyTakenBy!),
          if (!dnsMode && status.state.proxyPortBlocked) ...[
            const SizedBox(height: 12),
            Center(
              child: FilledButton.tonalIcon(
                onPressed: () async {
                  final port = await showPortDialog(
                    context,
                    taken: status.state.address,
                  );
                  if (port != null && context.mounted) {
                    await runShowingErrors(
                      context,
                      () => core.setProxyPort(port),
                    );
                  }
                },
                icon: const Icon(Icons.settings_ethernet_rounded),
                label: Text(l.changePort),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Divider(height: 1, color: p.cardBorder),
          const SizedBox(height: 14),
          Center(
            child: _MainModeSwitch(
              palette: p,
              accent: accent,
              core: core,
              status: status,
              settings: settings,
              dnsMode: dnsMode,
              onChooseDns: () => _setDnsMode(context, true),
            ),
          ),
          if (!dnsMode &&
              status.engineMode != 'tg_proxy' &&
              (status.systemProxySupported || status.tunSupported)) ...[
            const SizedBox(height: 10),
            Center(
              child: _ModeSwitch(
                palette: p,
                accent: accent,
                selected: _mode,
                onSelected: core.switchingProxy || core.installingTun
                    ? null
                    : (mode) => chooseConnectionMode(context, core, mode),
                modes: [
                  (
                    value: 'clear',
                    icon: Icons.settings_ethernet_rounded,
                    label: l.modeProxy,
                    tooltip: _running && proxy != null
                        ? '${l.proxyServiceActive} · ${proxy.listen}'
                        : '',
                  ),
                  if (status.systemProxySupported)
                    (
                      value: 'set',
                      icon: Icons.computer_rounded,
                      label: l.systemProxy,
                      tooltip: '',
                    ),
                  if (status.tunSupported)
                    (
                      value: 'tun',
                      icon: Icons.vpn_lock_rounded,
                      label: l.modeTun,
                      tooltip: '',
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            dnsMode
                ? ms.modeDnsHint
                : status.engineMode == 'tg_proxy'
                ? ms.sectionTelegramProxy
                : connectionModeHint(
                    l,
                    status,
                    installing: core.installingTun,
                    windows: defaultTargetPlatform == TargetPlatform.windows,
                  ),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: p.muted),
          ),
          TunNote(
            core: core,
            box: (text, tooltip) => _ProblemBox(
              text: text,
              color: StatusColors.busy,
              icon: Icons.warning_amber_rounded,
              tooltip: tooltip,
            ),
          ),
          if (!dnsMode && _running && proxy != null && sharedWithLan(proxy.listen)) ...[
            const SizedBox(height: 10),
            Center(child: _LanChip(port: portOf(proxy.listen) ?? 10810)),
          ],
        ],
      ),
    );

    final sideDeck = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _UpdateNotice(core: core, settings: settings, palette: p),
        if (!dnsMode) _UdpNotice(status: status, settings: settings, palette: p),
        _Notices(notices: homeNotices(status.notices)),
        _LowQuotaNotice(
          core: core,
          status: status,
          settings: settings,
          connected: connected,
          palette: p,
        ),
        if (dnsMode) ...[
          _HomeDnsCard(
            palette: p,
            settings: settings,
            core: core,
            onTap: () => _chooseHomeDns(context, core, settings),
            active: dnsOn,
            showStatus: dnsOn,
          ),
        ] else if (status.engineMode == 'tg_proxy') ...[
          _TgProxyHomeCard(palette: p, accent: accent, core: core, status: status),
        ] else ...[
          _UnifiedVpnServerSection(
            palette: p,
            accent: accent,
            core: core,
            status: status,
            settings: settings,
            place: place,
            connected: connected,
            onOpenServers: onOpenServers,
            onOpenAccounts: onOpenAccounts,
            dataCard: cards[1],
            placeCard: cards[0],
          ),
        ],
        if (!dnsMode && on && status.traffic != null && settings.showSpeedChart) ...[
          const SizedBox(height: 12),
          LiveSpeedCard(
            traffic: status.traffic!,
            samples: SpeedHistory.samples,
            startedAt: proxy?.startedAt,
            dark: p.dark,
            textColor: p.text,
            mutedColor: p.muted,
          ),
          if (settings.speedLimitEnabled && settings.speedLimitKbps > 0) ...[
            const SizedBox(height: 8),
            Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  color: p.second.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: p.second.withValues(alpha: 0.35)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.speed_rounded, size: 14, color: p.second),
                    const SizedBox(width: 6),
                    Text(
                      'سقف سرعت فعال: ${settings.speedLimitKbps >= 1024 ? "${(settings.speedLimitKbps / 1024).toStringAsFixed(settings.speedLimitKbps % 1024 == 0 ? 0 : 1)} MB/s" : "${settings.speedLimitKbps} KB/s"}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: p.second,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        topBar,
        const SizedBox(height: 14),
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 5, child: heroDeck),
              const SizedBox(width: 18),
              Expanded(flex: 6, child: sideDeck),
            ],
          )
        else ...[
          heroDeck,
          const SizedBox(height: 14),
          sideDeck,
        ],
      ],
    );
  }
}

/// Frosted pill next to Auto-Fix navigating directly to the browser extension settings.
class _ExtensionPill extends StatelessWidget {
  const _ExtensionPill({required this.palette, required this.onTap});

  final _HomePalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lang = Localizations.localeOf(context).languageCode;
    final label = switch (lang) {
      'fa' => 'افزونه',
      'ar' => 'إضافة',
      'ru' => 'Расширение',
      'tr' => 'Eklenti',
      'zh' => '扩展',
      _ => 'Extension',
    };
    final tooltip = switch (lang) {
      'fa' => 'افزونه مرورگر IceDragon',
      'ar' => 'إضافة متصفح IceDragon',
      _ => 'IceDragon Browser Extension',
    };

    return _HomePill(
      palette: palette,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Tooltip(
            message: tooltip,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.extension_rounded,
                  size: 16,
                  color: palette.second,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: palette.text,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  'NEW',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 8,
                    fontWeight: FontWeight.w900,
                    color: palette.second,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ProPill extends StatelessWidget {
  const _ProPill({required this.palette, required this.onTap});

  final _HomePalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: MobileStrings.of(context).proTitle,
    child: Material(
      color: palette.card,
      shape: const StadiumBorder(side: BorderSide(color: Color(0x88FFB300))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          child: Icon(
            Icons.workspace_premium_rounded,
            size: 19,
            color: Color(0xFFFFC247),
            shadows: [Shadow(color: Color(0x99FF9800), blurRadius: 9)],
          ),
        ),
      ),
    ),
  );
}

class _HomeDnsCard extends StatefulWidget {
  const _HomeDnsCard({
    required this.palette,
    required this.settings,
    required this.core,
    required this.onTap,
    required this.active,
    this.showStatus = true,
  });

  final _HomePalette palette;
  final AppSettings settings;
  final CoreController core;
  final VoidCallback onTap;
  final bool active;
  final bool showStatus;

  @override
  State<_HomeDnsCard> createState() => _HomeDnsCardState();
}

class _HomeDnsCardState extends State<_HomeDnsCard> {
  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final theme = Theme.of(context);
    final ping = dnsProviderDelays[widget.settings.homeDnsServers.join(',')];
    return _HomeCard(
      palette: p,
      onTap: widget.onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 84),
        child: Row(
          children: [
            Icon(
              Icons.dns_rounded,
              size: 34,
              color: widget.active ? p.connected : p.muted,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    MobileStrings.of(context).modeDns,
                    style: theme.textTheme.bodySmall?.copyWith(color: p.muted),
                  ),
                  Text(
                    widget.settings.homeDnsName.isEmpty
                        ? MobileStrings.of(context).dnsQuickSelect
                        : widget.settings.homeDnsName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: p.text,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (widget.showStatus)
                    Text(
                      ping == null
                          ? MobileStrings.of(context).dnsProviderHint
                          : MobileStrings.of(context).dnsProviderPing(ping),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: p.muted),
                    ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: p.muted),
          ],
        ),
      ),
    );
  }
}

/// A small frosted pill on the home background.
class _HomePill extends StatelessWidget {
  const _HomePill({required this.palette, required this.child});

  final _HomePalette palette;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
    decoration: ShapeDecoration(
      color: palette.card,
      shape: StadiumBorder(side: BorderSide(color: palette.cardBorder)),
    ),
    child: child,
  );
}

/// While the upstream proxy is on: says so whatever the connection's state, with
/// its address on hover or a long press, and opens its settings.
class _UpstreamProxyPill extends StatelessWidget {
  const _UpstreamProxyPill({
    required this.address,
    required this.palette,
    this.onPressed,
  });

  final String address;
  final _HomePalette palette;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: ltr(address),
    child: Material(
      color: palette.card,
      shape: StadiumBorder(side: BorderSide(color: palette.cardBorder)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lan_outlined, size: 16, color: palette.connected),
              const SizedBox(width: 6),
              Text(
                AppLocalizations.of(context).upstreamProxyOn,
                style: Theme.of(context).textTheme.labelLarge
                    ?.copyWith(color: palette.muted),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// A connection mode in [_ModeSwitch]; an empty tooltip shows none.
typedef _Mode = ({String value, IconData icon, String label, String tooltip});

/// The connection modes as one rounded track with no lines between them:
/// the chosen mode sits on a pill that slides to the one tapped. The modes
/// are equally wide (the widest one's width), and the whole track shrinks
/// to fit a narrow window. A tap on the chosen mode changes nothing.
class _ModeSwitch extends StatelessWidget {
  const _ModeSwitch({
    required this.palette,
    required this.accent,
    required this.modes,
    required this.selected,
    required this.onSelected,
  });

  final _HomePalette palette;
  final Color accent;
  final List<_Mode> modes;
  final String selected;

  /// Null while a change is under way.
  final ValueChanged<String>? onSelected;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final theme = Theme.of(context);
    final n = modes.length;
    final index = modes.indexWhere((m) => m.value == selected);
    final still = MediaQuery.of(context).disableAnimations;
    final onSelected = this.onSelected;
    Widget option(_Mode m) {
      final chosen = m.value == selected;
      final color = chosen ? p.text : p.muted;
      Widget child = InkWell(
        customBorder: const StadiumBorder(),
        onTap: onSelected == null || chosen ? null : () => onSelected(m.value),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(m.icon, size: 18, color: color),
              const SizedBox(width: 8),
              Text(
                m.label,
                maxLines: 1,
                softWrap: false,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: color,
                  fontWeight: chosen ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      );
      if (m.tooltip.isNotEmpty) {
        child = Tooltip(message: m.tooltip, child: child);
      }
      return Semantics(
        button: true,
        selected: chosen,
        enabled: onSelected != null,
        child: child,
      );
    }

    return FittedBox(
      fit: BoxFit.scaleDown,
      child: AnimatedOpacity(
        opacity: onSelected == null ? 0.6 : 1,
        duration: const Duration(milliseconds: 150),
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: p.card,
            shape: StadiumBorder(side: BorderSide(color: p.cardBorder)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(4),
            // The row is as wide as its widest mode times their number
            // (each mode Expanded under IntrinsicWidth), so the pill is one
            // mode wide wherever it is.
            child: IntrinsicWidth(
              child: Stack(
                children: [
                  if (index >= 0)
                    Positioned.fill(
                      child: AnimatedAlign(
                        alignment: AlignmentDirectional(
                          n == 1 ? 0 : -1 + 2 * index / (n - 1),
                          0,
                        ),
                        duration: still
                            ? Duration.zero
                            : const Duration(milliseconds: 240),
                        curve: Curves.easeOutCubic,
                        child: FractionallySizedBox(
                          widthFactor: 1 / n,
                          heightFactor: 1,
                          child: DecoratedBox(
                            decoration: ShapeDecoration(
                              color: accent.withValues(alpha: 0.2),
                              shape: StadiumBorder(
                                side: BorderSide(
                                  color: accent.withValues(alpha: 0.35),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  // A line between two modes, so each reads as a button of
                  // its own; none beside the pill, which marks its mode.
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Row(
                        children: [
                          for (var i = 0; i < n; i++)
                            Expanded(
                              child: Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: i == n - 1
                                    ? null
                                    : AnimatedOpacity(
                                        opacity: i == index || i + 1 == index
                                            ? 0
                                            : 1,
                                        duration: still
                                            ? Duration.zero
                                            : const Duration(milliseconds: 180),
                                        child: Container(
                                          width: 1.2,
                                          height: 22,
                                          decoration: BoxDecoration(
                                            color: p.muted.withValues(
                                              alpha: 0.45,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              1,
                                            ),
                                          ),
                                        ),
                                      ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  Material(
                    type: MaterialType.transparency,
                    child: Row(
                      children: [
                        for (final m in modes) Expanded(child: option(m)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Where the traffic goes: the flag and the country, under how the
/// location is chosen (a sparkle for the app's choice); a tap opens the
/// server list.
class _PlaceCard extends StatelessWidget {
  const _PlaceCard({
    required this.palette,
    required this.place,
    required this.accent,
    this.onTap,
    this.compact = false,
  });

  final _HomePalette palette;
  final HomePlace place;
  final Color accent;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = palette;
    return _HomeCard(
      palette: p,
      onTap: onTap,
      compact: compact,
      // As tall as the data card's ring, so the two cards match.
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: _homeCardContent(compact)),
        child: Row(
          children: [
            CountryFlag(code: place.flag, width: compact ? 34 : 44),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (place.auto) ...[
                        Icon(
                          Icons.auto_awesome_rounded,
                          size: 14,
                          color: accent,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Flexible(
                        child: Text(
                          place.caption,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: place.auto ? accent : p.muted,
                            fontWeight: place.auto ? FontWeight.w600 : null,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    place.name,
                    style:
                        (compact
                                ? theme.textTheme.titleSmall
                                : theme.textTheme.titleMedium)
                            ?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: p.text,
                            ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            if (onTap != null)
              Icon(Icons.chevron_right_rounded, color: p.muted),
          ],
        ),
      ),
    );
  }
}

class _HomePalette {
  const _HomePalette({
    required this.dark,
    required this.top,
    required this.bottom,
    required this.text,
    required this.muted,
    required this.card,
    required this.cardBorder,
    required this.idle,
    required this.connected,
    required this.busy,
    required this.error,
    required this.second,
    required this.third,
    required this.discOff,
    required this.discOffEdge,
  });

  final bool dark;
  final Color top;
  final Color bottom;
  final Color text;
  final Color muted;
  final Color card;
  final Color cardBorder;
  final Color idle;
  final Color connected;
  final Color busy;
  final Color error;

  /// Colors of the background's soft lights, with the state's.
  final Color second;
  final Color third;
  final List<Color> discOff;
  final Color discOffEdge;

  static const night = _HomePalette(
    dark: true,
    top: DarkGlassPalette.bgTop,
    bottom: DarkGlassPalette.bgBottom,
    text: DarkGlassPalette.text,
    muted: DarkGlassPalette.muted,
    card: Color(0xD9101726),
    cardBorder: DarkGlassPalette.cardBorder,
    idle: DarkGlassPalette.purple,
    connected: DarkGlassPalette.mint,
    busy: DarkGlassPalette.amber,
    error: DarkGlassPalette.coral,
    second: DarkGlassPalette.cyan,
    third: Color(0xFF60A5FA),
    discOff: [Color(0xFF172236), Color(0xFF0E1422)],
    discOffEdge: Color(0x4D3B82F6),
  );

  static const classicDark = _HomePalette(
    dark: true,
    top: ClassicDarkPalette.bgTop,
    bottom: ClassicDarkPalette.bgBottom,
    text: Color(0xFFF8FAFC),
    muted: ClassicDarkPalette.muted,
    card: Color(0xE011141B),
    cardBorder: ClassicDarkPalette.cardBorder,
    idle: ClassicDarkPalette.primary,
    connected: Color(0xFF22C55E),
    busy: Color(0xFFF59E0B),
    error: Color(0xFFF43F5E),
    second: ClassicDarkPalette.secondary,
    third: Color(0xFF94A3B8),
    discOff: [Color(0xFF1A1F29), Color(0xFF10131A)],
    discOffEdge: Color(0x4560A5FA),
  );

  static const day = _HomePalette(
    dark: false,
    top: Color(0xFFF4F7FB),
    bottom: Color(0xFFEDF2F8),
    text: Color(0xFF0F172A),
    muted: Color(0xFF64748B),
    card: Color(0xF5FFFFFF),
    cardBorder: Color(0xFFE2E8F0),
    idle: Color(0xFF2563EB),
    connected: Color(0xFF059669),
    busy: Color(0xFFD97706),
    error: Color(0xFFE11D48),
    second: Color(0xFF0D9488),
    third: Color(0xFF3B82F6),
    discOff: [Colors.white, Color(0xFFF1F5F9)],
    discOffEdge: Color(0x382563EB),
  );

  static _HomePalette resolve(Brightness brightness, AppThemeStyle style) {
    if (brightness == Brightness.light) return day;
    return style == AppThemeStyle.dark ? classicDark : night;
  }
}

/// The phone's home: the switch in the middle over soft lights and wavy
/// contour lines in the state's color, the state under it, then where the
/// traffic goes and the data used. Light or dark with the app's theme; the
/// email is on the accounts page.
class _PhoneHome extends StatelessWidget {
  const _PhoneHome({
    required this.core,
    required this.status,
    required this.showIp,
    required this.settings,
    this.onOpenServers,
    this.onOpenAccounts,
    this.onOpenConnection,
    this.onOpenUpstreamProxy,
    this.onOpenDns,
    this.onOpenPro,
    this.onOpenSettings,
    this.onOpenExtension,
  });

  final CoreController core;
  final CoreStatus status;

  /// Settings, Show the public IP.
  final bool showIp;
  final AppSettings settings;
  final VoidCallback? onOpenServers;
  final VoidCallback? onOpenAccounts;
  final VoidCallback? onOpenConnection;
  final VoidCallback? onOpenUpstreamProxy;
  final VoidCallback? onOpenDns;
  final VoidCallback? onOpenPro;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onOpenExtension;

  bool get _switchSystemProxy =>
      status.systemProxySupported &&
      !status.connectPending &&
      status.connectFailure.isEmpty;

  bool get _dnsMode => settings.homeConnectionMode == 'dns';

  Future<void> _chooseDns(BuildContext context) =>
      _chooseHomeDns(context, core, settings);

  Future<void> _toggle(bool on) async {
    unawaited(HapticFeedback.mediumImpact());
    if (Updates.isCriticalLocked) {
      if (_dnsMode && !settings.homeDnsEnabled) return;
      if (!_dnsMode && !on) return;
    }
    if (_dnsMode) {
      settings.update(homeDnsEnabled: !settings.homeDnsEnabled);
    } else if (_switchSystemProxy) {
      await core.setSystemProxy(on ? 'clear' : 'set');
    } else {
      await core.setOn(!on);
    }
    if (!on && !_dnsMode) {
      _testAfterPowerOn(core);
      unawaited(LicenseService.syncStatus(settings));
    }
  }

  @override
  Widget build(BuildContext context) {
    SpeedHistory.record(status);
    final base = Theme.of(context);
    final p = _HomePalette.resolve(base.brightness, settings.themeStyle);
    final page = AnnotatedRegion<SystemUiOverlayStyle>(
      value: (p.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
          .copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: p.bottom,
            systemNavigationBarDividerColor: Colors.transparent,
            systemNavigationBarIconBrightness:
                p.dark ? Brightness.light : Brightness.dark,
            systemNavigationBarContrastEnforced: false,
          ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [p.top, p.bottom],
          ),
        ),
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight),
              child: IntrinsicHeight(child: _content(context, p, box)),
            ),
          ),
        ),
      ),
    );
    return page;
  }

  Widget _content(BuildContext context, _HomePalette p, BoxConstraints box) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final look = PhaseLook.of(l, status);
    final running = status.state.phase == Phase.running;
    final canSwitch = status.systemProxySupported;
    final width = box.maxWidth;
    // A wide, low screen (a TV, 960 x 540): a smaller switch and the two
    // cards side by side, so that all of it shows without scrolling.
    final short = box.maxHeight < 560 && width >= 600;
    // On a tablet the content keeps about a phone's width in the middle (the
    // colors still reach the edges), and the problem boxes their own limit.
    // Both as padding, since IntrinsicHeight measures through padding but
    // not through a width limit.
    final side = math.max(20.0, (width - (short ? 720 : 560)) / 2);
    final boxSide = math.max(0.0, (width - 2 * side - _problemBoxWidth) / 2);
    Widget problem(Widget box) => Padding(
      padding: EdgeInsets.symmetric(horizontal: boxSide),
      child: box,
    );
    // A computer's narrow window: on while the system proxy or TUN mode
    // carries the apps.
    final dnsMode = _dnsMode;
    final dnsOn = dnsMode && settings.homeDnsEnabled;
    final on = dnsMode
        ? dnsOn
        : _switchSystemProxy
        ? status.systemProxySet || status.tunMode
        : status.proxyOn;
    final proxy = status.proxy;
    // The phone's VPN is "Connecting", in orange, until a test confirms it
    // works (the controller tests again meanwhile): with no internet it
    // does not claim to be connected.
    final confirming =
        status.connectPending ||
        (on && running && !canSwitch && !status.confirmedBy(core.lastTest));
    final test = status.isCurrentTest(core.lastTest) ? core.lastTest : null;
    final noNetwork = !status.connectPending && status.noNetwork && on;
    final failing =
        !status.connectPending &&
        confirming &&
        ((proxy?.wakeError.isNotEmpty ?? false) || test?.ok == false);
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final isProfileEngine = status.engineMode == 'profiles';
    final profName = status.activeProfile?.name;
    // The real reason; tapping the problem box reveals technical details inline.
    final failure = failing
        ? failureText(
            l,
            proxy,
            test,
            isProfileEngine: isProfileEngine,
            profileName: profName,
            isFa: isFa,
          )
        : null;
    // The last connect was given up: why, until the next one.
    final gaveUp = !on && status.connectFailure.isNotEmpty;
    final connected = !dnsMode &&
        on && running && (status.computerUsesVpn || !canSwitch) && !confirming;
    final ip = !showIp
        ? ''
        : status.exit?.ipv4.isNotEmpty == true
        ? status.exit!.ipv4
        : status.exit?.ipv6 ?? '';
    final proxyOnly =
        Platform.isAndroid &&
        (AndroidCore.mode.value == 'proxy' || status.engineMode == 'tg_proxy');
    final accent = dnsMode
        ? p.second
        : !on
        ? p.idle
        : confirming
        ? p.busy
        : switch (status.state.phase) {
            Phase.running => p.connected,
            Phase.error => p.error,
            _ => p.busy,
          };
    final ms = MobileStrings.of(context);
    final label = dnsMode
        ? dnsOn ? ms.dnsModeEnabled : ms.dnsModeDisabled
        : confirming
        ? l.stateConnecting
        : look.label;
    // A TV's remote presses OK; a phone is tapped.
    final tv = Platform.isAndroid && AndroidCore.isTv;
    final press = dnsMode
        ? ms.modeDnsHint
        : on
        ? (tv ? l.tapToDisconnectTv : l.tapToDisconnectPhone)
        : (tv ? l.tapToConnectTv : l.tapToConnectPhone);
    final place = homeLocation(l, status, connected: connected);
    final mismatch = exitMismatchText(l, status);
    final top = MediaQuery.paddingOf(context).top;
    final activeHero = dnsMode ? dnsOn : on;
    final engineBadgeText = dnsMode
        ? 'DNS'
        : status.engineMode == 'tg_proxy'
        ? 'TG PROXY'
        : isProfileEngine && status.activeProfile != null
        ? status.activeProfile!.protocol.toUpperCase()
        : 'MOZILLA';

    return Stack(
      children: [
        Positioned(
          top: -120,
          left: -100,
          child: _Glow(color: accent, size: 320, alpha: p.dark ? 0.22 : 0.16),
        ),
        Positioned(
          top: 160,
          right: -140,
          child: _Glow(color: p.second, size: 300, alpha: p.dark ? 0.14 : 0.14),
        ),
        Positioned(
          bottom: -80,
          left: -60,
          child: _Glow(color: p.third, size: 280, alpha: p.dark ? 0.12 : 0.12),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(side, top + 12, side, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const AppLogo(size: 26),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        l.appTitle,
                        maxLines: 1,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: p.text,
                        ),
                      ),
                    ),
                  ),
                  if (onOpenExtension != null)
                    IconButton(
                      tooltip: isFa ? 'افزونه مرورگر' : 'Browser Extension',
                      visualDensity: VisualDensity.compact,
                      onPressed: onOpenExtension,
                      icon: Icon(
                        Icons.extension_rounded,
                        size: 20,
                        color: p.second,
                      ),
                    ),
                  if (status.totalAccounts > 0 || isProfileEngine)
                    IconButton(
                      tooltip: ms.smartDoctor,
                      visualDensity: VisualDensity.compact,
                      onPressed: () => showConnectionDoctorSheet(context, core),
                      icon: Icon(
                        Icons.auto_fix_high_rounded,
                        size: 20,
                        color: p.muted,
                      ),
                    ),
                  if (onOpenPro != null)
                    _ProPill(palette: p, onTap: onOpenPro!),
                  if (onOpenSettings != null)
                    IconButton(
                      tooltip: l.navSettings,
                      visualDensity: VisualDensity.compact,
                      onPressed: onOpenSettings,
                      icon: Icon(
                        Icons.tune_rounded,
                        size: 20,
                        color: p.muted,
                      ),
                    ),
                ],
              ),
              SizedBox(height: short ? 8 : 14),
              // Hero Bento Shield Console Card
              Container(
                padding: EdgeInsets.fromLTRB(16, short ? 12 : 16, 16, short ? 12 : 16),
                decoration: BoxDecoration(
                  color: p.card,
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(
                    color: activeHero
                        ? accent.withValues(alpha: 0.45)
                        : p.cardBorder,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: (p.dark ? Colors.black : const Color(0xFF1E293B))
                          .withValues(alpha: p.dark ? 0.34 : 0.06),
                      blurRadius: 24,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: ShapeDecoration(
                            color: accent.withValues(alpha: 0.14),
                            shape: StadiumBorder(
                              side: BorderSide(
                                color: accent.withValues(alpha: 0.38),
                              ),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: accent,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  connected &&
                                          proxy != null &&
                                          proxy.transport.isNotEmpty
                                      ? '$engineBadgeText · ${ltr(proxy.transport.toUpperCase())}'
                                      : engineBadgeText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: p.text,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (connected) _HomeDelay(core: core, palette: p),
                      ],
                    ),
                    SizedBox(height: short ? 4 : 8),
                    Center(
                      child: _PowerOrb(
                        palette: p,
                        scale: short ? 0.64 : 0.88,
                        autofocus: Platform.isAndroid && AndroidCore.isTv,
                        on: dnsMode ? dnsOn : on,
                        confirming: !dnsMode && confirming,
                        accent: accent,
                        busy: core.switchingProxy,
                        tooltip: press,
                        onPressed: () => dnsMode
                            ? settings.homeDnsServers.isEmpty
                                  ? _chooseDns(context)
                                  : runShowingErrors(context, () => _toggle(on))
                            : status.engineMode == 'mozilla' &&
                                    status.totalAccounts == 0 &&
                                    status.activeProfile == null
                                ? _openAccounts(
                                    context,
                                    core,
                                    settings,
                                    onOpenAccounts,
                                  )
                                : runShowingErrors(context, () => _toggle(on)),
                      ),
                    ),
                    SizedBox(height: short ? 4 : 8),
                    Text(
                      dnsMode
                          ? label
                          : confirming
                          ? l.stateConnecting
                          : connected
                          ? l.stateConnected
                          : label,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: activeHero ? accent : p.text,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (connected)
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (proxy?.startedAt != null)
                            _HomePill(
                              palette: p,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.timer_outlined,
                                    size: 15,
                                    color: p.muted,
                                  ),
                                  const SizedBox(width: 5),
                                  SessionDurationText(
                                    startedAt: proxy!.startedAt,
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      color: p.text,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (ip.isNotEmpty)
                            _HomePill(
                              palette: p,
                              child: Text(
                                '${l.publicIp} ${ltr(ip)}',
                                style: theme.textTheme.labelLarge?.copyWith(
                                  color: p.muted,
                                ),
                              ),
                            ),
                          if (status.upstreamProxy.isNotEmpty)
                            _UpstreamProxyPill(
                              address: status.upstreamProxy,
                              palette: p,
                              onPressed: onOpenUpstreamProxy,
                            ),
                        ],
                      )
                    else if (!dnsMode && (failing || noNetwork || gaveUp)) ...[
                      problem(
                        _ProblemBox(
                          text: noNetwork
                              ? l.noNetwork
                              : failure != null
                              ? failure.text
                              : failureCodeText(
                                  l,
                                  status.connectFailure,
                                  isProfileEngine: isProfileEngine,
                                  profileName: profName,
                                  isFa: isFa,
                                ),
                          color: p.error,
                          icon: Icons.error_outline_rounded,
                          tooltip: noNetwork ? '' : failure?.detail ?? '',
                        ),
                      ),
                      if (!short &&
                          !noNetwork &&
                          (status.totalAccounts > 0 || isProfileEngine)) ...[
                        const SizedBox(height: 10),
                        Center(
                          child: FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              backgroundColor: accent.withValues(alpha: 0.18),
                              foregroundColor: p.dark ? Colors.white : p.idle,
                            ),
                            onPressed: () => showConnectionDoctorSheet(
                              context,
                              core,
                              autoStart: true,
                            ),
                            icon: const Icon(
                              Icons.auto_fix_high_rounded,
                              size: 18,
                            ),
                            label: Text(ms.autoFixAndConnect),
                          ),
                        ),
                      ],
                    ] else if (!dnsMode)
                      Text(
                        look.hint.isNotEmpty ? look.hint : press,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(color: p.muted),
                      ),
                    if (connected && proxyOnly && proxy != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Center(
                          child: _HomePill(
                            palette: p,
                            child: Text(
                              '${l.modeProxyOnly} ${ltr('127.0.0.1:${portOf(proxy.listen) ?? 10810}')}',
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: p.muted,
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (!isProfileEngine &&
                        failure?.code == Failure.unreachable &&
                        onOpenConnection != null)
                      _ConnectionSettingsButton(onPressed: onOpenConnection!),
                    if (failure?.code == Failure.upstreamProxy &&
                        onOpenUpstreamProxy != null)
                      _ConnectionSettingsButton(
                        onPressed: onOpenUpstreamProxy!,
                        label: AppLocalizations.of(context).upstreamProxy,
                      ),
                    if (!connected &&
                        status.upstreamProxy.isNotEmpty &&
                        failure?.code != Failure.upstreamProxy)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Center(
                          child: _UpstreamProxyPill(
                            address: status.upstreamProxy,
                            palette: p,
                            onPressed: onOpenUpstreamProxy,
                          ),
                        ),
                      ),
                    if (isLocationRefused(failure?.code ?? '') ||
                        (gaveUp && isLocationRefused(status.connectFailure)))
                      _RecommendedLocationButton(core: core),
                    if (connected && mismatch != null)
                      problem(_ExitMismatchNote(text: mismatch)),
                    if (!dnsMode &&
                        canSwitch &&
                        status.systemProxySet &&
                        status.systemProxyTakenBy != null)
                      problem(
                        _SystemProxyTakenNote(
                          core: core,
                          by: status.systemProxyTakenBy!,
                        ),
                      ),
                    if (status.state.proxyPortBlocked) ...[
                      const SizedBox(height: 12),
                      Center(
                        child: FilledButton.tonalIcon(
                          onPressed: () async {
                            final port = await showPortDialog(
                              context,
                              taken: status.state.address,
                            );
                            if (port != null && context.mounted) {
                              await runShowingErrors(
                                context,
                                () => core.setProxyPort(port),
                              );
                            }
                          },
                          icon: const Icon(Icons.settings_ethernet_rounded),
                          label: Text(l.changePort),
                        ),
                      ),
                    ],
                    if (running &&
                        proxy != null &&
                        !canSwitch &&
                        sharedWithLan(proxy.listen)) ...[
                      const SizedBox(height: 10),
                      Center(
                        child: _LanChip(port: portOf(proxy.listen) ?? 10810),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Divider(height: 1, color: p.cardBorder),
                    const SizedBox(height: 12),
                    Center(
                      child: _MainModeSwitch(
                        palette: p,
                        accent: accent,
                        core: core,
                        status: status,
                        settings: settings,
                        dnsMode: dnsMode,
                        onChooseDns: () {
                          unawaited(HapticFeedback.selectionClick());
                          settings.update(homeConnectionMode: 'dns');
                        },
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: short ? 8 : 12),
              if (!dnsMode &&
                  on &&
                  status.traffic != null &&
                  settings.showSpeedChart &&
                  !short) ...[
                LiveSpeedCard(
                  traffic: status.traffic!,
                  samples: SpeedHistory.samples,
                  startedAt: proxy?.startedAt,
                  dark: p.dark,
                  textColor: p.text,
                  mutedColor: p.muted,
                ),
                if (settings.speedLimitEnabled &&
                    settings.speedLimitKbps > 0) ...[
                  const SizedBox(height: 8),
                  Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: p.second.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: p.second.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.speed_rounded,
                            size: 14,
                            color: p.second,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'سقف سرعت فعال: ${settings.speedLimitKbps >= 1024 ? "${(settings.speedLimitKbps / 1024).toStringAsFixed(settings.speedLimitKbps % 1024 == 0 ? 0 : 1)} MB/s" : "${settings.speedLimitKbps} KB/s"}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: p.second,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
              ],
              _UpdateNotice(core: core, settings: settings, palette: p),
              if (!dnsMode)
                _UdpNotice(status: status, settings: settings, palette: p),
              _Notices(notices: homeNotices(status.notices)),
              _LowQuotaNotice(
                core: core,
                status: status,
                settings: settings,
                connected: connected,
                palette: p,
              ),
              const Spacer(),
              if (dnsMode) ...[
                SizedBox(
                  height: 34,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      _HomeQuickChip(
                        palette: p,
                        accent: p.idle,
                        selected:
                            settings.homeDnsName == _homeDnsPresets.keys.first,
                        leading: Icon(
                          Icons.auto_awesome_rounded,
                          size: 14,
                          color:
                              settings.homeDnsName == _homeDnsPresets.keys.first
                              ? p.idle
                              : p.muted,
                        ),
                        label: ms.quickAuto,
                        onTap: () => runShowingErrors(context, () async {
                          final servers = _homeDnsPresets.values.first;
                          await _saveHomeDns(core, servers);
                          settings.update(
                            homeDnsName: _homeDnsPresets.keys.first,
                            homeDnsServers: servers,
                            homeDnsEnabled: true,
                          );
                        }),
                      ),
                      const SizedBox(width: 8),
                      _HomeQuickChip(
                        palette: p,
                        accent: p.idle,
                        selected: false,
                        leading: Icon(
                          Icons.bolt_rounded,
                          size: 15,
                          color: p.muted,
                        ),
                        label: ms.quickFastest,
                        onTap: () => _chooseHomeDns(
                          context,
                          core,
                          settings,
                          findFastest: true,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                _HomeDnsCard(
                  palette: p,
                  settings: settings,
                  core: core,
                  onTap: () => _chooseDns(context),
                  active: dnsOn,
                  showStatus: dnsOn,
                ),
              ] else if (status.engineMode == 'tg_proxy')
                _TgProxyHomeCard(
                  palette: p,
                  accent: accent,
                  core: core,
                  status: status,
                  compact: short,
                )
              else
                _UnifiedVpnServerSection(
                  palette: p,
                  accent: accent,
                  core: core,
                  status: status,
                  settings: settings,
                  place: place,
                  connected: connected,
                  compact: short,
                  onOpenServers: onOpenServers,
                  onOpenAccounts: onOpenAccounts,
                  placeCard: _PlaceCard(
                    palette: p,
                    place: place,
                    accent: accent,
                    onTap: onOpenServers,
                    compact: short,
                  ),
                  dataCard: _HomeData(
                    status: status,
                    palette: p,
                    onTap: onOpenAccounts,
                    compact: short,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A soft round light for the background.
class _Glow extends StatelessWidget {
  const _Glow({required this.color, required this.size, required this.alpha});

  final Color color;
  final double size;
  final double alpha;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 600),
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [
            color.withValues(alpha: alpha),
            color.withValues(alpha: 0),
          ],
        ),
      ),
    ),
  );
}

/// A frosted card on the home background.
/// The height of the home cards' content: the data card's ring; smaller
/// on the computer, whose controls above the cards are small.
double _homeCardContent(bool compact) => compact ? 46 : 62;

class _HomeCard extends StatelessWidget {
  const _HomeCard({
    required this.palette,
    required this.child,
    this.onTap,
    this.compact = false,
  });

  final _HomePalette palette;
  final Widget child;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(22),
      boxShadow: palette.dark
          ? null
          : [
              BoxShadow(
                color: const Color(0xFF2A3375).withValues(alpha: 0.08),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
    ),
    child: Material(
      color: palette.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: palette.cardBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: compact
              ? const EdgeInsetsDirectional.fromSTEB(14, 10, 8, 10)
              : const EdgeInsetsDirectional.fromSTEB(16, 14, 10, 14),
          child: child,
        ),
      ),
    ),
  );
}

/// The real delay under the state; a tap tests again.
class _HomeDelay extends StatelessWidget {
  const _HomeDelay({required this.core, required this.palette});

  final CoreController core;
  final _HomePalette palette;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final test = core.lastTest;
    final (text, color) = switch (test) {
      null => (l.testConnection, palette.muted),
      final t when !t.ok => (l.testFailed, palette.error),
      final t => (l.milliseconds(t.responseMs), delayColor(t.responseMs)),
    };
    return Tooltip(
      message: '${l.realDelay} · ${l.testConnection}',
      child: Material(
        color: palette.card,
        shape: StadiumBorder(side: BorderSide(color: palette.cardBorder)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: core.testing
              ? null
              : () => runShowingErrors(context, core.runTest),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (core.testing)
                  const SizedBox.square(
                    dimension: 12,
                    child: CircularProgressIndicator(strokeWidth: 1.5),
                  )
                else
                  Icon(Icons.bolt_rounded, size: 16, color: color),
                const SizedBox(width: 4),
                Text(
                  text,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The switch: an orb in the state's color with a glow and a thin ring,
/// over wavy contour lines. It stays still: an endless animation redraws the
/// window every frame, and kept a CPU core busy even with the window hidden
/// in the tray.
class _PowerOrb extends StatefulWidget {
  const _PowerOrb({
    required this.palette,
    this.scale = 1,
    this.autofocus = false,
    required this.on,
    this.confirming = false,
    required this.accent,
    required this.busy,
    required this.tooltip,
    required this.onPressed,
  });

  final _HomePalette palette;

  /// The size against a phone's: smaller on a low screen (a TV).
  final double scale;
  final bool autofocus;
  final bool on;
  final bool confirming;
  final Color accent;
  final bool busy;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  State<_PowerOrb> createState() => _PowerOrbState();
}

class _PowerOrbState extends State<_PowerOrb> with TickerProviderStateMixin {
  late final AnimationController _pulseCtrl;
  late final AnimationController _spinCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    );
    _spinCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimations();
  }

  @override
  void didUpdateWidget(covariant _PowerOrb oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAnimations();
  }

  void _syncAnimations() {
    final disableAnims = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (disableAnims) {
      if (_pulseCtrl.isAnimating) _pulseCtrl.stop();
      if (_spinCtrl.isAnimating) _spinCtrl.stop();
      return;
    }
    if (!_pulseCtrl.isAnimating) {
      _pulseCtrl.repeat(reverse: true);
    }
    final activeOrb = widget.on || widget.busy || widget.confirming;
    if (activeOrb) {
      if (!_spinCtrl.isAnimating) _spinCtrl.repeat();
    } else if (_spinCtrl.isAnimating) {
      _spinCtrl.stop();
    }
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _spinCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final on = widget.on;
    final activeOrb = on || widget.busy || widget.confirming;
    final accent = widget.accent;
    final scale = widget.scale;
    final area = 236.0 * scale;
    final ring = 178.0 * scale;
    final disc = 142.0 * scale;

    return Tooltip(
      message: widget.tooltip,
      child: SizedBox.square(
        dimension: area,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Precision architectural radar bezel and coordinate ticks.
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _OrbitalHudPainter(
                    color: accent,
                    muted: p.muted,
                    ringRadius: ring / 2,
                    active: activeOrb,
                    dark: p.dark,
                  ),
                ),
              ),
            ),
            // Animated breathing aura + expanding concentric pulse rings.
            AnimatedBuilder(
              animation: Listenable.merge([_pulseCtrl, _spinCtrl]),
              builder: (context, _) {
                final t = _pulseCtrl.value;
                final s = _spinCtrl.value;
                return SizedBox.square(
                  dimension: area,
                  child: CustomPaint(
                    painter: _OrbHaloPainter(
                      accent: accent,
                      pulse: t,
                      spin: s,
                      on: on,
                      connecting: widget.busy || widget.confirming,
                      ringRadius: ring / 2,
                      dark: p.dark,
                    ),
                  ),
                );
              },
            ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 350),
              width: disc,
              height: disc,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(42 * scale),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: on
                      ? [Color.lerp(accent, Colors.white, 0.22)!, accent]
                      : activeOrb
                      ? [
                          Color.lerp(accent, p.discOff.first, 0.50)!,
                          Color.lerp(accent, p.discOff.last, 0.65)!,
                        ]
                      : p.discOff,
                ),
                border: Border.all(
                  color: on
                      ? Colors.white.withValues(alpha: 0.45)
                      : activeOrb
                      ? accent.withValues(alpha: 0.72)
                      : p.discOffEdge,
                  width: activeOrb ? 2.2 : 1.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: activeOrb
                        ? accent.withValues(alpha: on ? 0.52 : 0.34)
                        : (p.dark ? Colors.black : const Color(0xFF1E293B))
                              .withValues(alpha: p.dark ? 0.50 : 0.12),
                    blurRadius: activeOrb ? 36 : 22,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Material(
                type: MaterialType.transparency,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(42 * scale),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  autofocus: widget.autofocus,
                  onTap: widget.busy ? null : widget.onPressed,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        on
                            ? Icons.shield_rounded
                            : activeOrb
                            ? Icons.sync_rounded
                            : Icons.power_settings_new_rounded,
                        size: 50 * scale,
                        color: on ? Colors.white : (p.dark ? p.muted : p.idle),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OrbHaloPainter extends CustomPainter {
  _OrbHaloPainter({
    required this.accent,
    required this.pulse,
    required this.spin,
    required this.on,
    required this.connecting,
    required this.ringRadius,
    required this.dark,
  });

  final Color accent;
  final double pulse;
  final double spin;
  final bool on;
  final bool connecting;
  final double ringRadius;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final maxR = size.shortestSide / 2;

    // 1. Soft breathing radial glow behind orb
    final glowR = ringRadius + (maxR - ringRadius) * (0.65 + 0.35 * pulse);
    final glowPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          accent.withValues(alpha: (on ? 0.32 : 0.12) + 0.08 * pulse),
          accent.withValues(alpha: 0),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: glowR));
    canvas.drawCircle(center, glowR, glowPaint);

    // 2. Two expanding subtle sonic wave rings when idle or connected
    for (var i = 0; i < 2; i++) {
      final phase = (pulse + i * 0.5) % 1.0;
      final r = ringRadius * 0.92 + (maxR - ringRadius * 0.85) * phase;
      final a = (1.0 - phase) * (on ? 0.32 : connecting ? 0.38 : 0.14);
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = accent.withValues(alpha: a),
      );
    }

    // 3. Static base technical ring
    canvas.drawCircle(
      center,
      ringRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = accent.withValues(alpha: on ? 0.45 : 0.24),
    );

    // 4. Orbital radar sweep arc when connecting or connected
    if (connecting || on) {
      final startAngle = spin * 2 * math.pi;
      final sweepRect = Rect.fromCircle(center: center, radius: ringRadius);
      final arcPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = connecting ? 3.2 : 2.6
        ..strokeCap = StrokeCap.round
        ..shader = SweepGradient(
          startAngle: 0,
          endAngle: math.pi * 1.4,
          colors: [
            accent.withValues(alpha: 0),
            accent.withValues(alpha: 0.95),
          ],
          transform: GradientRotation(startAngle),
        ).createShader(sweepRect);
      canvas.drawArc(
        sweepRect,
        startAngle,
        connecting ? math.pi * 1.15 : math.pi * 0.85,
        false,
        arcPaint,
      );

      // Orbiting bright energy node at leading edge of sweep
      final leadAngle = startAngle + (connecting ? math.pi * 1.15 : math.pi * 0.85);
      final node = center + Offset(math.cos(leadAngle), math.sin(leadAngle)) * ringRadius;
      canvas.drawCircle(
        node,
        connecting ? 4.2 : 3.5,
        Paint()..color = accent,
      );
      canvas.drawCircle(
        node,
        7.5,
        Paint()..color = accent.withValues(alpha: dark ? 0.35 : 0.25),
      );
    }
  }

  @override
  bool shouldRepaint(_OrbHaloPainter old) =>
      old.accent != accent ||
      old.pulse != pulse ||
      old.spin != spin ||
      old.on != on ||
      old.connecting != connecting ||
      old.ringRadius != ringRadius ||
      old.dark != dark;
}

/// Wavy closed lines around the center, like the contours of a map, fading
/// outwards.
class _OrbitalHudPainter extends CustomPainter {
  _OrbitalHudPainter({
    required this.color,
    required this.muted,
    required this.ringRadius,
    required this.active,
    required this.dark,
  });

  final Color color;
  final Color muted;
  final double ringRadius;
  final bool active;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final outerR = math.min(size.shortestSide / 2 - 4, ringRadius + 24);
    final tickPaint = Paint()..strokeCap = StrokeCap.round;

    // Outer calibrated compass ticks (36 around perimeter)
    const totalTicks = 36;
    for (var i = 0; i < totalTicks; i++) {
      final angle = (i / totalTicks) * 2 * math.pi;
      final isMajor = i % 9 == 0;
      final isMid = i % 3 == 0;
      final len = isMajor ? 8.0 : isMid ? 5.0 : 2.8;
      final r1 = outerR - len;
      final r2 = outerR;
      final c = active ? color : muted;
      tickPaint
        ..strokeWidth = isMajor ? 1.8 : 1.0
        ..color = c.withValues(
          alpha: isMajor
              ? (active ? 0.55 : 0.30)
              : isMid
              ? (active ? 0.30 : 0.16)
              : (active ? 0.16 : 0.08),
        );
      canvas.drawLine(
        center + Offset(math.cos(angle) * r1, math.sin(angle) * r1),
        center + Offset(math.cos(angle) * r2, math.sin(angle) * r2),
        tickPaint,
      );
    }

    // Precision outer bezel ring
    canvas.drawCircle(
      center,
      outerR - 10,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = (active ? color : muted).withValues(alpha: dark ? 0.16 : 0.14),
    );
  }

  @override
  bool shouldRepaint(_OrbitalHudPainter old) =>
      old.color != color ||
      old.muted != muted ||
      old.ringRadius != ringRadius ||
      old.active != active ||
      old.dark != dark;
}

/// The data used of the active account: a ring that fills as it is used,
/// in the quota's color, and the amount in large type.
class _HomeData extends StatelessWidget {
  const _HomeData({
    required this.status,
    required this.palette,
    this.onTap,
    this.compact = false,
  });

  final CoreStatus status;
  final _HomePalette palette;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final p = palette;
    final muted = theme.textTheme.bodySmall?.copyWith(color: p.muted);
    final a = status.activeAccount;
    final usage = a?.usage;
    Widget body;
    if (a == null || usage == null || usage.unlimited) {
      body = Row(
        children: [
          Icon(
            a == null
                ? Icons.person_add_alt_rounded
                : Icons.all_inclusive_rounded,
            color: p.muted,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              a == null
                  ? l.noActiveAccount
                  : usage == null
                  ? l.quotaNotRead
                  : l.unlimited,
              style: theme.textTheme.titleMedium?.copyWith(color: p.text),
            ),
          ),
        ],
      );
    } else {
      final used = usage.usedBytes.clamp(0, usage.limitBytes);
      final fraction = usage.limitBytes == 0 ? 0.0 : used / usage.limitBytes;
      final color = quotaColor(fraction * 100, status.thresholdPercent);
      body = Row(
        children: [
          SizedBox.square(
            dimension: _homeCardContent(compact),
            child: CustomPaint(
              painter: _QuotaRing(
                value: fraction,
                color: color,
                track: p.text.withValues(alpha: 0.08),
              ),
              child: Center(
                child: Text(
                  ltr('${(fraction * 100).round()}%'),
                  style:
                      (compact
                              ? theme.textTheme.labelMedium
                              : theme.textTheme.titleSmall)
                          ?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: p.text,
                          ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.dataUsedTitle, style: muted),
                Text(
                  formatBytes(used),
                  style:
                      (compact
                              ? theme.textTheme.titleLarge
                              : theme.textTheme.headlineSmall)
                          ?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: p.text,
                          ),
                ),
                Text(
                  [
                    l.dataLeftOf(formatBytes(usage.limitBytes)),
                    if (usage.resetAt != null)
                      l.resets(formatDate(l, usage.resetAt!)),
                  ].join(' · '),
                  style: muted,
                ),
              ],
            ),
          ),
        ],
      );
    }
    return _HomeCard(
      palette: p,
      onTap: onTap,
      compact: compact,
      child: Row(
        children: [
          Expanded(child: body),
          Icon(Icons.chevron_right_rounded, color: p.muted),
        ],
      ),
    );
  }
}

class _QuotaRing extends CustomPainter {
  _QuotaRing({required this.value, required this.color, required this.track});

  final double value;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 6.0;
    final rect = (Offset.zero & size).deflate(stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, 2 * math.pi, false, paint..color = track);
    if (value > 0) {
      canvas.drawArc(
        rect,
        -math.pi / 2,
        2 * math.pi * value.clamp(0.0, 1.0),
        false,
        paint..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_QuotaRing old) =>
      old.value != value || old.color != color || old.track != track;
}

/// The proxy's address on the local network, for other devices; a tap
/// copies it.
class _LanChip extends StatefulWidget {
  const _LanChip({required this.port});

  final int port;

  @override
  State<_LanChip> createState() => _LanChipState();
}

class _LanChipState extends State<_LanChip> {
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
    final ip = _ip;
    if (ip == null) return const SizedBox.shrink();
    final address = '$ip:${widget.port}';
    return ActionChip(
      avatar: const Icon(Icons.lan_outlined, size: 18),
      label: Text(l.lanAddress(ltr(address))),
      onPressed: () {
        Clipboard.setData(ClipboardData(text: address));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l.copied(address)),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ),
        );
      },
    );
  }
}

/// Refusals dismissed in this session, by [Notice.key]; a newer refusal of
/// the same kind shows again.
final _dismissedNotices = <String>{};

/// Notes on requests the proxy refused in the last minutes: a port
/// Mozilla's proxy does not connect to, or UDP.
class _Notices extends StatefulWidget {
  const _Notices({required this.notices});

  final List<Notice> notices;

  @override
  State<_Notices> createState() => _NoticesState();
}

class _NoticesState extends State<_Notices> {
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final shown = [
      for (final n in widget.notices)
        if (!_dismissedNotices.contains(n.key) &&
            (n.kind == 'port' || n.kind == 'command'))
          n,
    ];
    if (shown.isEmpty) return const SizedBox.shrink();
    return Column(
      children: [
        for (final n in shown)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Container(
              padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 6, 10),
              decoration: BoxDecoration(
                color: StatusColors.busy.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: StatusColors.busy.withValues(alpha: 0.4),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.info_outline_rounded,
                      color: StatusColors.busy,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          n.kind == 'port'
                              ? l.noticePort(n.detail)
                              : l.noticeCommand,
                          style: theme.textTheme.bodySmall,
                        ),
                        if (n.last != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            [
                              l.noticeTimes(n.count, formatAgo(l, n.last!)),
                              if (n.hosts.isNotEmpty) n.hosts.join(', '),
                            ].join(' · '),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: l.dismiss,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close_rounded, size: 16),
                    onPressed: () =>
                        setState(() => _dismissedNotices.add(n.key)),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// A newer version on GitHub. The desktop apps (Windows, Linux, macOS)
/// install it themselves: Update downloads it (its progress shows here),
/// then the app closes and opens again as the new version; on Android it
/// downloads here and Update opens Android's installer (or, with Update in
/// the app off, Download opens the browser; Updates).
/// After an update, what it did. Closed, a version's notice stays away
/// until a later version.
class _UpdateNotice extends StatelessWidget {
  const _UpdateNotice({
    required this.core,
    required this.settings,
    required this.palette,
  });

  final CoreController core;
  final AppSettings settings;
  final _HomePalette palette;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      Updates.available,
      Updates.failure,
      Updates.resultSeen,
    ]),
    builder: (context, _) {
      final l = AppLocalizations.of(context);
      final update = core.status?.update;
      final release = Updates.available.value;
      final last = update?.last;
      if (last != null &&
          !Updates.resultSeen.value &&
          release?.mandatory != true) {
        return _UpdateBanner(
          palette: palette,
          icon: last.ok ? Icons.check_circle_rounded : Icons.history_rounded,
          text: last.ok ? l.updateDone(last.to) : l.updateRolledBack(last.to),
          tooltip: last.error,
          problem: !last.ok,
          onClose: () => Updates.resultSeen.value = true,
        );
      }
      if (release == null ||
          (!release.mandatory && release.version == settings.dismissedUpdate)) {
        return const SizedBox.shrink();
      }
      final VoidCallback? dismiss = release.mandatory
          ? null
          : () => settings.update(dismissedUpdate: release.version);
      if (update == null) {
        return _UpdateBanner(
          palette: palette,
          icon: Icons.system_update_rounded,
          text: release.mandatory
              ? l.updateRequired(release.version)
              : l.updateAvailable(release.version),
          problem: release.mandatory,
          action: release.url.isEmpty
              ? null
              : (
                  label: l.download,
                  icon: Icons.download_rounded,
                  onPressed: () => openDownload(context, release),
                ),
          onClose: dismiss,
        );
      }
      final mine = update.version == release.version;
      if (mine && (update.downloading || update.installing)) {
        return _UpdateBanner(
          palette: palette,
          icon: Icons.downloading_rounded,
          text: update.downloading
              ? l.updateDownloading(release.version)
              : l.updateInstalling(release.version),
          busy: true,
          progress: update.downloading ? update.progress : null,
        );
      }
      final failure =
          Updates.failure.value ??
          (mine && update.failed ? update.error : null);
      if (failure != null) {
        return _UpdateBanner(
          palette: palette,
          icon: Icons.error_outline_rounded,
          text: l.updateFailed(release.version),
          tooltip: failure,
          problem: true,
          action: (
            label: l.tryAgain,
            icon: Icons.refresh_rounded,
            onPressed: () => Updates.update(release),
          ),
          onClose: dismiss,
        );
      }
      return _UpdateBanner(
        palette: palette,
        icon: Icons.system_update_rounded,
        problem: release.mandatory,
        text: release.mandatory
            ? l.updateRequired(release.version)
            : mine && update.ready
            ? l.updateReady(release.version)
            : l.updateAvailable(release.version),
        action: (
          label: l.updateNow,
          icon: Icons.system_update_alt_rounded,
          onPressed: () => Updates.update(release),
        ),
        onClose: dismiss,
      );
    },
  );
}

/// The update notice's look: a rounded bar in the connected color (amber
/// for a problem, with the core's reason on hover), a button, a close
/// button, and a progress bar under the text while busy.
class _UpdateBanner extends StatelessWidget {
  const _UpdateBanner({
    required this.palette,
    required this.icon,
    required this.text,
    this.tooltip = '',
    this.problem = false,
    this.action,
    this.busy = false,
    this.progress,
    this.onClose,
  });

  final _HomePalette palette;
  final IconData icon;
  final String text;
  final String tooltip;
  final bool problem;
  final ({String label, IconData icon, VoidCallback onPressed})? action;

  /// A bar under the text: the download's [progress], or under way
  /// (null).
  final bool busy;
  final double? progress;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final p = palette;
    final color = problem ? StatusColors.busy : p.connected;
    final action = this.action;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: color.withValues(alpha: p.dark ? 0.16 : 0.12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: color.withValues(alpha: 0.4)),
        ),
        child: Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
            14,
            6,
            onClose == null ? 14 : 6,
            6,
          ),
          child: Row(
            children: [
              // The notice with its button is one place to choose: a
              // remote's down arrow from the switch reaches it (the button
              // alone stands aside, out of the arrow's line), and OK runs
              // the button's action; right goes on to close.
              Expanded(
                child: InkWell(
                  onTap: action?.onPressed,
                  borderRadius: BorderRadius.circular(12),
                  child: Row(
                    children: [
                      Icon(icon, color: color),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Tooltip(
                                message: tooltip,
                                child: Text(
                                  text,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: p.text,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (busy) ...[
                                const SizedBox(height: 8),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: LinearProgressIndicator(
                                    value: progress,
                                    minHeight: 4,
                                    color: color,
                                    backgroundColor: color.withValues(
                                      alpha: 0.2,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      if (action != null) ...[
                        const SizedBox(width: 8),
                        // Solid, in the banner's color: the one thing to
                        // press (focus goes to the whole notice).
                        ExcludeFocus(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: color,
                              foregroundColor: Colors.white,
                              visualDensity: VisualDensity.compact,
                              // From the theme, for its font (Vazirmatn in
                              // Persian): a bare style would replace it.
                              textStyle: theme.textTheme.labelLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            onPressed: action.onPressed,
                            icon: Icon(action.icon, size: 18),
                            label: Text(action.label),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (onClose != null)
                IconButton(
                  tooltip: l.dismiss,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.close_rounded, size: 18, color: p.muted),
                  onPressed: onClose,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// TUN mode refused a program's UDP that looks like a call or a game (on a port
/// Mozilla does not carry): the program by name. Sending its UDP directly is
/// chosen in the TUN settings, on purpose: a button here could be pressed without
/// knowing what it gives away. Once seen, the card goes after a minute, and stays
/// away while the same program is the one refused and the TUN runs.
class _UdpNotice extends StatefulWidget {
  const _UdpNotice({
    required this.status,
    required this.settings,
    required this.palette,
  });

  final CoreStatus status;
  final AppSettings settings;
  final _HomePalette palette;

  @override
  State<_UdpNotice> createState() => _UdpNoticeState();
}

class _UdpNoticeState extends State<_UdpNotice> {
  static const _showFor = Duration(seconds: 60);

  /// The program the card is out for, and whether its minute is over; the
  /// minute starts when the card can first be seen (the window is shown, the
  /// app in front), also when the home page is built again meanwhile.
  static String? _shownFor;
  static bool _over = false;
  static Timer? _minute;
  static final _changed = ValueNotifier(0);

  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _changed.addListener(_rebuild);
    // Shown from the tray, or the app brought to the front: seen now.
    _lifecycle = AppLifecycleListener(onStateChange: (_) => _rebuild());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _changed.removeListener(_rebuild);
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  /// Whether the user can see the home page now.
  static bool get _seen {
    final state = WidgetsBinding.instance.lifecycleState;
    return (state == AppLifecycleState.resumed ||
            state == AppLifecycleState.inactive) &&
        !Updates.windowHidden();
  }

  /// Whether to show the card for [program] ("" for none) now.
  bool _visible(String program) {
    if (program.isEmpty) {
      // The TUN stopped, or the program skips the VPN now: a later refusal
      // shows again.
      _shownFor = null;
      _over = false;
      _minute?.cancel();
      _minute = null;
      return false;
    }
    if (program != _shownFor) {
      _shownFor = program;
      _over = false;
      _minute?.cancel();
      _minute = null;
    }
    if (!_over && _minute == null && _seen) {
      _minute = Timer(_showFor, () {
        _over = true;
        _changed.value++;
      });
    }
    return !_over;
  }

  /// A program by the name people know: without ".exe".
  static String _label(String program) => program.toLowerCase().endsWith('.exe')
      ? program.substring(0, program.length - 4)
      : program;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.settings,
    builder: (context, _) {
      final status = widget.status, settings = widget.settings;
      final tun = status.tun;
      final refused = status.tunMode && tun != null && tun.on
          ? tun.refusedUdp
          : '';
      if (!_visible(refused) ||
          !tun!.programsSupported ||
          !settings.udpNotice) {
        return const SizedBox.shrink();
      }
      final program = refused;
      final l = AppLocalizations.of(context);
      final theme = Theme.of(context);
      final p = widget.palette;
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Material(
          color: StatusColors.busy.withValues(alpha: p.dark ? 0.16 : 0.12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: StatusColors.busy.withValues(alpha: 0.4)),
          ),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 6, 8),
            child: Row(
              children: [
                const Icon(
                  Icons.warning_amber_rounded,
                  color: StatusColors.busy,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    l.udpNoticeBody(ltr(_label(program))),
                    style: theme.textTheme.bodyMedium?.copyWith(color: p.text),
                  ),
                ),
                const SizedBox(width: 8),
                // The style starts from the theme, for its font.
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: p.muted,
                    visualDensity: VisualDensity.compact,
                    textStyle: theme.textTheme.labelLarge,
                  ),
                  onPressed: () => settings.update(udpNotice: false),
                  icon: const Icon(Icons.visibility_off_outlined, size: 18),
                  label: Text(l.dontShowAgain),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// When the user connects and the active account is nearly used up with
/// no other account to take over: adding an account gives another month's
/// data. Shown once per connection, for a minute; closed, it stays away for
/// a day.
class _LowQuotaNotice extends StatefulWidget {
  const _LowQuotaNotice({
    required this.core,
    required this.status,
    required this.settings,
    required this.connected,
    required this.palette,
  });

  final CoreController core;
  final CoreStatus status;
  final AppSettings settings;
  final bool connected;
  final _HomePalette palette;

  @override
  State<_LowQuotaNotice> createState() => _LowQuotaNoticeState();
}

class _LowQuotaNoticeState extends State<_LowQuotaNotice> {
  /// Below this much left, the account is running out.
  static const _left = 5 << 30;
  static const _showFor = Duration(seconds: 60);
  static const _quiet = Duration(hours: 24);

  /// The connection it was shown for (the proxy's start), and whether its
  /// minute is over: once per connection, also when the home page is
  /// built again meanwhile.
  static DateTime? _shownFor;
  static bool _started = false;
  static bool _over = false;
  static Timer? _minute;
  static final _changed = ValueNotifier(0);

  @override
  void initState() {
    super.initState();
    _changed.addListener(_rebuild);
  }

  @override
  void dispose() {
    _changed.removeListener(_rebuild);
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  bool get _due {
    final active = widget.status.activeAccount;
    final usage = active?.usage;
    if (!widget.connected || active == null || usage == null) return false;
    if (usage.unlimited || usage.limitBytes == 0) return false;
    if (usage.remainingBytes >= _left) return false;
    // Another account that can take over: the app moves to it by itself.
    final others = widget.core.accounts?.accounts ?? const <Account>[];
    final spare = others.any(
      (a) =>
          a.id != active.id &&
          a.enabled &&
          a.status == AccountStatus.ready &&
          (a.usage?.unlimited == true ||
              (a.usage?.remainingBytes ?? 0) >= _left),
    );
    if (spare) return false;
    final closed = widget.settings.lowQuotaDismissedAt;
    return closed == null || DateTime.now().difference(closed) >= _quiet;
  }

  /// Whether to show it now; the minute starts at the first look of a
  /// connection.
  bool _visible() {
    if (!_due) return false;
    final connection = widget.status.proxy?.startedAt;
    if (!_started || _shownFor != connection) {
      _started = true;
      _shownFor = connection;
      _over = false;
      _minute?.cancel();
      _minute = Timer(_showFor, () {
        _over = true;
        _changed.value++;
      });
    }
    return !_over;
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible()) return const SizedBox.shrink();
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final p = widget.palette;
    final usage = widget.status.activeAccount!.usage!;
    String rounded(int bytes) => formatBytes(bytes).replaceAll('.0 ', ' ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: StatusColors.busy.withValues(alpha: p.dark ? 0.16 : 0.12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: StatusColors.busy.withValues(alpha: 0.4)),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 10, 6, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.data_usage_rounded,
                      color: StatusColors.busy,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      l.lowQuotaNotice(rounded(usage.limitBytes)),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: p.text,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: l.close,
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.close_rounded, size: 18, color: p.muted),
                    onPressed: () {
                      widget.settings.update(
                        lowQuotaDismissedAt: DateTime.now(),
                      );
                      setState(() {});
                    },
                  ),
                ],
              ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  onPressed: () =>
                      startAddAccount(context, widget.core, widget.settings),
                  icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                  label: Text(l.addAccount),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Horizontal quick-pick bar for Auto (Recommended), Fastest, and any pinned
/// favorite countries right on the phone Home screen, showing cached real
/// latency (ms) next to favorite countries once measured.
class _HomeQuickChip extends StatelessWidget {
  const _HomeQuickChip({
    required this.palette,
    required this.accent,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.leading,
    this.textDirection,
    this.pingMs,
  });

  final _HomePalette palette;
  final Color accent;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget leading;
  final TextDirection? textDirection;
  final int? pingMs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ping = pingMs;
    return Material(
      color: selected ? accent.withValues(alpha: 0.22) : palette.card,
      shape: StadiumBorder(
        side: BorderSide(
          color: selected ? accent.withValues(alpha: 0.65) : palette.cardBorder,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              leading,
              const SizedBox(width: 6),
              Text(
                label,
                textDirection: textDirection,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: selected ? palette.text : palette.muted,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                ),
              ),
              if (ping != null && ping > 0) ...[
                const SizedBox(width: 5),
                Text(
                  '${ping}ms',
                  textDirection: TextDirection.ltr,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: delayColor(ping),
                    fontWeight: FontWeight.w800,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickLocationChips extends StatefulWidget {
  const _QuickLocationChips({
    required this.core,
    required this.settings,
    required this.selection,
    required this.palette,
    required this.accent,
    this.onOpenServers,
  });

  final CoreController core;
  final AppSettings settings;
  final String selection;
  final _HomePalette palette;
  final Color accent;
  final VoidCallback? onOpenServers;

  @override
  State<_QuickLocationChips> createState() => _QuickLocationChipsState();
}

class _QuickLocationChipsState extends State<_QuickLocationChips> {
  bool _fetched = false;

  @override
  void initState() {
    super.initState();
    _maybePrefetch();
  }

  @override
  void didUpdateWidget(covariant _QuickLocationChips oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.core != widget.core ||
        !listEquals(
          oldWidget.settings.favoriteCountries,
          widget.settings.favoriteCountries,
        )) {
      _maybePrefetch();
    }
  }

  void _maybePrefetch() {
    if (_fetched ||
        widget.settings.favoriteCountries.isEmpty ||
        LocationPingCache.latencies.value.isNotEmpty) {
      return;
    }
    final api = widget.core.api;
    if (api == null) return;
    _fetched = true;
    unawaited(() async {
      try {
        final list = await api.locations();
        LocationPingCache.recordAll(list.locations);
      } on Exception {
        // Best-effort prefetch; Servers page updates latency on open or ping.
      }
    }());
  }

  @override
  Widget build(BuildContext context) {
    final ms = MobileStrings.of(context);
    final chosen = widget.selection.trim().toLowerCase();
    final favorites = widget.settings.favoriteCountries;
    final palette = widget.palette;
    final accent = widget.accent;
    final core = widget.core;
    final onOpenServers = widget.onOpenServers;

    Widget chip({
      required String label,
      required bool selected,
      required VoidCallback onTap,
      required Widget leading,
      TextDirection? textDirection,
      int? pingMs,
    }) => _HomeQuickChip(
      palette: palette,
      accent: accent,
      label: label,
      selected: selected,
      onTap: onTap,
      leading: leading,
      textDirection: textDirection,
      pingMs: pingMs,
    );

    return ValueListenableBuilder<Map<String, int>>(
      valueListenable: LocationPingCache.latencies,
      builder: (context, pings, _) => SizedBox(
        height: 34,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            chip(
              label: ms.quickFastest,
              selected: chosen == 'fastest',
              leading: Icon(
                Icons.bolt_rounded,
                size: 15,
                color: chosen == 'fastest' ? accent : palette.muted,
              ),
              onTap: () {
                unawaited(HapticFeedback.selectionClick());
                runShowingErrors(context, () => core.setLocation('fastest'));
              },
            ),
            const SizedBox(width: 8),
            chip(
              label: ms.quickAuto,
              selected: chosen.isEmpty,
              leading: Icon(
                Icons.auto_awesome_rounded,
                size: 14,
                color: chosen.isEmpty ? accent : palette.muted,
              ),
              onTap: () {
                unawaited(HapticFeedback.selectionClick());
                runShowingErrors(context, () => core.setLocation(''));
              },
            ),
            for (final code in favorites) ...[
              const SizedBox(width: 8),
              chip(
                label: code,
                textDirection: TextDirection.ltr,
                selected: chosen == code.toLowerCase(),
                leading: CountryFlag(code: code, width: 18),
                pingMs: pings[code.trim().toUpperCase()],
                onTap: () {
                  unawaited(HapticFeedback.selectionClick());
                  runShowingErrors(context, () => core.setLocation(code));
                },
              ),
            ],
            if (onOpenServers != null) ...[
              const SizedBox(width: 8),
              chip(
                label: ms.allServersShort,
                selected: false,
                leading: Icon(
                  Icons.public_rounded,
                  size: 14,
                  color: palette.muted,
                ),
                onTap: onOpenServers,
              ),
            ],

          ],
        ),
      ),
    );
  }
}

/// Compact scrollable capsule switcher separating Engine Selection (Mozilla VPN,
/// V2Ray/Multi-Protocol, Telegram Proxy) from transport/mode capsules so narrow
/// phones never crowd or clip buttons.
/// Unified 3-mode switch: One primary VPN mode uniting Mozilla, WARP, and
/// V2Ray/WireGuard/OpenVPN/SSH servers, plus Proxy-Only Telegram and Private DNS.
class _MainModeSwitch extends StatelessWidget {
  const _MainModeSwitch({
    required this.palette,
    required this.accent,
    required this.core,
    required this.status,
    required this.settings,
    required this.dnsMode,
    required this.onChooseDns,
  });

  final _HomePalette palette;
  final Color accent;
  final CoreController core;
  final CoreStatus status;
  final AppSettings settings;
  final bool dnsMode;
  final VoidCallback onChooseDns;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final ms = MobileStrings.of(context);
    final theme = Theme.of(context);
    final selected = dnsMode
        ? 'dns'
        : status.engineMode == 'tg_proxy'
        ? 'tg_proxy'
        : 'vpn';

    Widget option({
      required String id,
      required IconData icon,
      required String label,
      required VoidCallback onTap,
    }) {
      final active = selected == id;
      return Expanded(
        child: Material(
          key: Key('mode_pill_$id'),
          color: active ? accent.withValues(alpha: 0.22) : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 16, color: active ? accent : palette.muted),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      softWrap: false,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: active ? palette.text : palette.muted,
                        fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: Container(
        key: const Key('main_mode_switch'),
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: palette.card,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
        child: Row(
          children: [
            option(
              id: 'vpn',
              icon: Icons.vpn_lock_rounded,
              label: l.modeVpn,
              onTap: () {
                unawaited(HapticFeedback.selectionClick());
                if (dnsMode) settings.update(homeConnectionMode: 'vpn');
                if (status.engineMode == 'tg_proxy') {
                  final targetEngine = status.activeProfile != null
                      ? 'profiles'
                      : status.totalAccounts > 0
                      ? 'mozilla'
                      : 'profiles';
                  runShowingErrors(
                    context,
                    () => core.activateProfile(
                      status.activeProfile?.id ?? '',
                      engineMode: targetEngine,
                    ),
                  );
                }
              },
            ),
            const SizedBox(width: 2),
            option(
              id: 'tg_proxy',
              icon: Icons.send_rounded,
              label: ms.engineTgProxyShort,
              onTap: () {
                unawaited(HapticFeedback.selectionClick());
                if (dnsMode) settings.update(homeConnectionMode: 'vpn');
                runShowingErrors(
                  context,
                  () => core.activateProfile('', engineMode: 'tg_proxy'),
                );
              },
            ),
            const SizedBox(width: 2),
            option(
              id: 'dns',
              icon: Icons.dns_rounded,
              label: ms.modeDns,
              onTap: onChooseDns,
            ),
          ],
        ),
      ),
    );
  }
}

/// Unified Home Server Hero Card + Quick Actions across Mozilla, WARP, and V2Ray/OVPN/WG.
class _UnifiedVpnServerSection extends StatelessWidget {
  const _UnifiedVpnServerSection({
    required this.palette,
    required this.accent,
    required this.core,
    required this.status,
    required this.settings,
    required this.place,
    required this.connected,
    required this.placeCard,
    required this.dataCard,
    this.compact = false,
    this.onOpenServers,
    this.onOpenAccounts,
  });

  final _HomePalette palette;
  final Color accent;
  final CoreController core;
  final CoreStatus status;
  final AppSettings settings;
  final HomePlace place;
  final bool connected;
  final Widget placeCard;
  final Widget dataCard;
  final bool compact;
  final VoidCallback? onOpenServers;
  final VoidCallback? onOpenAccounts;

  @override
  Widget build(BuildContext context) {
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final isProfileEngine = status.engineMode == 'profiles';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!isProfileEngine && status.totalAccounts > 0 && !compact) ...[
          _QuickLocationChips(
            core: core,
            settings: settings,
            selection: status.selection,
            palette: palette,
            accent: accent,
            onOpenServers: onOpenServers,
          ),
          const SizedBox(height: 10),
        ],
        if (compact)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: placeCard),
                const SizedBox(width: 12),
                Expanded(child: dataCard),
              ],
            ),
          )
        else if (MediaQuery.sizeOf(context).width >= 660)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: placeCard),
                const SizedBox(width: 12),
                Expanded(child: dataCard),
              ],
            ),
          )
        else ...[
          placeCard,
          const SizedBox(height: 10),
          dataCard,
        ],
        if (!compact &&
            ((isProfileEngine && status.activeProfile == null) ||
                (!isProfileEngine && status.totalAccounts == 0))) ...[
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: () => runShowingErrors(
                  context,
                  () => core.registerWarp(activate: true),
                ),
                icon: const Icon(Icons.cloud_done_rounded, size: 17),
                label: Text(isFa ? 'ساخت WARP رایگان' : 'Free WARP'),
              ),
              OutlinedButton.icon(
                onPressed: () => showProfileImportDialog(
                  context,
                  core,
                  activateOnImport: true,
                ),
                icon: const Icon(Icons.add_link_rounded, size: 17),
                label: Text(isFa ? 'افزودن V2Ray / اشتراک' : 'Import / Sub'),
              ),
            ],
          ),
        ] else if (!compact) ...[
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              if (onOpenServers != null)
                _HomeQuickChip(
                  palette: palette,
                  accent: accent,
                  selected: false,
                  leading: Icon(Icons.public_rounded, size: 15, color: accent),
                  label: isFa ? 'همه سرورها و پینگ' : 'All Servers',
                  onTap: onOpenServers!,
                ),
              _HomeQuickChip(
                palette: palette,
                accent: accent,
                selected: false,
                leading: Icon(Icons.cloud_done_rounded, size: 15, color: palette.second),
                label: isFa ? 'ساخت WARP رایگان' : 'Free WARP',
                onTap: () => runShowingErrors(
                  context,
                  () => core.registerWarp(activate: true),
                ),
              ),
              _HomeQuickChip(
                palette: palette,
                accent: accent,
                selected: false,
                leading: Icon(Icons.add_link_rounded, size: 15, color: palette.muted),
                label: isFa ? 'افزودن V2Ray / اشتراک' : 'Import / Sub',
                onTap: () => showProfileImportDialog(
                  context,
                  core,
                  activateOnImport: true,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _TgProxyHomeCard extends StatelessWidget {
  const _TgProxyHomeCard({
    required this.palette,
    required this.accent,
    required this.core,
    required this.status,
    this.compact = false,
  });

  final _HomePalette palette;
  final Color accent;
  final CoreController core;
  final CoreStatus status;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final ms = MobileStrings.of(context);
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final tg = status.telegramProxy;
    final listen = (tg?.listenAddr.isNotEmpty ?? false)
        ? tg!.listenAddr
        : '127.0.0.1:1443';
    final mtLink = (tg?.mtprotoLink.isNotEmpty ?? false)
        ? tg!.mtprotoLink
        : 'tg://proxy?server=127.0.0.1&port=1443&secret=dd00000000000000000000000000000000';
    final socksLink = (tg?.socksLink.isNotEmpty ?? false)
        ? tg!.socksLink
        : 'tg://socks?server=127.0.0.1&port=10808';

    return _HomeCard(
      palette: palette,
      compact: compact,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.send_rounded, color: accent, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ms.sectionTelegramProxy,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: palette.text,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${ltr(listen)} · ${(tg?.fakeTlsActive ?? false) ? "FakeTLS ee" : "Obfs dd"}'
                      '${(tg?.mediaRescue ?? true) ? " · Media Rescue" : ""}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: palette.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: () => runShowingErrors(context, () async {
              if (tg?.running == true && status.engineMode == 'tg_proxy') {
                await core.setOn(false);
              } else {
                await ensureTgProxyAndGetLink(core);
              }
            }),
            icon: Icon(
              tg?.running == true
                  ? Icons.power_off_rounded
                  : Icons.power_settings_new_rounded,
              size: 18,
            ),
            label: Text(
              tg?.running == true
                  ? (isFa ? 'قطع پروکسی تلگرام' : 'Disconnect Telegram Proxy')
                  : (isFa ? 'اتصال پروکسی تلگرام' : 'Connect Telegram Proxy'),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: () => runShowingErrors(context, () async {
                  final link = await ensureTgProxyAndGetLink(core);
                  if (!context.mounted) return;
                  await openTelegramDeepLink(context, link.isNotEmpty ? link : mtLink);
                }),
                icon: const Icon(Icons.telegram, size: 18),
                label: Text(ms.connectTelegramTap),
              ),
              OutlinedButton.icon(
                onPressed: () => runShowingErrors(context, () async {
                  final link = await ensureTgProxyAndGetLink(core, socks: true);
                  if (!context.mounted) return;
                  await openTelegramDeepLink(context, link.isNotEmpty ? link : socksLink);
                }),
                icon: const Icon(Icons.call_rounded, size: 16),
                label: Text(ms.connectTelegramSocksTap),
              ),
              OutlinedButton.icon(
                onPressed: () => showQrShareDialog(
                  context,
                  title: isFa ? 'بارکد QR پروکسی تلگرام' : 'Telegram Proxy QR',
                  payload: mtLink,
                  subtitle: listen,
                ),
                icon: const Icon(Icons.qr_code_2_rounded, size: 16),
                label: Text(isFa ? 'بارکد QR' : 'QR'),
              ),
              OutlinedButton.icon(
                onPressed: () => runShowingErrors(
                  context,
                  () => core.runAutoPilot(apply: true),
                ),
                icon: const Icon(Icons.auto_mode_rounded, size: 16),
                label: Text(isFa ? 'اتوپایلت' : 'Auto-Pilot'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
