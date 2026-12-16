import 'dart:io';

import 'package:flutter/material.dart';

import '../app_settings.dart';
import '../core/android_core.dart';
import '../core/core_controller.dart';
import '../l10n/app_localizations.dart';
import '../mobile/connection_doctor.dart';
import '../mobile/mobile_strings.dart';
import 'about_page.dart';
import 'achaemenid_symbols.dart';
import 'announcement_panel.dart';
import 'accounts_page.dart';
import 'app_tour_anchor.dart';
import 'home_scrolls_panel.dart';
import 'logs_page.dart';
import 'persian_theme_widgets.dart';
import 'overview_page.dart';
import 'pro_page.dart';
import 'servers_page.dart';
import 'settings_page.dart';
import 'welcome_page.dart';
import 'widgets.dart';

/// The phone layout: two tabs, Home and Settings, as phone apps have. The
/// rest (accounts, servers, each group of settings, logs, about) opens as a
/// page of its own with the system's back button.
class MobileShell extends StatefulWidget {
  const MobileShell({
    super.key,
    required this.core,
    required this.settings,
    required this.banner,
    this.noCore,
  });

  final CoreController core;
  final AppSettings settings;

  /// Shown above the page when the core stopped answering.
  final Widget? banner;

  /// Shown in place of the pages until the core first answers.
  final Widget? noCore;

  @override
  State<MobileShell> createState() => _MobileShellState();
}

