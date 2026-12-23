import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_settings.dart';
import '../core/android_core.dart';
import '../core/core_api.dart';
import '../core/core_controller.dart';
import '../core/models.dart';
import '../l10n/app_localizations.dart';
import '../mobile/location_ping_cache.dart';
import '../mobile/mobile_strings.dart';
import 'browser_signin.dart';
import 'format.dart';
import 'multi_engine_sections.dart';
import 'persian_theme_widgets.dart';
import 'pro_page.dart';
import 'qr_code.dart';
import 'widgets.dart';
import 'windscribe_panel.dart';

enum _ServerSectionTab { all, mozilla, windscribe, warp, v2ray }

/// Unified Multi-Section Server Selector:
/// - All: combines Mozilla + Cloudflare WARP + V2Ray/OpenVPN/WireGuard/SSH with unified ping comparison
/// - Mozilla: native Mozilla exit locations + Favorites + Recommended/Fastest
/// - WARP: 1-tap Free Cloudflare WARP / WARP+ account generator & endpoint probe
/// - V2Ray & VPNs: Subscriptions manager (filter, refresh, delete) & multi-protocol nodes with flags
class ServersPage extends StatefulWidget {
  const ServersPage({super.key, required this.core, required this.settings});

  final CoreController core;
  final AppSettings settings;

  @override
  State<ServersPage> createState() => _ServersPageState();
}

const _pingStale = Duration(minutes: 10);

class _ServersPageState extends State<ServersPage> {
  _ServerSectionTab _tab = _ServerSectionTab.all;
  List<Location>? _locations;
  ProfileList? _profileList;
  DateTime? _pingedAt;
  String _country = '';
  String _subFilter = ''; // '' = all, 'manual' = unsubscribed, else subscription ID
  bool _testing = false;
  bool _findingFastest = false;
  bool _busyAction = false;
  String _query = '';
  final _search = TextEditingController();
  final _warpLicCtrl = TextEditingController();

  /// Chosen server transition ID while switching.
  String? _busy;
  String? _summary;

  CoreController get _core => widget.core;

