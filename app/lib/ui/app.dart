import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'achaemenid_symbols.dart';
import 'home_scrolls_panel.dart';
import 'persian_theme_widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../app_settings.dart';
import '../core/android_core.dart';
import '../core/core_api.dart';
import '../core/core_controller.dart';
import '../core/models.dart';
import '../l10n/app_localizations.dart';
import '../mobile/mobile_strings.dart';
import '../mobile/mobile_theme.dart';
import 'about_page.dart';
import 'announcement_panel.dart';
import 'accounts_page.dart';
import 'app_tour_anchor.dart';
import 'focus_ring.dart';
import 'format.dart';
import 'logs_page.dart';
import 'mobile_shell.dart';
import 'overview_page.dart';
import 'pro_page.dart';
import 'port_dialog.dart';
import 'servers_page.dart';
import 'settings_page.dart';
import 'welcome_page.dart';
import 'widgets.dart';

ThemeData _theme(
  Brightness brightness,
  AppThemeStyle style,
  AppDesignTheme designTheme,
  Locale locale,
) {
  final dark = brightness == Brightness.dark;
  // Bundled Inter for English, Vazirmatn for Persian and Arabic, and the
  // platform's typography for the remaining languages.
  final font = languageFont(locale.languageCode);
  final theme = !dark
      ? buildCrispLightTheme(font, designTheme: designTheme)
      : style == AppThemeStyle.dark
      ? buildClassicDarkTheme(font, designTheme: designTheme)
      : buildAuroraTheme(font, designTheme: designTheme);
  final scheme = theme.colorScheme;
  final isOriginal = designTheme == AppDesignTheme.original;
  final navBg = !dark
      ? (isOriginal
            ? const Color(0xFFEDF2F8)
            : PersianColors.sunlit.stoneSurface)
      : style == AppThemeStyle.dark
      ? (isOriginal
            ? OriginalIceDragonPalette.classicBgMid
            : ClassicDarkPalette.bgMid)
      : (isOriginal ? OriginalIceDragonPalette.bgMid : DarkGlassPalette.bgMid);
  return theme.copyWith(
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: navBg,
      // NavigationRail replaces DefaultTextStyle, so retain the resolved
      // platform font instead of letting a null family choose a fallback.
      selectedLabelTextStyle: theme.textTheme.labelLarge!.copyWith(
        fontSize: 15.5,
        fontWeight: FontWeight.w700,
        color: scheme.onSurface,
      ),
      unselectedLabelTextStyle: theme.textTheme.labelLarge!.copyWith(
        fontSize: 15.5,
        fontWeight: FontWeight.w600,
        color: scheme.onSurfaceVariant,
      ),
      selectedIconTheme: IconThemeData(
        size: 24,
        color: scheme.onSecondaryContainer,
      ),
      unselectedIconTheme: IconThemeData(
        size: 24,
        color: scheme.onSurfaceVariant,
      ),
    ),
  );
}

class VpnApp extends StatelessWidget {
  const VpnApp({
    super.key,
    required this.core,
    required this.settings,
    this.navigatorKey,
    this.initialImportText,
  });

  final CoreController core;
  final AppSettings settings;
  final GlobalKey<NavigatorState>? navigatorKey;
  final String? initialImportText;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: settings,
    builder: (context, _) => MaterialApp(
      navigatorKey: navigatorKey,
      onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
      debugShowCheckedModeBanner: false,
      locale: settings.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localeListResolutionCallback: (locales, _) =>
          AppSettings.localeOf(AppSettings.languageForList(locales)),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      // The theme depends on the resolved language for its font.
      builder: (context, child) {
        final locale = Localizations.localeOf(context);
        final dark = switch (settings.themeMode) {
          ThemeMode.dark => true,
          ThemeMode.light => false,
          ThemeMode.system =>
            MediaQuery.platformBrightnessOf(context) == Brightness.dark,
        };
        final effectiveTheme = _theme(
          dark ? Brightness.dark : Brightness.light,
          settings.themeStyle,
          settings.designTheme,
          locale,
        );
        return Theme(
          data: effectiveTheme,
          // A clear ring around what a remote or the keyboard chose.
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
                .copyWith(
                  systemNavigationBarColor: effectiveTheme.scaffoldBackgroundColor,
                  systemNavigationBarDividerColor: Colors.transparent,
                  systemNavigationBarIconBrightness:
                      dark ? Brightness.light : Brightness.dark,
                  systemNavigationBarContrastEnforced: false,
                ),
            child: ColoredBox(
              color: effectiveTheme.scaffoldBackgroundColor,
              child: FocusRing(
                atStart: Platform.isAndroid && AndroidCore.isTv,
                child: child!,
              ),
            ),
          ),
        );
      },
      home: Shell(
        core: core,
        settings: settings,
        initialImportText: initialImportText,
      ),
    ),
  );
}