class _MobileShellState extends State<MobileShell> {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    AndroidCore.homeRequests.addListener(_openHome);
    AppTourController.homeResetRequests.addListener(_openHome);
    AndroidCore.proRequests.addListener(_openPro);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final route = await AndroidCore.getPendingRoute();
      if (route == 'pro' && mounted) {
        _openPro();
      }
    });
  }

  void _openHome() {
    if (mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
      setState(() => _tab = 0);
    }
  }
  void _openPro() {
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => Scaffold(
          appBar: AppBar(title: Text(MobileStrings.of(context).proTitle)),
          body: SafeArea(
            top: false,
            child: AchaemenidBackdrop(
              enabled: widget.settings.designTheme == AppDesignTheme.achaemenid,
              watermark: AchaemenidSymbol.derafsh,
              secondaryWatermark: AchaemenidSymbol.simurgh,
              child: ProPage(settings: widget.settings, core: widget.core),
            ),
          ),
        ),
        transitionsBuilder: (_, animation, _, child) => FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
          child: SlideTransition(
            position: Tween(begin: const Offset(0, 0.025), end: Offset.zero)
                .animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
            child: child,
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    AndroidCore.homeRequests.removeListener(_openHome);
    AppTourController.homeResetRequests.removeListener(_openHome);
    AndroidCore.proRequests.removeListener(_openPro);
    super.dispose();
  }

  /// Opens [page] under a top bar named [title]; it follows the core.
  void _push(
    String title,
    Widget Function() page, {
    AchaemenidSymbol watermark = AchaemenidSymbol.shirdal,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => ListenableBuilder(
          listenable: Listenable.merge([widget.core, widget.settings]),
          builder: (context, _) => Scaffold(
            appBar: AppBar(title: Text(title)),
            body: SafeArea(
              top: false,
              child: AchaemenidBackdrop(
                enabled:
                    widget.settings.designTheme == AppDesignTheme.achaemenid,
                watermark: watermark,
                secondaryWatermark: AchaemenidSymbol.lotusRosette,
                child: OwnTopBar(child: _readable(page())),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// [page] no wider than a line can be read on a tablet; the home page
  /// keeps the whole width for its colors and limits its own content.
  static Widget _readable(Widget page) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720),
      child: page,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final core = widget.core;
    final settings = widget.settings;
    void openServers() => _push(
      l.navServers,
      () => ServersPage(core: core, settings: settings),
      watermark: AchaemenidSymbol.derafsh,
    );
    void openAccounts() => _push(
      l.navAccounts,
      () => AccountsPage(core: core, settings: settings),
      watermark: AchaemenidSymbol.shirdal,
    );
    void openConnection() => _push(
      l.sectionConnection,
      () => SettingsPage(
        core: core,
        settings: settings,
        section: SettingsSection.connection,
      ),
      watermark: AchaemenidSymbol.column,
    );
    void openDns() => _push(
      l.sectionDns,
      () => SettingsPage(
        core: core,
        settings: settings,
        section: SettingsSection.dns,
      ),
      watermark: AchaemenidSymbol.arash,
    );
    void openPro() => _openPro();
    void openUpstreamProxy() => _push(
      l.upstreamProxy,
      () => SettingsPage(
        core: core,
        settings: settings,
        section: SettingsSection.upstreamProxy,
      ),
      watermark: AchaemenidSymbol.immortalShield,
    );
    void openLogs() => _push(
      l.navLogs,
      () => LogsPage(core: core, settings: settings),
      watermark: AchaemenidSymbol.cuneiform,
    );
    void openSettingsSheet() => _push(
      l.navSettings,
      () => _SettingsList(
        onOpenServers: openServers,
        onOpenAccounts: openAccounts,
        push: _push,
        core: core,
        settings: settings,
      ),
      watermark: AchaemenidSymbol.faravahar,
    );
    return ListenableBuilder(
      listenable: Listenable.merge([core, settings]),
      builder: (context, _) {
        final page =
            widget.noCore ??
            OverviewPage(
              core: core,
              settings: settings,
              onOpenServers: openServers,
              onOpenAccounts: openAccounts,
              onOpenConnection: openConnection,
              onOpenUpstreamProxy: openUpstreamProxy,
              onOpenDns: openDns,
              onOpenPro: openPro,
              onOpenLogs: openLogs,
              onOpenSettings: openSettingsSheet,
              phone: true,
            );
        return PopScope(
          canPop: _tab == 0,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) setState(() => _tab = 0);
          },
          child: Scaffold(
            body: SafeArea(
              top: widget.noCore != null || widget.banner != null,
              child: AnnouncementOverlay(
                settings: settings,
                onOpenUpdates: () => _push(
                  l.checkUpdates,
                  () => AboutPage(core: core, settings: settings),
                ),
                child: Column(
                  children: [
                    ?widget.banner,
                    Expanded(child: page),
                  ],
                ),
              ),
            ),
            bottomNavigationBar: widget.noCore != null
                ? null
                : ParchmentScrollNav(
                    compact: MediaQuery.sizeOf(context).width < 380,
                    selected: StagingOrchestrator.selectedScrollTab(settings),
                    activeTab: StagingOrchestrator.activeConnectedScroll(
                      core.status,
                      settings,
                    ),
                    vpnLabel: 'VPN',
                    dnsLabel: 'DNS',
                    proxyLabel: 'Proxy',
                    onSelect: (tab) => settings.update(
                      homeConnectionMode: switch (tab) {
                        PersianScrollTab.vpn => 'vpn',
                        PersianScrollTab.dns => 'dns',
                        PersianScrollTab.proxy => 'proxy',
                      },
                    ),
                  ),
          ),
        );
      },
    );
  }
}

/// The Settings tab: what the app manages, the groups of settings, and the
/// app's own pages.
class _SettingsList extends StatelessWidget {
  const _SettingsList({
    required this.onOpenServers,
    required this.onOpenAccounts,
    required this.push,
    required this.core,
    required this.settings,
  });

  final VoidCallback onOpenServers;
  final VoidCallback onOpenAccounts;
  final void Function(
    String title,
    Widget Function() page, {
    AchaemenidSymbol watermark,
  }) push;
  final CoreController core;
  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final p = PersianColors.of(context);
    Widget group(String title, List<Widget> tiles) =>
        SettingsGroup(title: title, tiles: tiles);
    Widget tile(
      IconData icon,
      String title,
      VoidCallback onTap, {
      AchaemenidSymbol? symbol,
    }) => ListTile(
      leading: p.isAchaemenid && symbol != null
          ? AchaemenidSymbolBadge(
              symbol: symbol,
              size: 36,
              color: p.goldAccent,
              backgroundColor: p.goldAccent.withValues(alpha: 0.11),
              borderColor: p.stoneBorder,
            )
          : Icon(icon),
      title: Text(title),
      // Mirrors itself in right-to-left languages.
      trailing: Icon(
        Icons.chevron_right_rounded,
        color: p.isAchaemenid ? p.bronzeAccent : null,
      ),
      onTap: onTap,
    );
    Widget section(
      SettingsSection section,
      IconData icon,
      String name, {
      AchaemenidSymbol? symbol,
    }) => tile(
      icon,
      name,
      () => push(
        name,
        () => SettingsPage(core: core, settings: settings, section: section),
        watermark: symbol ?? symbolForSettingsSection(section),
      ),
      symbol: symbol ?? symbolForSettingsSection(section),
    );
    return SingleChildScrollView(
      padding: pagePadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageTitle(l.settingsTitle),
          // Language and theme first, what someone looks for before anything
          // else, with which country and account; then how the traffic goes,
          // what helps when Mozilla is blocked, and the app itself.
          group(l.sectionGeneral, [
            section(
              SettingsSection.general,
              Icons.tune_rounded,
              l.sectionGeneral,
            ),
            section(
              SettingsSection.protocols,
              Icons.hub_rounded,
              MobileStrings.of(context).sectionProtocols,
            ),
            section(
              SettingsSection.telegramProxy,
              Icons.send_rounded,
              MobileStrings.of(context).sectionTelegramProxy,
            ),
            tile(
              Icons.public_rounded,
              l.navServers,
              onOpenServers,
              symbol: AchaemenidSymbol.column,
            ),
            tile(
              Icons.people_outline_rounded,
              l.navAccounts,
              onOpenAccounts,
              symbol: AchaemenidSymbol.cyrusCylinder,
            ),
          ]),
          group(l.groupNetwork, [
            tile(
              Icons.auto_fix_high_rounded,
              MobileStrings.of(context).smartDoctor,
              () => showConnectionDoctorSheet(context, core),
              symbol: AchaemenidSymbol.homaWing,
            ),
            section(
              SettingsSection.autoPilot,
              Icons.auto_mode_rounded,
              MobileStrings.of(context).sectionAutoPilot,
            ),
            section(
              SettingsSection.connection,
              Icons.vpn_lock_outlined,
              l.sectionConnection,
            ),
            section(
              SettingsSection.routing,
              Icons.alt_route_rounded,
              l.sectionRouting,
            ),
            section(SettingsSection.dns, Icons.dns_rounded, l.sectionDns),
          ]),
          group(l.sectionBypass, [
            section(SettingsSection.relay, Icons.cloud_outlined, l.apiRelay),
            section(
              SettingsSection.fragment,
              Icons.content_cut_rounded,
              l.tlsFragment,
            ),
            section(
              SettingsSection.upstreamProxy,
              Icons.lan_outlined,
              l.upstreamProxy,
            ),
          ]),
          group(l.groupApp, [
            KeyedSubtree(
              key: const Key('settings_tutorial_tile'),
              child: tile(
                Icons.school_rounded,
                Localizations.localeOf(context).languageCode == 'fa'
                    ? 'آموزش گام‌به‌گام برنامه'
                    : 'App Tutorial (Spotlight)',
                () {
                  if (AppTourController.hasHost) {
                    AppTourController.requestReplay();
                  } else {
                    Navigator.of(context).popUntil((route) => route.isFirst);
                    showInteractiveAppTour(
                      context,
                      core: core,
                      settings: settings,
                    );
                  }
                },
                symbol: AchaemenidSymbol.mithraTorch,
              ),
            ),
            section(
              SettingsSection.guide,
              Icons.menu_book_rounded,
              MobileStrings.of(context).sectionFeatureGuide,
            ),
            // The app's port and the web dashboard: computers only (a narrow
            // window shows this layout too).
            if (!Platform.isAndroid)
              section(
                SettingsSection.advanced,
                Icons.build_outlined,
                l.sectionAdvanced,
              ),
            tile(
              Icons.receipt_long_outlined,
              l.navLogs,
              () => push(
                l.navLogs,
                () => LogsPage(core: core, settings: settings),
                watermark: AchaemenidSymbol.cuneiform,
              ),
              symbol: AchaemenidSymbol.cuneiform,
            ),
            tile(
              Icons.info_outline_rounded,
              l.navAbout,
              () => push(
                l.navAbout,
                () => AboutPage(core: core, settings: settings),
                watermark: AchaemenidSymbol.shirdal,
              ),
              symbol: AchaemenidSymbol.shirdal,
            ),
          ]),
        ],
      ),
    );
  }
}