  bool get _noAccounts => _core.status?.totalAccounts == 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    _warpLicCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final list = await _core.call((api) => api.locations());
      LocationPingCache.recordAll(list.locations);
      final config = await _core.settings();
      ProfileList? profs;
      try {
        profs = await _core.listProfiles();
      } on Exception {
        profs = null;
      }
      if (!mounted) return;
      setState(() {
        _locations = list.locations;
        _pingedAt = list.pingedAt;
        if (profs != null) _profileList = profs;
        if (config['proxy'] case {'country': final String country}) {
          _country = country;
        }
      });
      final at = _pingedAt;
      if (!_noAccounts &&
          (at == null || DateTime.now().difference(at) > _pingStale)) {
        unawaited(_test());
      }
    } on CoreApiException catch (e) {
      if (mounted) showError(context, e.message);
    } on CoreUnavailable {
      // Shell handles offline banner.
    }
  }

  Future<void> _refreshProfilesOnly() async {
    try {
      final profs = await _core.listProfiles();
      if (mounted) setState(() => _profileList = profs);
    } on Exception {
      // Ignore transient offline state.
    }
  }

  Future<void> _chooseMozilla(String country) async {
    if (_busy != null) return;
    widget.settings.update(
      homeConnectionMode: 'vpn',
      stagedVpnEngine: 'mozilla',
      stagedMozillaCountry: country,
    );
    if (!mounted) return;
    setState(() => _country = country);
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            isFa
                ? 'انتخاب شد — برای اتصال دکمه خاموش/روشن صفحه اصلی را بزنید.'
                : 'Location staged — press the Power button on Home to connect.',
          ),
        ),
      );
  }

  Future<void> _activateProfile(VpnProfile p) async {
    if (_busy != null) return;
    widget.settings.update(
      homeConnectionMode: 'vpn',
      stagedVpnEngine: 'profiles',
      stagedProfileId: p.id,
      stagedProfileName: p.name,
      stagedProfileProtocol: p.protocol,
      stagedProfileCountryCode: p.countryCode,
      stagedProfileLatencyMs: p.latencyMs,
    );
    if (!mounted) return;
    setState(() {});
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            isFa
                ? '«${p.name}» انتخاب شد — برای اتصال دکمه اصلی را بزنید.'
                : 'Staged "${p.name}" — press Power on Home to connect.',
          ),
        ),
      );
  }

  List<String>? _targetProfileIdsForTab(List<VpnProfile> all) {
    return switch (_tab) {
      _ServerSectionTab.mozilla => null,
      _ServerSectionTab.all => const <String>[],
      _ServerSectionTab.windscribe => [
        for (final p in all)
          if (_isWindscribe(p)) p.id,
      ],
      _ServerSectionTab.warp => [
        for (final p in all)
          if (_isWarpFamily(p) && !_isWindscribe(p)) p.id,
      ],
      _ServerSectionTab.v2ray => [
        for (final p in all)
          if (!_isWarpFamily(p) && !_isWindscribe(p)) p.id,
      ],
    };
  }

  bool _matchesTabProfile(VpnProfile p) {
    return switch (_tab) {
      _ServerSectionTab.all => true,
      _ServerSectionTab.mozilla => false,
      _ServerSectionTab.windscribe => _isWindscribe(p),
      _ServerSectionTab.warp => _isWarpFamily(p) && !_isWindscribe(p),
      _ServerSectionTab.v2ray => !_isWarpFamily(p) && !_isWindscribe(p),
    };
  }

  Future<void> _connectFastestProfile(VpnProfile chosen) async {
    widget.settings.update(
      homeConnectionMode: 'vpn',
      homeDnsEnabled: false,
      stagedVpnEngine: 'profiles',
      stagedProfileId: chosen.id,
      stagedProfileName: chosen.name,
      stagedProfileProtocol: chosen.protocol,
      stagedProfileCountryCode: chosen.countryCode,
      stagedProfileLatencyMs: chosen.latencyMs,
    );
    if (Platform.isAndroid) {
      if (await AndroidCore.isDnsOnly()) {
        await AndroidCore.setDnsOn(false);
      }
      await AndroidCore.setMode('vpn');
    }
    final wasOn = _core.status?.proxyOn ?? false;
    await _core.activateProfile(chosen.id, engineMode: 'profiles');
    if (wasOn) {
      await _core.restartProxy();
    } else {
      await _core.setOn(true, browserProxy: false);
    }
    await _core.refresh();
  }

  Future<void> _connectFastestMozilla(Location chosen) async {
    widget.settings.update(
      homeConnectionMode: 'vpn',
      homeDnsEnabled: false,
      stagedVpnEngine: 'mozilla',
      stagedMozillaCountry: chosen.code,
    );
    if (Platform.isAndroid) {
      if (await AndroidCore.isDnsOnly()) {
        await AndroidCore.setDnsOn(false);
      }
      await AndroidCore.setMode('vpn');
    }
    final wasOn = _core.status?.proxyOn ?? false;
    final currentEngine = _core.status?.engineMode ?? 'mozilla';
    if (currentEngine != 'mozilla') {
      await _core.activateProfile('', engineMode: 'mozilla');
    }
    await _core.setLocation(chosen.code == 'REC' ? '' : chosen.code);
    if (wasOn) {
      await _core.restartProxy();
    } else {
      await _core.setOn(true, browserProxy: false);
    }
    await _core.refresh();
  }

  Future<void> _test() async {
    final l = AppLocalizations.of(context);
    final codes = [
      for (final loc in _locations ?? const <Location>[]) loc.code,
    ];
    final includeMozilla =
        !_noAccounts &&
        codes.isNotEmpty &&
        (_tab == _ServerSectionTab.all || _tab == _ServerSectionTab.mozilla);
    final targetIds = _targetProfileIdsForTab(
      _profileList?.profiles ?? const <VpnProfile>[],
    );
    final hasTargetProfiles =
        targetIds != null &&
        (_tab != _ServerSectionTab.all
            ? targetIds.isNotEmpty
            : (_profileList?.profiles ?? const []).isNotEmpty);

    setState(() {
      _testing = true;
      _summary = null;
    });
    try {
      await Future.wait([
        if (includeMozilla)
          _core.call((api) => api.pingLocations(codes)).then((result) {
            LocationPingCache.recordAll(result.locations);
            final tested = {for (final loc in result.locations) loc.code: loc};
            if (!mounted) return;
            setState(() {
              _locations = [
                for (final loc in _locations ?? const <Location>[])
                  tested[loc.code] ?? loc,
              ];
              _pingedAt = result.pingedAt ?? DateTime.now();
              final answered = result.locations.where((loc) => loc.answered).length;
              _summary = l.delaySummary(answered, result.locations.length);
            });
          }),
        if (hasTargetProfiles)
          _core
              .pingProfiles(autoSelect: false, ids: targetIds)
              .then((_) => _refreshProfilesOnly()),
      ]);
    } on CoreApiException {
      if (mounted) showError(context, l.delayTestFailed);
    } on CoreUnavailable catch (e) {
      if (mounted) showError(context, describeProblem(l, e));
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _connectBestFastest() async {
    if (_testing || _findingFastest || _busy != null) return;
    final l = AppLocalizations.of(context);
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final includeMozilla =
        !_noAccounts &&
        (_tab == _ServerSectionTab.all || _tab == _ServerSectionTab.mozilla) &&
        (_locations != null && _locations!.isNotEmpty);
    final targetIds = _targetProfileIdsForTab(
      _profileList?.profiles ?? const <VpnProfile>[],
    );
    final hasTargetProfiles =
        targetIds != null &&
        (_tab != _ServerSectionTab.all
            ? targetIds.isNotEmpty
            : (_profileList?.profiles ?? const []).isNotEmpty);

    setState(() {
      _findingFastest = true;
      _testing = true;
      _summary = null;
    });
    try {
      Location? bestMoz;
      VpnProfile? bestProf;
      await Future.wait([
        if (includeMozilla)
          () async {
            final codes = [
              for (final loc in _locations!)
                if (!isRecommendedPlace(loc.code)) loc.code,
            ];
            final result = await _core.call((api) => api.pingLocations(codes));
            LocationPingCache.recordAll(result.locations);
            final tested = {for (final loc in result.locations) loc.code: loc};
            final updated = [
              for (final loc in _locations ?? const <Location>[])
                tested[loc.code] ?? loc,
            ];
            final answered = [
              for (final loc in result.locations)
                if (!isRecommendedPlace(loc.code) && loc.answered) loc,
            ]..sort((a, b) => a.pingMs.compareTo(b.pingMs));
            if (answered.isNotEmpty) bestMoz = answered.first;
            if (mounted) {
              setState(() {
                _locations = updated;
                _pingedAt = result.pingedAt ?? DateTime.now();
                _summary = l.delaySummary(answered.length, result.locations.length);
              });
            }
          }(),
        if (hasTargetProfiles)
          () async {
            await _core.pingProfiles(autoSelect: false, ids: targetIds);
            final profs = await _core.listProfiles();
            if (mounted) setState(() => _profileList = profs);
            final alive = profs.profiles
                .where((p) => p.latencyMs > 0 && _matchesTabProfile(p))
                .toList()
              ..sort((a, b) => a.latencyMs.compareTo(b.latencyMs));
            if (alive.isNotEmpty) bestProf = alive.first;
          }(),
      ]);

      if (!mounted) return;
      final chosenProf = bestProf;
      final chosenMoz = bestMoz;
      final pickProf = chosenProf != null &&
          (_tab != _ServerSectionTab.all ||
              chosenMoz == null ||
              chosenProf.latencyMs <= chosenMoz.pingMs);

      if (pickProf) {
        await _connectFastestProfile(chosenProf);
        if (mounted) {
          setState(() {});
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isFa
                    ? 'سریع‌ترین سرور متصل شد: ${chosenProf.name} (${chosenProf.latencyMs}ms)'
                    : 'Connected to fastest server: ${chosenProf.name} (${chosenProf.latencyMs}ms)',
              ),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      } else if (chosenMoz != null) {
        await _connectFastestMozilla(chosenMoz);
        if (mounted) {
          setState(() => _country = chosenMoz.code);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isFa
                    ? 'سریع‌ترین سرور متصل شد: ${locationName(l, chosenMoz.code, chosenMoz.name)} (${chosenMoz.pingMs}ms)'
                    : 'Connected to fastest location: ${locationName(l, chosenMoz.code, chosenMoz.name)} (${chosenMoz.pingMs}ms)',
              ),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isFa
                  ? 'هیچ سروری در این بخش به تست پینگ پاسخ نداد.'
                  : 'No reachable servers answered in this section.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } on CoreApiException catch (e) {
      if (mounted) showError(context, e.message);
    } on CoreUnavailable catch (e) {
      if (mounted) showError(context, describeProblem(l, e));
    } finally {
      if (mounted) {
        setState(() {
          _testing = false;
          _findingFastest = false;
        });
      }
    }
  }

  List<Location> _filteredMozilla(AppLocalizations l) {
    final q = _query.trim().toLowerCase();
    final list = [
      for (final loc in _locations ?? const <Location>[])
        if (!isRecommendedPlace(loc.code) &&
            (q.isEmpty ||
                loc.code.toLowerCase().contains(q) ||
                loc.name.toLowerCase().contains(q) ||
                loc.city.toLowerCase().contains(q) ||
                locationName(l, loc.code, loc.name).toLowerCase().contains(q)))
          loc,
    ];
    list.sort((a, b) {
      final da = a.answered ? a.pingMs : 1 << 30;
      final db = b.answered ? b.pingMs : 1 << 30;
      if (da != db) return da.compareTo(db);
      return nameSortKey(
        l.localeName,
        locationName(l, a.code, a.name),
      ).compareTo(nameSortKey(l.localeName, locationName(l, b.code, b.name)));
    });
    return list;
  }

  static bool _isWarpFamily(VpnProfile p) {
    final proto = p.protocol.toLowerCase();
    return proto == 'warp' || proto == 'masque';
  }

  static bool _isWindscribe(VpnProfile p) =>
      p.source.toLowerCase() == 'windscribe';

  List<VpnProfile> _filteredProfiles({bool? warpOnly, bool? windscribeOnly}) {
    final q = _query.trim().toLowerCase();
    final all = _profileList?.profiles ?? const <VpnProfile>[];
    final out = <VpnProfile>[];
    for (final p in all) {
      final isWarp = _isWarpFamily(p);
      final isWs = _isWindscribe(p);
      if (warpOnly == true && !isWarp) continue;
      if (warpOnly == false && isWarp) continue;
      if (windscribeOnly == true && !isWs) continue;
      if (windscribeOnly == false && isWs) continue;
      if (_tab == _ServerSectionTab.v2ray) {
        if (_subFilter == 'manual' && p.source.isNotEmpty) continue;
        if (_subFilter.isNotEmpty && _subFilter != 'manual' && p.source != _subFilter) {
          continue;
        }
      }
      if (q.isNotEmpty) {
        final hay = '${p.name} ${p.protocol} ${p.server} ${p.countryCode} ${p.countryName}'.toLowerCase();
        if (!hay.contains(q)) continue;
      }
      out.add(p);
    }
    out.sort((a, b) {
      final la = a.latencyMs > 0 ? a.latencyMs : 1 << 30;
      final lb = b.latencyMs > 0 ? b.latencyMs : 1 << 30;
      if (la != lb) return la.compareTo(lb);
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final ms = MobileStrings.of(context);
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);

    final stagedEngine = widget.settings.stagedVpnEngine;
    final activeEngine = stagedEngine.isNotEmpty
        ? stagedEngine
        : (_profileList?.engineMode ?? _core.status?.engineMode ?? 'mozilla');
    final activeProfId = widget.settings.stagedProfileId.isNotEmpty
        ? widget.settings.stagedProfileId
        : (_profileList?.activeProfileId ??
              _core.status?.activeProfile?.id ??
              '');
    final rawMoz = widget.settings.stagedVpnEngine == 'mozilla'
        ? widget.settings.stagedMozillaCountry
        : (widget.settings.stagedMozillaCountry.isNotEmpty
              ? widget.settings.stagedMozillaCountry
              : _country);
    final chosenMoz = rawMoz == 'REC' ? '' : rawMoz.toLowerCase();
    final isMozActive = activeEngine == 'mozilla';

    final countries = _filteredMozilla(l);
    final favorites = [
      for (final loc in countries)
        if (widget.settings.isFavoriteCountry(loc.code)) loc,
    ];
    final recommended = (_locations ?? const <Location>[])
        .where((loc) => isRecommendedPlace(loc.code))
        .firstOrNull;
    final delayLine =
        _summary ??
        (_pingedAt == null ? null : l.testedAgo(formatAgo(l, _pingedAt!)));

    final allCustomProfiles = _filteredProfiles();
    final windscribeProfiles = _filteredProfiles(windscribeOnly: true);
    final warpProfiles = _filteredProfiles(warpOnly: true, windscribeOnly: false);
    final v2rayProfiles = _filteredProfiles(warpOnly: false, windscribeOnly: false);
    final subs = _profileList?.subscriptions ?? const <ProfileSubscription>[];

    Widget buildProfileRow(VpnProfile p) {
      final selected = activeEngine == 'profiles' && activeProfId == p.id;
      final subName = p.source.isEmpty
          ? null
          : subs.where((s) => s.id == p.source).firstOrNull?.name;
      return _ChoiceRow(
        leading: ProfileFlagBadge(
          countryCode: p.countryCode,
          name: p.name,
          protocol: p.protocol,
          width: 36,
        ),
        title: p.name,
        subtitle:
            '${p.protocol.toUpperCase()} · ${ltr('${p.server}:${p.port}')}'
            '${p.reality ? " · Reality" : p.tls ? " · TLS" : ""}'
            '${subName != null ? " · $subName" : ""}',
        delay: p.latencyMs > 0
            ? _CustomDelayPill(ms: p.latencyMs)
            : (p.latencyMs < 0 ? const _CustomDelayPill(ms: -1) : null),
        selected: selected,
        busy: _busy == 'prof:${p.id}',
        trailingActions: [
          if (p.rawUri.isNotEmpty) ...[
            IconButton(
              tooltip: isFa ? 'نمایش QR' : 'QR Code',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.qr_code_2_rounded, size: 18),
              onPressed: () => showQrShareDialog(
                context,
                title: p.name,
                payload: p.rawUri,
                subtitle: '${p.protocol.toUpperCase()} · ${ltr('${p.server}:${p.port}')}',
              ),
            ),
            IconButton(
              tooltip: isFa ? 'کپی لینک' : 'Copy URI',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.copy_rounded, size: 18),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: p.rawUri));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(l.saved)),
                );
              },
            ),
          ],
          IconButton(
            tooltip: isFa ? 'حذف' : 'Delete',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.delete_outline_rounded, size: 18),
            onPressed: () async {
              final ok = await runShowingErrors(
                context,
                () => _core.deleteProfile(p.id),
              );
              if (ok && widget.settings.stagedProfileId == p.id) {
                widget.settings.update(
                  stagedProfileId: '',
                  stagedProfileName: '',
                  stagedProfileProtocol: '',
                  stagedProfileCountryCode: '',
                  stagedProfileLatencyMs: 0,
                );
              }
              await _refreshProfilesOnly();
            },
          ),
        ],
        onTap: () => _activateProfile(p),
      );
    }

    Widget buildMozillaRow(Location loc, {bool isFav = false}) => _ChoiceRow(
      leading: CountryFlag(code: loc.code, width: 36),
      title: locationName(l, loc.code, loc.name),
      subtitle: [
        if (_subtitle(loc) != null) _subtitle(loc)!,
        'Mozilla VPN',
      ].join(' · '),
      delay: _Delay(location: loc, testing: _testing),
      favorite: isFav || widget.settings.isFavoriteCountry(loc.code),
      onToggleFavorite: () => widget.settings.toggleFavoriteCountry(loc.code),
      selected: isMozActive && chosenMoz == loc.code.toLowerCase(),
      busy: _busy == 'moz:${loc.code}',
      onTap: () => _chooseMozilla(loc.code),
    );

    return ListenableBuilder(
      listenable: widget.settings,
      builder: (context, _) => ListView(
        padding: pagePadding(context),
        children: [
          PageTitle(l.navServers),
          const SizedBox(height: 8),
          // 4-Section Category Tabs: All | Mozilla | WARP | V2Ray & VPNs
          Wrap(
            key: const Key('servers_category_tabs'),
            spacing: 6,
            runSpacing: 6,
            children: [
              _ServerTabPill(
                id: 'all',
                icon: Icons.public_rounded,
                label: ms.serversTabAll,
                count: (_locations?.length ?? 0) + (_profileList?.profiles.length ?? 0),
                selected: _tab == _ServerSectionTab.all,
                onTap: () => setState(() => _tab = _ServerSectionTab.all),
              ),
              _ServerTabPill(
                id: 'mozilla',
                icon: Icons.shield_rounded,
                label: ms.serversTabMozilla,
                count: _locations?.length ?? 0,
                selected: _tab == _ServerSectionTab.mozilla,
                onTap: () => setState(() => _tab = _ServerSectionTab.mozilla),
              ),
              _ServerTabPill(
                id: 'windscribe',
                icon: Icons.air_rounded,
                label: isFa ? 'ویندسکرایب' : 'Windscribe',
                count: (_profileList?.profiles ?? const [])
                    .where(_isWindscribe)
                    .length,
                selected: _tab == _ServerSectionTab.windscribe,
                onTap: () => setState(() => _tab = _ServerSectionTab.windscribe),
              ),
              _ServerTabPill(
                id: 'warp',
                icon: Icons.cloud_done_rounded,
                label: ms.serversTabWarp,
                count: (_profileList?.profiles ?? const [])
                    .where((p) => _isWarpFamily(p) && !_isWindscribe(p))
                    .length,
                selected: _tab == _ServerSectionTab.warp,
                onTap: () => setState(() => _tab = _ServerSectionTab.warp),
              ),
              _ServerTabPill(
                id: 'v2ray',
                icon: Icons.hub_rounded,
                label: ms.serversTabV2Ray,
                count: (_profileList?.profiles ?? const [])
                    .where((p) => !_isWarpFamily(p) && !_isWindscribe(p))
                    .length,
                selected: _tab == _ServerSectionTab.v2ray,
                onTap: () => setState(() => _tab = _ServerSectionTab.v2ray),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Search Box across tabs
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: TextField(
              controller: _search,
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: l.search,
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          _search.clear();
                          setState(() => _query = '');
                        },
                      ),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
            ),
          ),

          // ================= TAB: ALL =================
          if (_tab == _ServerSectionTab.all) ...[
            if (_noAccounts) ...[
              NoAccountsPanel(
                onAdd: () => startAddAccount(context, _core, widget.settings),
              ),
              const SizedBox(height: 8),
            ],
            if ((!_noAccounts && _locations != null) ||
                allCustomProfiles.isNotEmpty) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    key: const Key('servers_all_connect_fastest_btn'),
                    onPressed: _testing || _findingFastest ? null : _connectBestFastest,
                    icon: _findingFastest
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.flash_on_rounded, size: 18),
                    label: Text(
                      _findingFastest
                          ? ms.connectingFastest
                          : ms.connectFastestOneTap,
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      await showProfileImportDialog(
                        context,
                        _core,
                        activateOnImport: false,
                      );
                      await _refreshProfilesOnly();
                    },
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: Text(isFa ? 'افزودن کانفیگ' : 'Import'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
            ],
            _SectionHeader(
              title: isFa ? 'لیست یکپارچه سرورها' : 'Locations & Servers',
              action: TextButton.icon(
                onPressed: !_testing &&
                        ((!_noAccounts && _locations != null) ||
                            allCustomProfiles.isNotEmpty)
                    ? _test
                    : null,
                icon: _testing
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.speed_rounded, size: 18),
                label: Text(_testing ? l.testingDelay : l.testDelay),
              ),
            ),
            if (delayLine != null)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(4, 0, 4, 6),
                child: Text(delayLine, style: muted),
              ),
            Builder(
              builder: (context) {
                // Combine ALL engines (WARP, V2Ray/OVPN/WG/SSH, Mozilla Favorites & Locations)
                // into one continuous zero-gap list sorted by live ping latency ascending.
                final unifiedRows = <({int sortMs, String sortName, Widget row})>[
                  for (final p in allCustomProfiles)
                    (
                      sortMs: p.latencyMs > 0 ? p.latencyMs : (p.latencyMs < 0 ? 1 << 29 : 1 << 28),
                      sortName: p.name.toLowerCase(),
                      row: buildProfileRow(p),
                    ),
                  for (final loc in favorites)
                    (
                      sortMs: loc.answered ? loc.pingMs : 1 << 27,
                      sortName: '0_${locationName(l, loc.code, loc.name).toLowerCase()}',
                      row: buildMozillaRow(loc, isFav: true),
                    ),
                  for (final loc in countries)
                    if (!widget.settings.isFavoriteCountry(loc.code))
                      (
                        sortMs: loc.answered ? loc.pingMs : 1 << 28,
                        sortName: locationName(l, loc.code, loc.name).toLowerCase(),
                        row: buildMozillaRow(loc),
                      ),
                ]..sort((a, b) {
                    final c = a.sortMs.compareTo(b.sortMs);
                    if (c != 0) return c;
                    return a.sortName.compareTo(b.sortName);
                  });

                return _ChoiceCard(
                  children: [
                    _ChoiceRow(
                      leading: const CountryFlag(code: 'REC', width: 36),
                      title: l.modeRecommended,
                      subtitle: l.modeRecommendedHint,
                      delay: recommended == null
                          ? null
                          : _Delay(location: recommended, testing: _testing),
                      selected: isMozActive && chosenMoz == '',
                      busy: _busy == 'moz:',
                      onTap: () => _chooseMozilla(''),
                    ),
                    _ChoiceRow(
                      leading: const _IconTile(icon: Icons.bolt_rounded),
                      title: l.modeFastest,
                      subtitle: l.modeFastestHint,
                      selected: isMozActive && chosenMoz == 'fastest',
                      busy: _busy == 'moz:fastest',
                      onTap: () => _chooseMozilla('fastest'),
                    ),
                    for (final item in unifiedRows) item.row,
                    if (unifiedRows.isEmpty && _locations == null)
                      const Padding(
                        padding: EdgeInsets.all(20),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                  ],
                );
              },
            ),
          ],

          // ================= TAB: MOZILLA =================
          if (_tab == _ServerSectionTab.mozilla) ...[
            if (_noAccounts) ...[
              NoAccountsPanel(
                onAdd: () => startAddAccount(context, _core, widget.settings),
              ),
              const SizedBox(height: 12),
            ],
            _SectionHeader(title: l.autoSection),
            _ChoiceCard(
              children: [
                _ChoiceRow(
                  leading: const CountryFlag(code: 'REC', width: 36),
                  title: l.modeRecommended,
                  subtitle: l.modeRecommendedHint,
                  delay: recommended == null
                      ? null
                      : _Delay(location: recommended, testing: _testing),
                  selected: isMozActive && chosenMoz == '',
                  busy: _busy == 'moz:',
                  onTap: () => _chooseMozilla(''),
                ),
                _ChoiceRow(
                  leading: const _IconTile(icon: Icons.bolt_rounded),
                  title: l.modeFastest,
                  subtitle: l.modeFastestHint,
                  selected: isMozActive && chosenMoz == 'fastest',
                  busy: _busy == 'moz:fastest',
                  onTap: () => _chooseMozilla('fastest'),
                ),
              ],
            ),
            if (!_noAccounts && _locations != null) ...[
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: _testing || _findingFastest ? null : _connectBestFastest,
                icon: _findingFastest
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.flash_on_rounded, size: 18),
                label: Text(
                  _findingFastest
                      ? ms.connectingFastest
                      : ms.connectFastestOneTap,
                ),
              ),
            ],
            if (favorites.isNotEmpty) ...[
              const SizedBox(height: 16),
              _SectionHeader(title: ms.favoriteLocations),
              _ChoiceCard(
                children: [
                  for (final loc in favorites) buildMozillaRow(loc, isFav: true),
                ],
              ),
            ],
            const SizedBox(height: 16),
            _SectionHeader(
              title: l.locationsSection,
              action: TextButton.icon(
                onPressed: !_testing && _locations != null && !_noAccounts
                    ? _test
                    : null,
                icon: _testing
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.speed_rounded, size: 18),
                label: Text(_testing ? l.testingDelay : l.testDelay),
              ),
            ),
            if (delayLine != null)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(4, 0, 4, 8),
                child: Text(delayLine, style: muted),
              ),
            if (_locations == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (countries.isEmpty)
              Panel(child: Text(l.noServers, style: muted))
            else
              _ChoiceCard(
                children: [for (final loc in countries) buildMozillaRow(loc)],
              ),
          ],

          // ================= TAB: WARP =================
          if (_tab == _ServerSectionTab.warp) ...[
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.cloud_done_rounded, color: Color(0xFFF38020)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          isFa
                              ? 'ساخت و مدیریت اکانت Cloudflare WARP رایگان'
                              : 'Free Cloudflare WARP / WARP+ Generator',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    isFa
                        ? 'بدون نیاز به اکانت موزیلا با یک کلیک پروفایل WireGuard کلادفلر بسازید و روی پورت‌های مقاوم (2408 / 500 / 4500 / 1701) پینگ بگیرید.'
                        : 'Create an instant Cloudflare WireGuard profile without needing a Mozilla account, with automatic multi-port probing.',
                    style: muted,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _warpLicCtrl,
                    decoration: InputDecoration(
                      labelText: isFa ? 'کلید WARP+ (اختیاری)' : 'WARP+ License Key (Optional)',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        key: const Key('servers_register_warp_btn'),
                        onPressed: _busyAction
                            ? null
                            : () async {
                                if (!await ensureFreeWarpQuota(
                                  context,
                                  widget.settings,
                                  core: _core,
                                )) {
                                  return;
                                }
                                if (!context.mounted) return;
                                final messenger = ScaffoldMessenger.of(context);
                                setState(() => _busyAction = true);
                                try {
                                final ok = await runShowingErrors(
                                  context,
                                  () => _core.registerWarp(
                                    licenseKey: _warpLicCtrl.text.trim(),
                                    activate: false,
                                  ),
                                );
                                if (ok) {
                                  widget.settings.recordWarpCreated();
                                }
                                await _refreshProfilesOnly();
                                if (ok && mounted) {
                                  messenger.showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        isFa
                                            ? 'پروفایل WARP ساخته شد (آماده انتخاب در صفحه اصلی)'
                                            : 'Cloudflare WARP added (ready to select)',
                                      ),
                                    ),
                                  );
                                }
                                } finally {
                                  if (mounted) setState(() => _busyAction = false);
                                }
                              },
                        icon: _busyAction
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.add_circle_outline_rounded, size: 18),
                        label: Text(ms.registerWarpTap),
                      ),
                      FilledButton.tonalIcon(
                        key: const Key('servers_register_masque_btn'),
                        onPressed: _busyAction
                            ? null
                            : () async {
                                if (!await ensureFreeWarpQuota(
                                  context,
                                  widget.settings,
                                  core: _core,
                                )) {
                                  return;
                                }
                                if (!context.mounted) return;
                                final messenger = ScaffoldMessenger.of(context);
                                setState(() => _busyAction = true);
                                try {
                                  final ok = await runShowingErrors(
                                    context,
                                    () => _core.registerWarp(
                                      licenseKey: _warpLicCtrl.text.trim(),
                                      activate: false,
                                      mode: 'masque',
                                    ),
                                  );
                                  if (ok) {
                                    widget.settings.recordWarpCreated();
                                  }
                                  await _refreshProfilesOnly();
                                  if (ok && mounted) {
                                    messenger.showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          isFa
                                              ? 'پروفایل WARP MASQUE (HTTP/3) اضافه شد'
                                              : 'Cloudflare MASQUE (HTTP/3) added',
                                        ),
                                      ),
                                    );
                                  }
                                } finally {
                                  if (mounted) setState(() => _busyAction = false);
                                }
                              },
                        icon: const Icon(Icons.bolt_rounded, size: 18),
                        label: Text(ms.registerMasqueTap),
                      ),
                      if (warpProfiles.isNotEmpty) ...[
                        FilledButton.tonalIcon(
                          key: const Key('servers_warp_connect_fastest_btn'),
                          onPressed: _testing || _findingFastest ? null : _connectBestFastest,
                          icon: _findingFastest
                              ? const SizedBox.square(
                                  dimension: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.flash_on_rounded, size: 18),
                          label: Text(
                            _findingFastest
                                ? ms.connectingFastest
                                : ms.connectFastestOneTap,
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: _testing ? null : _test,
                          icon: const Icon(Icons.speed_rounded, size: 18),
                          label: Text(isFa ? 'تست پورت‌های WARP' : 'Probe WARP Ports'),
                        ),
                      ],
                    ],
                  ),
                  if (!widget.settings.proActive) ...[
                    const SizedBox(height: 8),
                    Text(
                      isFa
                          ? 'سهمیه رایگان ساخت WARP امروز: ${widget.settings.warpCreatedTodayCount}/${AppSettings.maxFreeWarpPerDay} (حذف کردن سهمیه را برنمی‌گرداند)'
                          : 'Free WARP quota today: ${widget.settings.warpCreatedTodayCount}/${AppSettings.maxFreeWarpPerDay} (deleting keeps quota used)',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
            if (warpProfiles.isEmpty)
              Panel(
                child: Text(
                  isFa
                      ? 'هنوز اکانت WARP نساخته‌اید. دکمه بالا را بزنید.'
                      : 'No WARP profiles yet. Tap Create Free Cloudflare WARP above.',
                  style: muted,
                ),
              )
            else
              _ChoiceCard(
                children: [for (final p in warpProfiles) buildProfileRow(p)],
              ),
          ],

          // ================= TAB: WINDSCRIBE =================
          if (_tab == _ServerSectionTab.windscribe) ...[
            WindscribeAccountsSection(
              core: _core,
              settings: widget.settings,
              onChanged: _refreshProfilesOnly,
              showProtocolSelector: true,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _SectionHeader(
                    title: isFa ? 'سرورهای ویندسکرایب' : 'Windscribe Servers',
                  ),
                ),
              ],
            ),
            if (windscribeProfiles.isNotEmpty) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    key: const Key('servers_windscribe_connect_fastest_btn'),
                    onPressed: _testing || _findingFastest ? null : _connectBestFastest,
                    icon: _findingFastest
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.flash_on_rounded, size: 18),
                    label: Text(
                      _findingFastest
                          ? ms.connectingFastest
                          : ms.connectFastestOneTap,
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _testing ? null : _test,
                    icon: _testing
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.speed_rounded, size: 18),
                    label: Text(isFa ? 'تست پینگ' : 'Ping'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
            ],
            if (windscribeProfiles.isEmpty)
              Panel(
                child: Text(
                  isFa
                      ? 'با دکمه «افزودن اکانت» بالا حساب رایگان یا Pro ویندسکرایب خود را اضافه کنید (حداکثر ۲ اکانت رایگان، نامحدود در Pro).'
                      : 'Add your Free or Pro Windscribe accounts above (up to 2 free, unlimited on Pro) and switch with 1 click.',
                  style: muted,
                ),
              )
            else
              _ChoiceCard(
                children: [
                  for (final p in windscribeProfiles) buildProfileRow(p),
                ],
              ),
          ],

          // ================= TAB: V2RAY & VPNS + SUBSCRIPTIONS =================
          if (_tab == _ServerSectionTab.v2ray) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: () async {
                    await showProfileImportDialog(
                      context,
                      _core,
                      activateOnImport: false,
                    );
                    await _refreshProfilesOnly();
                  },
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: Text(ms.importConfigTap),
                ),
                if (v2rayProfiles.isNotEmpty)
                  FilledButton.tonalIcon(
                    key: const Key('servers_v2ray_connect_fastest_btn'),
                    onPressed: _testing || _findingFastest ? null : _connectBestFastest,
                    icon: _findingFastest
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.flash_on_rounded, size: 18),
                    label: Text(
                      _findingFastest
                          ? ms.connectingFastest
                          : ms.connectFastestOneTap,
                    ),
                  ),
                OutlinedButton.icon(
                  onPressed: _testing || v2rayProfiles.isEmpty ? null : _test,
                  icon: _testing
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.speed_rounded, size: 18),
                  label: Text(isFa ? 'تست پینگ همه' : 'Ping All'),
                ),
              ],
            ),
            if (subs.isNotEmpty) ...[
              const SizedBox(height: 14),
              _SectionHeader(title: ms.subscriptionsTitle),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ChoiceChip(
                      label: Text(isFa ? 'همه' : 'All'),
                      selected: _subFilter == '',
                      onSelected: (_) => setState(() => _subFilter = ''),
                    ),
                    const SizedBox(width: 6),
                    ChoiceChip(
                      label: Text(isFa ? 'دستی' : 'Manual'),
                      selected: _subFilter == 'manual',
                      onSelected: (_) => setState(() => _subFilter = 'manual'),
                    ),
                    for (final sub in subs) ...[
                      const SizedBox(width: 6),
                      ChoiceChip(
                        label: Text('${sub.name} (${sub.profileCount})'),
                        selected: _subFilter == sub.id,
                        onSelected: (_) => setState(() => _subFilter = sub.id),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 8),
              _ChoiceCard(
                children: [
                  for (final sub in subs)
                    ListTile(
                      leading: Icon(Icons.rss_feed_rounded, color: scheme.primary),
                      title: Text(sub.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        '${sub.profileCount} ${isFa ? "نود" : "nodes"} · ${ltr(sub.url)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: isFa ? 'به‌روزرسانی اشتراک' : 'Refresh Subscription',
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            onPressed: _busyAction
                                ? null
                                : () async {
                                    setState(() => _busyAction = true);
                                    try {
                                      await runShowingErrors(
                                        context,
                                        () => _core.fetchSubscription(sub.url),
                                      );
                                      await _refreshProfilesOnly();
                                    } finally {
                                      if (mounted) setState(() => _busyAction = false);
                                    }
                                  },
                          ),
                          IconButton(
                            tooltip: isFa ? 'حذف اشتراک' : 'Delete Subscription',
                            icon: const Icon(Icons.delete_outline_rounded, size: 18),
                            onPressed: () async {
                              await runShowingErrors(
                                context,
                                () => _core.deleteSubscription(sub.id),
                              );
                              if (_subFilter == sub.id) _subFilter = '';
                              await _refreshProfilesOnly();
                            },
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 14),
            _SectionHeader(
              title: isFa
                  ? 'نودهای VLESS / VMess / Trojan / WG / OpenVPN / SSH'
                  : 'VLESS / VMess / Trojan / WireGuard / OpenVPN / SSH',
            ),
            if (v2rayProfiles.isEmpty)
              Panel(
                child: Text(
                  isFa
                      ? 'هنوز کانفیگی در این بخش نیست. لینک اشتراک یا کانفیگ‌های خود را با دکمه بالا وارد کنید.'
                      : 'No nodes yet. Tap Import Config / Link / Sub above.',
                  style: muted,
                ),
              )
            else
              _ChoiceCard(
                children: [for (final p in v2rayProfiles) buildProfileRow(p)],
              ),
          ],
        ],
      ),
    );
  }

  String? _subtitle(Location loc) =>
      loc.city.isNotEmpty && loc.city != loc.name ? loc.city : null;
}