class Shell extends StatefulWidget {
  const Shell({
    super.key,
    required this.core,
    required this.settings,
    this.initialImportText,
  });

  final CoreController core;
  final AppSettings settings;
  final String? initialImportText;

  @override
  State<Shell> createState() => _ShellState();
}

enum _Page { overview, servers, accounts, settings, logs, about }

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  _Page _page = _Page.overview;

  /// The settings section the home page opened (Connection), until another
  /// page is chosen.
  SettingsSection? _settingsOpening;
  bool _tutorialScheduled = false;
  String? _queuedImportText;
  bool _importingExternal = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AndroidCore.homeRequests.addListener(_openHome);
    AndroidCore.importConfigRequests.addListener(_onAndroidImportIntent);
    AppTourController.attachHost();
    AppTourController.replayRequests.addListener(_replayTourFromHome);
    _queuedImportText = widget.initialImportText;
    widget.core.addListener(_tryProcessQueuedImport);
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryProcessQueuedImport());
  }

  void _onAndroidImportIntent() {
    final txt = AndroidCore.importConfigRequests.value;
    if (txt == null || txt.isEmpty) return;
    AndroidCore.importConfigRequests.value = null;
    _queuedImportText = txt;
    _tryProcessQueuedImport();
  }

  Future<void> _tryProcessQueuedImport() async {
    if (!mounted || _importingExternal) return;
    final raw = _queuedImportText;
    if (raw == null || raw.isEmpty || widget.core.status == null) return;
    _queuedImportText = null;
    _importingExternal = true;
    try {
      final added = await widget.core.importProfiles(raw);
      if (!mounted) return;
      final isFa = Localizations.localeOf(context).languageCode == 'fa';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isFa
                ? '$added سرور / فایل کانفیگ با موفقیت اضافه شد'
                : 'Imported $added profile(s)',
          ),
        ),
      );
      setState(() => _page = _Page.servers);
    } on Exception catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
    } finally {
      _importingExternal = false;
    }
  }

  void _replayTourFromHome() {
    if (!mounted) return;
    _openHome();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.core.status == null) return;
      showInteractiveAppTour(
        context,
        core: widget.core,
        settings: widget.settings,
      );
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(() async {
        try {
          await widget.settings.reload();
        } catch (_) {}
        if (defaultTargetPlatform != TargetPlatform.android) return;
        try {
          final isDns = await AndroidCore.isDnsOnly();
          if (isDns && (!widget.settings.homeDnsEnabled || widget.settings.homeConnectionMode != 'dns')) {
            widget.settings.update(homeConnectionMode: 'dns', homeDnsEnabled: true);
          } else if (!isDns && widget.settings.homeConnectionMode == 'dns' && widget.settings.homeDnsEnabled) {
            widget.settings.update(homeDnsEnabled: false);
          }
        } catch (_) {}
      }());
    }
  }

  void _openHome() {
    Navigator.of(context).popUntil((route) => route.isFirst);
    setState(() {
      _page = _Page.overview;
      _settingsOpening = null;
    });
  }

  @override
  void dispose() {
    widget.core.removeListener(_tryProcessQueuedImport);
    AndroidCore.importConfigRequests.removeListener(_onAndroidImportIntent);
    AppTourController.replayRequests.removeListener(_replayTourFromHome);
    AppTourController.detachHost();
    WidgetsBinding.instance.removeObserver(this);
    AndroidCore.homeRequests.removeListener(_openHome);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.core,
    builder: (context, _) {
      final l = AppLocalizations.of(context);
      final core = widget.core;
      final status = core.status;
      final needsAttention = (core.accounts?.accounts ?? const [])
          .where((a) => a.enabled && a.needsSignIn)
          .length;
      if (widget.settings.firstRun && status != null) {
        return WelcomePage(core: core, settings: widget.settings);
      }
      if (!widget.settings.firstRun &&
          widget.settings.showTutorialOnStart &&
          status != null &&
          !_tutorialScheduled) {
        _tutorialScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !widget.settings.showTutorialOnStart) return;
          showInteractiveAppTour(
            context,
            core: core,
            settings: widget.settings,
          );
        });
      }
      final pages = [
        _Page.overview,
        _Page.servers,
        _Page.accounts,
        _Page.settings,
        _Page.logs,
        _Page.about,
      ];
      final page = pages.contains(_page) ? _page : _Page.overview;
      Widget accountsIcon(IconData icon) => Badge(
        isLabelVisible: needsAttention > 0,
        label: Text('$needsAttention'),
        child: Icon(icon),
      );
      // Each page's icons and name, for the side menu and the bottom bar.
      final items = [
        for (final page in pages)
          switch (page) {
            _Page.overview => (
              const Icon(Icons.dashboard_outlined),
              const Icon(Icons.dashboard_rounded),
              l.navOverview,
            ),
            _Page.servers => (
              const Icon(Icons.public_outlined),
              const Icon(Icons.public_rounded),
              l.navServers,
            ),
            _Page.accounts => (
              accountsIcon(Icons.people_outline_rounded),
              accountsIcon(Icons.people_rounded),
              l.navAccounts,
            ),
            _Page.settings => (
              const Icon(Icons.settings_outlined),
              const Icon(Icons.settings_rounded),
              l.navSettings,
            ),
            _Page.logs => (
              const Icon(Icons.receipt_long_outlined),
              const Icon(Icons.receipt_long_rounded),
              l.navLogs,
            ),
            _Page.about => (
              const Icon(Icons.info_outline_rounded),
              const Icon(Icons.info_rounded),
              l.navAbout,
            ),
          },
      ];
      final content = Column(
        children: [
          if (core.unavailable != null && status != null) const _LostBanner(),
          Expanded(
            child: status == null
                ? _NoCore(core: core)
                : switch (page) {
                    // Its cards open the pages beside it.
                    _Page.overview => OverviewPage(
                      core: core,
                      settings: widget.settings,
                      onOpenServers: () =>
                          setState(() => _page = _Page.servers),
                      onOpenAccounts: () =>
                          setState(() => _page = _Page.accounts),
                      onOpenConnection: () => setState(() {
                        _page = _Page.settings;
                        _settingsOpening = SettingsSection.connection;
                      }),
                      onOpenUpstreamProxy: () => setState(() {
                        _page = _Page.settings;
                        _settingsOpening = SettingsSection.upstreamProxy;
                      }),
                      onOpenDns: () => setState(() {
                        _page = _Page.settings;
                        _settingsOpening = SettingsSection.dns;
                      }),
                      onOpenPro: () => Navigator.of(context).push(
                        PageRouteBuilder<void>(
                          pageBuilder: (context, _, _) => Scaffold(
                            appBar: AppBar(
                              title: Text(MobileStrings.of(context).proTitle),
                            ),
                            body: SafeArea(
                              top: false,
                              child: ProPage(settings: widget.settings, core: widget.core),
                            ),
                          ),
                          transitionsBuilder: (_, animation, _, child) =>
                              FadeTransition(
                                opacity: CurvedAnimation(
                                  parent: animation,
                                  curve: Curves.easeOutCubic,
                                ),
                                child: SlideTransition(
                                  position: Tween(
                                    begin: const Offset(0, 0.025),
                                    end: Offset.zero,
                                  ).animate(
                                    CurvedAnimation(
                                      parent: animation,
                                      curve: Curves.easeOutCubic,
                                    ),
                                  ),
                                  child: child,
                                ),
                              ),
                        ),
                      ),
                      onOpenExtension: () => setState(() {
                        _page = _Page.settings;
                        _settingsOpening = SettingsSection.extension;
                      }),
                      onOpenSettings: () => setState(() {
                        _page = _Page.settings;
                        _settingsOpening = null;
                      }),
                      onOpenLogs: () => setState(() => _page = _Page.logs),
                      onOpenAbout: () => setState(() => _page = _Page.about),
                    ),
                    _Page.servers => ServersPage(
                      core: core,
                      settings: widget.settings,
                    ),
                    _Page.accounts => AccountsPage(
                      core: core,
                      settings: widget.settings,
                    ),
                    _Page.settings => SettingsPage(
                      key: ValueKey(_settingsOpening),
                      core: core,
                      settings: widget.settings,
                      opening: _settingsOpening,
                      onOpenAccounts: () =>
                          setState(() => _page = _Page.accounts),
                      onOpenLogs: () => setState(() => _page = _Page.logs),
                      onOpenAbout: () => setState(() => _page = _Page.about),
                    ),
                    _Page.logs => LogsPage(
                      core: core,
                      settings: widget.settings,
                    ),
                    _Page.about => AboutPage(
                      core: core,
                      settings: widget.settings,
                    ),
                  },
          ),
        ],
      );
      void select(int i) => setState(() {
        _page = pages[i];
        _settingsOpening = null;
      });
      // Android (a phone, or a tablet in either orientation) and a narrow
      // window: the phone layout, Home and Settings. The computer layout
      // offers computer-only choices, such as Windows' system proxy.
      if (Platform.isAndroid || MediaQuery.sizeOf(context).width < 640) {
        return MobileShell(
          core: core,
          settings: widget.settings,
          banner: core.unavailable != null && status != null
              ? const _LostBanner()
              : null,
          noCore: status == null ? _NoCore(core: core) : null,
        );
      }
      final showBottomScrolls = page == _Page.overview && status != null;
      return Scaffold(
        body: AnnouncementOverlay(
          settings: widget.settings,
          onOpenUpdates: () => setState(() => _page = _Page.about),
          child: Column(
            children: [
              if (page != _Page.overview)
                Builder(
                  builder: (context) {
                    final p = PersianColors.of(context);
                    AchaemenidSymbol symbolFor(_Page pg) => switch (pg) {
                      _Page.servers => AchaemenidSymbol.derafsh,
                      _Page.accounts => AchaemenidSymbol.shirdal,
                      _Page.settings => AchaemenidSymbol.lotusRosette,
                      _Page.logs => AchaemenidSymbol.cuneiform,
                      _Page.about => AchaemenidSymbol.faravahar,
                      _ => AchaemenidSymbol.simurgh,
                    };
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: p.stoneSurface,
                            border: Border(
                              bottom: BorderSide(color: p.stoneBorder),
                            ),
                          ),
                          child: Row(
                            children: [
                              OutlinedButton.icon(
                                onPressed: () => setState(() {
                                  _page = _Page.overview;
                                  _settingsOpening = null;
                                }),
                                icon: const Icon(
                                  Icons.arrow_back_rounded,
                                  size: 17,
                                ),
                                label: Text(l.navOverview),
                              ),
                              const SizedBox(width: 12),
                              if (p.isAchaemenid) ...[
                                AchaemenidSymbolBadge(
                                  symbol: symbolFor(page),
                                  size: 28,
                                  color: p.goldAccent,
                                  backgroundColor: p.goldAccent.withValues(
                                    alpha: 0.12,
                                  ),
                                  borderColor: p.stoneBorder,
                                ),
                                const SizedBox(width: 8),
                              ],
                              Expanded(
                                child: Text(
                                  items[pages.indexOf(page)].$3,
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                              ),
                              for (final target in [
                                _Page.accounts,
                                _Page.logs,
                                _Page.settings,
                                _Page.about,
                              ])
                                Padding(
                                  padding: const EdgeInsets.only(left: 6),
                                  child: IconButton(
                                    tooltip: items[pages.indexOf(target)].$3,
                                    isSelected: page == target,
                                    onPressed: () =>
                                        select(pages.indexOf(target)),
                                    icon: p.isAchaemenid
                                        ? AchaemenidSymbolIcon(
                                            symbol: symbolFor(target),
                                            size: 19,
                                            color: page == target
                                                ? p.goldAccent
                                                : p.textMuted,
                                            accentColor: p.bronzeAccent,
                                          )
                                        : (page == target
                                              ? items[pages.indexOf(target)].$2
                                              : items[pages.indexOf(target)]
                                                    .$1),
                                  ),
                                ),
                              const SizedBox(width: 8),
                              _TrafficPanel(traffic: status?.traffic),
                            ],
                          ),
                        ),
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
                      ],
                    );
                  },
                ),
              Expanded(
                child: page == _Page.overview || status == null
                    ? content
                    : AchaemenidBackdrop(
                        enabled:
                            widget.settings.designTheme ==
                            AppDesignTheme.achaemenid,
                        watermark: switch (page) {
                          _Page.servers => AchaemenidSymbol.derafsh,
                          _Page.accounts => AchaemenidSymbol.shirdal,
                          _Page.settings => AchaemenidSymbol.arash,
                          _Page.logs => AchaemenidSymbol.cuneiform,
                          _Page.about => AchaemenidSymbol.faravahar,
                          _ => AchaemenidSymbol.simurgh,
                        },
                        secondaryWatermark: switch (page) {
                          _Page.settings => AchaemenidSymbol.zahhak,
                          _Page.servers => AchaemenidSymbol.simurgh,
                          _ => AchaemenidSymbol.lotusRosette,
                        },
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1000),
                            child: content,
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: showBottomScrolls
            ? ListenableBuilder(
                listenable: widget.settings,
                builder: (context, _) => Container(
                  color: PersianColors.of(context).stoneSurface,
                  child: Center(
                    heightFactor: 1.0,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 740),
                      child: ParchmentScrollNav(
                        selected: StagingOrchestrator.selectedScrollTab(
                          widget.settings,
                        ),
                        activeTab: StagingOrchestrator.activeConnectedScroll(
                          core.status,
                          widget.settings,
                        ),
                        vpnLabel: 'VPN',
                        dnsLabel: 'DNS',
                        proxyLabel: 'Proxy',
                        onSelect: (tab) => widget.settings.update(
                          homeConnectionMode: switch (tab) {
                            PersianScrollTab.vpn => 'vpn',
                            PersianScrollTab.dns => 'dns',
                            PersianScrollTab.proxy => 'proxy',
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              )
            : null,
      );
    },
  );
}

/// Compact live and total traffic summary chip.
class _TrafficPanel extends StatelessWidget {
  const _TrafficPanel({required this.traffic});

  final Traffic? traffic;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final t = traffic;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 112,
          child: _TrafficCard(
            title: l.liveTraffic,
            up: formatRate(t?.upRate ?? 0),
            down: formatRate(t?.downRate ?? 0),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 112,
          child: _TrafficCard(
            title: l.totalTraffic,
            up: formatBytes(t?.up ?? 0),
            down: formatBytes(t?.down ?? 0),
          ),
        ),
      ],
    );
  }
}