class _ServerTabPill extends StatelessWidget {
  const _ServerTabPill({
    required this.id,
    required this.icon,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String id;
  final IconData icon;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      key: Key('server_tab_$id'),
      color: selected ? scheme.primary.withValues(alpha: 0.18) : scheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected
                  ? scheme.primary.withValues(alpha: 0.65)
                  : scheme.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: selected ? scheme.primary : scheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Text(
                label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: (selected ? scheme.primary : scheme.outlineVariant)
                        .withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$count',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                    ),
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

class _CustomDelayPill extends StatelessWidget {
  const _CustomDelayPill({required this.ms});

  final int ms;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final (text, color) = ms > 0
        ? (l.milliseconds(ms), delayColor(ms))
        : (l.noAnswer, muted);
    final bg = Color.alphaBlend(
      color.withValues(alpha: 0.12),
      theme.colorScheme.surface,
    );
    final fg = PersianColors.ensureReadable(color, bg);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: theme.textTheme.labelMedium?.copyWith(
          color: fg,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, this.action});

  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(4, 8, 0, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          ?action,
        ],
      ),
    );
  }
}

class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const Divider(height: 1),
          children[i],
        ],
      ],
    ),
  );
}

class _IconTile extends StatelessWidget {
  const _IconTile({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 36,
      height: 27,
      decoration: BoxDecoration(
        color: scheme.tertiaryContainer,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Icon(icon, size: 20, color: scheme.onTertiaryContainer),
    );
  }
}

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    required this.leading,
    required this.title,
    required this.selected,
    required this.busy,
    required this.onTap,
    this.subtitle,
    this.delay,
    this.favorite = false,
    this.onToggleFavorite,
    this.trailingActions = const [],
  });

  final Widget leading;
  final String title;
  final String? subtitle;
  final Widget? delay;
  final bool selected;
  final bool busy;
  final VoidCallback onTap;
  final bool favorite;
  final VoidCallback? onToggleFavorite;
  final List<Widget> trailingActions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: selected
          ? scheme.primary.withValues(alpha: 0.08)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 12, 12),
          child: Row(
            children: [
              leading,
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              if (delay != null) ...[const SizedBox(width: 8), delay!],
              ...trailingActions,
              if (onToggleFavorite != null) ...[
                const SizedBox(width: 2),
                IconButton(
                  tooltip: favorite
                      ? MobileStrings.of(context).unpinFavorite
                      : MobileStrings.of(context).pinFavorite,
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  onPressed: onToggleFavorite,
                  icon: Icon(
                    favorite ? Icons.star_rounded : Icons.star_border_rounded,
                    size: 20,
                    color: favorite ? Colors.amber : scheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(width: 6),
              SizedBox.square(
                dimension: 24,
                child: busy
                    ? const Padding(
                        padding: EdgeInsets.all(3),
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        selected
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_unchecked_rounded,
                        color: selected ? scheme.primary : scheme.outline,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Delay extends StatelessWidget {
  const _Delay({required this.location, required this.testing});

  final Location location;
  final bool testing;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final loc = location;
    final (text, color) = testing
        ? ('', muted)
        : loc.answered
        ? (l.milliseconds(loc.pingMs), delayColor(loc.pingMs))
        : loc.pingError.isNotEmpty
        ? (l.noAnswer, muted)
        : ('—', muted);
    final bg = Color.alphaBlend(
      color.withValues(alpha: 0.12),
      theme.colorScheme.surface,
    );
    final fg = PersianColors.ensureReadable(color, bg);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: testing
          ? SizedBox.square(
              dimension: 12,
              child: CircularProgressIndicator(strokeWidth: 1.5, color: muted),
            )
          : Text(
              text,
              style: theme.textTheme.labelMedium?.copyWith(
                color: fg,
                fontWeight: FontWeight.w700,
              ),
            ),
    );
  }
}