class _TrafficCard extends StatelessWidget {
  const _TrafficCard({
    required this.title,
    required this.up,
    required this.down,
  });

  final String title;
  final String up;
  final String down;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final value = theme.textTheme.bodySmall?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    Widget line(IconData icon, Color color, String text) => Row(
      children: [
        Icon(icon, size: 14, color: color),
        const Spacer(),
        Text(text, style: value),
      ],
    );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.labelMedium),
          const SizedBox(height: 4),
          line(Icons.arrow_upward_rounded, StatusColors.good, up),
          line(Icons.arrow_downward_rounded, theme.colorScheme.primary, down),
        ],
      ),
    );
  }
}

class _LostBanner extends StatelessWidget {
  const _LostBanner();

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: StatusColors.bad.withValues(alpha: 0.14),
    padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 10),
    child: Row(
      children: [
        const Icon(Icons.link_off_rounded, size: 18, color: StatusColors.bad),
        const SizedBox(width: 10),
        Expanded(child: Text(AppLocalizations.of(context).coreLost)),
      ],
    ),
  );
}

class _NoCore extends StatelessWidget {
  const _NoCore({required this.core});

  final CoreController core;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final problem = core.unavailable;
    final portTaken =
        problem != null &&
        (problem.problem == CoreProblem.portInUse ||
            problem.problem == CoreProblem.refused);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (problem == null || problem.problem == CoreProblem.starting) ...[
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(l.startingCore, style: theme.textTheme.titleMedium),
            ] else ...[
              Icon(
                Icons.power_off_rounded,
                size: 48,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 16),
              Text(l.cantReachCore, style: theme.textTheme.titleLarge),
              const SizedBox(height: 8),
              Text(
                describeProblem(l, problem),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 12,
                alignment: WrapAlignment.center,
                children: [
                  if (portTaken && core.moveStoppedCore != null)
                    FilledButton.icon(
                      onPressed: () async {
                        final port = await showPortDialog(
                          context,
                          taken: problem.detail,
                        );
                        if (port != null && context.mounted) {
                          await runShowingErrors(
                            context,
                            () => core.setAppPort(port),
                          );
                        }
                      },
                      icon: const Icon(Icons.settings_ethernet_rounded),
                      label: Text(l.changePort),
                    ),
                  FilledButton.tonalIcon(
                    onPressed: core.retry,
                    icon: const Icon(Icons.refresh_rounded),
                    label: Text(l.retry),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
