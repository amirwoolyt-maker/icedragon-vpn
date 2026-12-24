import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_settings.dart';
import '../core/core_api.dart';
import '../core/core_controller.dart';
import '../core/models.dart';
import '../l10n/app_localizations.dart';
import '../platform.dart';
import 'achaemenid_symbols.dart';
import 'browser_signin.dart';
import 'persian_theme_widgets.dart';
import 'pro_page.dart';
import 'widgets.dart';

/// Windscribe multi-account management card allowing users to save Free (up to
/// [AppSettings.maxFreeWindscribeAccounts] on Free tier, unlimited on Pro) or
/// Pro Windscribe accounts and switch active accounts with 1 click.
class WindscribeAccountsSection extends StatefulWidget {
  const WindscribeAccountsSection({
    super.key,
    required this.core,
    required this.settings,
    this.onChanged,
    this.showProtocolSelector = false,
  });

  final CoreController core;
  final AppSettings settings;
  final Future<void> Function()? onChanged;
  final bool showProtocolSelector;

  @override
  State<WindscribeAccountsSection> createState() =>
      _WindscribeAccountsSectionState();
}

class _WindscribeAccountsSectionState extends State<WindscribeAccountsSection> {
  WindscribeState? _state;
  WindscribeProbeReport? _probeReport;
  bool _loading = true;
  bool _busy = false;
  bool _probing = false;
  String? _busyId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final st = await widget.core.windscribeAccounts();
      if (mounted) {
        setState(() {
          _state = st;
          _loading = false;
        });
      }
    } on Exception {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _notifyChanged(WindscribeState next) async {
    if (!mounted) return;
    setState(() => _state = next);
    if (widget.onChanged != null) {
      await widget.onChanged!();
    }
  }

  void _stageWindscribeProfile(
    WindscribeState st, {
    bool preserveCity = false,
  }) {
    final wsProfiles = st.profiles
        .where((p) => p.source.toLowerCase() == 'windscribe')
        .toList();
    if (wsProfiles.isEmpty) return;
    VpnProfile? chosen;
    if (preserveCity) {
      final prevId = widget.settings.stagedProfileId;
      final prevName = widget.settings.stagedProfileName;
      final prevCC = widget.settings.stagedProfileCountryCode;
      for (final p in wsProfiles) {
        if (p.id == prevId) {
          chosen = p;
          break;
        }
      }
      if (chosen == null && prevName.isNotEmpty) {
        for (final p in wsProfiles) {
          if (p.name == prevName &&
              (prevCC.isEmpty || p.countryCode == prevCC)) {
            chosen = p;
            break;
          }
        }
      }
      if (chosen == null && prevCC.isNotEmpty) {
        for (final p in wsProfiles) {
          if (p.countryCode == prevCC) {
            chosen = p;
            break;
          }
        }
      }
    }
    chosen ??= wsProfiles.first;
    widget.settings.update(
      homeConnectionMode: 'vpn',
      stagedVpnEngine: 'profiles',
      stagedProfileId: chosen.id,
      stagedProfileName: chosen.name,
      stagedProfileProtocol: chosen.protocol,
      stagedProfileCountryCode: chosen.countryCode,
      stagedProfileLatencyMs: chosen.latencyMs,
    );
  }

  Future<void> _activate(WindscribeAccountInfo acc) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyId = acc.id;
    });
    try {
      final st = await widget.core.windscribeActivate(acc.id);
      _stageWindscribeProfile(st);
      await _notifyChanged(st);
      if (mounted) {
        final isFa = Localizations.localeOf(context).languageCode == 'fa';
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                isFa
                    ? 'اکانت «${acc.displayName}» فعال شد (${st.addedNodes} سرور باز آماده)'
                    : 'Switched to Windscribe "${acc.displayName}" (${st.addedNodes} unlocked nodes)',
              ),
            ),
          );
      }
    } on Exception catch (e) {
      if (mounted) showError(context, e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyId = null;
        });
      }
    }
  }

  Future<void> _refreshAcc(WindscribeAccountInfo acc) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyId = acc.id;
    });
    try {
      final st = await widget.core.windscribeRefresh(acc.id);
      await _notifyChanged(st);
    } on Exception catch (e) {
      if (mounted) showError(context, e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyId = null;
        });
      }
    }
  }

  Future<void> _deleteAcc(WindscribeAccountInfo acc) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyId = acc.id;
    });
    try {
      final st = await widget.core.windscribeDelete(acc.id);
      if (st.profiles.every((p) => p.id != widget.settings.stagedProfileId)) {
        final wsStaged = widget.settings.stagedProfileProtocol.toLowerCase();
        if (widget.settings.stagedVpnEngine == 'profiles' &&
            (wsStaged.isNotEmpty || widget.settings.stagedProfileId.startsWith('ws_'))) {
          widget.settings.update(
            stagedProfileId: '',
            stagedProfileName: '',
            stagedProfileProtocol: '',
            stagedProfileCountryCode: '',
            stagedProfileLatencyMs: 0,
          );
        }
      }
      await _notifyChanged(st);
    } on Exception catch (e) {
      if (mounted) showError(context, e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyId = null;
        });
      }
    }
  }

  Future<void> _probeProtocols() async {
    if (_busy || _probing) return;
    setState(() => _probing = true);
    try {
      final report = await widget.core.probeWindscribeProtocols(
        profileId: widget.settings.stagedProfileId.startsWith('ws_')
            ? widget.settings.stagedProfileId
            : '',
      );
      if (!mounted) return;
      setState(() => _probeReport = report);
      final isFa = Localizations.localeOf(context).languageCode == 'fa';
      final msg = report.bestProtocol.isNotEmpty
          ? (isFa
                ? 'بهترین نتیجه روی ${report.nodeName}: ${_protoLabel(report.bestProtocol)} · ${report.bestPort} (${report.bestMs} ms)'
                : 'Best on ${report.nodeName}: ${_protoLabel(report.bestProtocol)} · ${report.bestPort} (${report.bestMs} ms)')
          : (isFa
                ? 'هیچ پروتکل/پورتی روی این اینترنت پاسخ نداد.'
                : 'No Windscribe protocol/port responded on this network.');
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(msg)));
    } on Exception catch (e) {
      if (mounted) showError(context, e.toString());
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }

  static String _protoLabel(String id) => switch (id) {
    'ikev2' => 'IKEv2',
    'wireguard' => 'WireGuard',
    'openvpn_udp' => 'OpenVPN UDP',
    'openvpn_tcp' => 'OpenVPN TCP',
    'stealth' => 'Stealth',
    'wstunnel' => 'WStunnel',
    _ => id.toUpperCase(),
  };

  Future<void> _selectProtocol(String protocol, int port) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyId = 'proto';
    });
    try {
      final st = await widget.core.setWindscribeProtocol(
        protocol: protocol,
        port: port,
      );
      if (widget.settings.stagedProfileId.startsWith('ws_')) {
        _stageWindscribeProfile(st, preserveCity: true);
      }
      await _notifyChanged(st);
    } on Exception catch (e) {
      if (mounted) showError(context, e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyId = null;
        });
      }
    }
  }

  String _formatQuota(WindscribeAccountInfo acc, bool isFa) {
    if (acc.isPremium || acc.trafficMax < 0) {
      return isFa ? 'نسخه Pro · ترافیک نامحدود' : 'Pro · Unlimited data';
    }
    if (acc.trafficMax <= 0) {
      return isFa ? 'اکانت رایگان ویندسکرایب' : 'Windscribe Free';
    }
    const gib = 1024 * 1024 * 1024;
    final usedGiB = (acc.trafficUsed / gib).toStringAsFixed(1);
    final maxGiB = (acc.trafficMax / gib).toStringAsFixed(0);
    return isFa
        ? '$usedGiB از $maxGiB گیگابایت مصرف‌شده'
        : '$usedGiB / $maxGiB GB used';
  }

  @override
  Widget build(BuildContext context) {
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final p = PersianColors.of(context);
    final accounts = _state?.accounts ?? const <WindscribeAccountInfo>[];
    final currentProto = _state?.protocol ?? 'ikev2';
    final currentPort = _state?.port ?? 500;
    final isPro = widget.settings.proActive;
    final quotaPill = isPro
        ? (isFa ? 'نامحدود · VIP' : 'Unlimited · VIP')
        : (isFa
              ? 'رایگان: ${accounts.length}/${AppSettings.maxFreeWindscribeAccounts}'
              : 'Free: ${accounts.length}/${AppSettings.maxFreeWindscribeAccounts}');

    final pillBaseColor = isPro ? p.emeraldActive : p.goldAccent;
    final pillBg = Color.alphaBlend(
      pillBaseColor.withValues(alpha: 0.16),
      p.stoneSurface,
    );
    final pillFg = PersianColors.ensureReadable(pillBaseColor, pillBg);

    final headerInfo = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (p.isAchaemenid)
          AchaemenidSymbolBadge(
            symbol: AchaemenidSymbol.rostamMace,
            size: 36,
            color: p.goldAccent,
            backgroundColor: p.goldAccent.withValues(alpha: 0.14),
            borderColor: p.stoneBorder,
          )
        else
          Icon(
            Icons.air_rounded,
            size: 22,
            color: scheme.primary,
          ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    isFa ? 'حساب‌های ویندسکرایب' : 'Windscribe Accounts',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: pillBg,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      quotaPill,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: pillFg,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                isFa
                    ? 'ورود مستقیم به اکانت ویندسکرایب و نمایش سرورهای مجاز همین اکانت (جابه‌جایی با ۱ کلیک).'
                    : 'Sign into your Windscribe accounts and switch unlocked servers with 1 click.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    final addButton = FilledButton.icon(
      key: const Key('windscribe_add_account_btn'),
      onPressed: (_busy || _loading)
          ? null
          : () async {
              if (!await ensureFreeWindscribeQuota(
                context,
                widget.settings,
                core: widget.core,
                existingCount: accounts.length,
              )) {
                return;
              }
              if (!context.mounted) return;
              final next = await showWindscribeAddAccountDialog(
                context,
                widget.core,
              );
              if (next != null) {
                _stageWindscribeProfile(next);
                await _notifyChanged(next);
              }
            },
      icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
      label: Text(isFa ? 'افزودن اکانت' : 'Add Account'),
    );

    return Card(
      key: const Key('windscribe_accounts_section'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth < 430) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      headerInfo,
                      const SizedBox(height: 10),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: addButton,
                      ),
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: headerInfo),
                    const SizedBox(width: 8),
                    addButton,
                  ],
                );
              },
            ),
            if (widget.showProtocolSelector) ...[
              const SizedBox(height: 12),
              // Protocol selector right in Windscribe Servers (defaults to IKEv2 500)
              _WindscribeProtocolBar(
                protocol: currentProto,
                port: currentPort,
                busy: _busy && _busyId == 'proto',
                probing: _probing,
                canProbe: accounts.isNotEmpty,
                probeReport: _probeReport,
                isFa: isFa,
                onSelect: _selectProtocol,
                onProbe: _probeProtocols,
              ),
            ],
            const SizedBox(height: 12),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (accounts.isEmpty)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  isFa
                      ? 'هنوز اکانت ویندسکرایب اضافه نکرده‌اید. دکمه «افزودن اکانت» را بزنید و با نام کاربری/رمز یا توکن سشن ویندسکرایب وارد شوید.'
                      : 'No Windscribe accounts added yet. Tap Add Account to sign in with your Windscribe credentials or session hash.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              Column(
                children: [
                  for (var i = 0; i < accounts.length; i++) ...[
                    if (i > 0) const SizedBox(height: 8),
                    _WindscribeAccountTile(
                      account: accounts[i],
                      quotaLabel: _formatQuota(accounts[i], isFa),
                      busy: _busy && _busyId == accounts[i].id,
                      onActivate: () => _activate(accounts[i]),
                      onRefresh: accounts[i].hasSession
                          ? () => _refreshAcc(accounts[i])
                          : null,
                      onDelete: () => _deleteAcc(accounts[i]),
                      isFa: isFa,
                      deleteLabel: isFa ? 'حذف' : 'Delete',
                    ),
                  ],
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _WindscribeProtocolBar extends StatelessWidget {
  const _WindscribeProtocolBar({
    required this.protocol,
    required this.port,
    required this.busy,
    required this.probing,
    required this.canProbe,
    required this.probeReport,
    required this.isFa,
    required this.onSelect,
    required this.onProbe,
  });

  final String protocol;
  final int port;
  final bool busy;
  final bool probing;
  final bool canProbe;
  final WindscribeProbeReport? probeReport;
  final bool isFa;
  final void Function(String protocol, int port) onSelect;
  final VoidCallback onProbe;

  static String _shortProto(String id) => switch (id) {
    'ikev2' => 'IKEv2',
    'wireguard' => 'WG',
    'openvpn_udp' => 'OVPN UDP',
    'openvpn_tcp' => 'OVPN TCP',
    'stealth' => 'Stealth',
    'wstunnel' => 'WStunnel',
    _ => id.toUpperCase(),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final options = <(String id, String label, int defaultPort)>[
      ('ikev2', 'IKEv2 (500)', 500),
      ('wireguard', 'WireGuard (443)', 443),
      ('openvpn_udp', 'UDP (443)', 443),
      ('openvpn_tcp', 'TCP (443)', 443),
      ('stealth', 'Stealth (443)', 443),
      ('wstunnel', 'WStunnel (443)', 443),
    ];
    final portChoices = switch (protocol) {
      'ikev2' => const [500],
      'wireguard' => const [443, 80, 53, 123, 1194, 65142],
      'openvpn_udp' => const [443, 80, 53, 123, 1194, 54783],
      'openvpn_tcp' => const [443, 587, 21, 22, 80, 123, 143, 3306, 8080, 54783, 1194],
      'stealth' => const [443, 587, 21, 22, 80, 123, 143, 3306, 8080, 54783, 8443],
      'wstunnel' => const [443],
      _ => const [500],
    };
    final okResults = (probeReport?.results ?? const <WindscribeProbeResult>[])
        .where((r) => r.ok)
        .toList();

    return Container(
      key: const Key('windscribe_protocol_selector'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.tune_rounded, size: 16, color: scheme.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  isFa
                      ? 'پروتکل و پورت اتصال ویندسکرایب:'
                      : 'Windscribe Tunnel Protocol & Port:',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (busy)
                const SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final opt in options)
                ChoiceChip(
                  key: Key('ws_proto_${opt.$1}'),
                  label: Text(opt.$2),
                  selected: protocol == opt.$1,
                  onSelected: busy ? null : (_) => onSelect(opt.$1, opt.$3),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                isFa ? 'پورت:' : 'Port:',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              for (final p in portChoices)
                ChoiceChip(
                  key: Key('ws_port_$p'),
                  label: Text('$p'),
                  selected: port == p,
                  onSelected: busy ? null : (_) => onSelect(protocol, p),
                ),
            ],
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('ws_probe_protocols_btn'),
            onPressed: (!canProbe || busy || probing) ? null : onProbe,
            icon: probing
                ? const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.speed_rounded, size: 16),
            label: Text(
              probing
                  ? (isFa
                        ? 'در حال تست پروتکل‌ها و پورت‌ها…'
                        : 'Testing protocols & ports…')
                  : (isFa
                        ? 'تست بهترین پروتکل و پورت'
                        : 'Find Best Protocol & Port'),
            ),
          ),
          if (probeReport != null) ...[
            const SizedBox(height: 6),
            if (okResults.isEmpty)
              Text(
                isFa
                    ? 'روی سرور ${probeReport!.nodeName} هیچ پورتی پاسخ نداد.'
                    : 'No protocol/port responded on ${probeReport!.nodeName}.',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 11,
                  color: scheme.onSurfaceVariant,
                ),
              )
            else ...[
              Text(
                isFa
                    ? 'نتایج روی ${probeReport!.nodeName} (برای انتخاب بزنید):'
                    : 'Reachable on ${probeReport!.nodeName} (tap to select):',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final r in okResults.take(8))
                    ActionChip(
                      key: Key('ws_probe_chip_${r.protocol}_${r.port}'),
                      avatar: r.protocol == probeReport!.bestProtocol &&
                              r.port == probeReport!.bestPort
                          ? Icon(Icons.bolt_rounded, size: 14, color: scheme.primary)
                          : null,
                      label: Text(
                        '${_shortProto(r.protocol)} · ${r.port} (${r.latencyMs}ms)',
                        style: const TextStyle(fontSize: 11),
                      ),
                      onPressed: busy ? null : () => onSelect(r.protocol, r.port),
                    ),
                ],
              ),
            ],
          ],
          if (protocol == 'ikev2' ||
              protocol == 'stealth' ||
              protocol == 'wstunnel') ...[
            const SizedBox(height: 6),
            Text(
              switch (protocol) {
                'stealth' =>
                  isFa
                      ? 'پروتکل Stealth ترافیک OpenVPN را درون لایه رمزنگاری TLS پنهان می‌کند تا شبیه ترافیک عادی HTTPS شود و فیلترینگ DPI را دور بزند.'
                      : 'Stealth wraps OpenVPN inside a randomized TLS (stunnel) stream to mimic HTTPS and bypass deep packet inspection.',
                'wstunnel' =>
                  isFa
                      ? 'پروتکل WStunnel ترافیک OpenVPN را روی WebSocket امن (WSS پورت 443) ارسال می‌کند؛ ایده‌آل برای اینترنت‌های بسیار محدود.'
                      : 'WStunnel encapsulates OpenVPN over secure WebSockets (WSS port 443) for heavily restricted networks.',
                _ =>
                  isFa
                      ? 'حالت پیش‌فرض روی IKEv2 (پورت 500) است و هم در اندروید (هسته خالص داخلی) و هم در ویندوز متصل می‌شود؛ اگر در اینترنت شما UDP 500 بسته بود، از دکمه «تست بهترین پروتکل و پورت» کمک بگیرید.'
                      : 'Default IKEv2 (UDP 500) connects on both Android (pure-Go userspace) and Windows; if your ISP blocks UDP 500, use Find Best Protocol & Port.',
              },
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 11,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _WindscribeAccountTile extends StatelessWidget {
  const _WindscribeAccountTile({
    required this.account,
    required this.quotaLabel,
    required this.busy,
    required this.onActivate,
    required this.onRefresh,
    required this.onDelete,
    required this.isFa,
    required this.deleteLabel,
  });

  final WindscribeAccountInfo account;
  final String quotaLabel;
  final bool busy;
  final VoidCallback onActivate;
  final VoidCallback? onRefresh;
  final VoidCallback onDelete;
  final bool isFa;
  final String deleteLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final active = account.active;
    return Material(
      key: Key('windscribe_account_${account.id}'),
      color: active
          ? scheme.primary.withValues(alpha: 0.12)
          : scheme.surfaceContainerHigh.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: busy ? null : onActivate,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: active
                  ? scheme.primary.withValues(alpha: 0.7)
                  : scheme.outlineVariant.withValues(alpha: 0.4),
              width: active ? 1.4 : 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final info = Row(
                    children: [
                      Icon(
                        active
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_unchecked_rounded,
                        color: active ? scheme.primary : scheme.onSurfaceVariant,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    account.displayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: account.isPremium
                                        ? Colors.amber.withValues(alpha: 0.2)
                                        : scheme.secondaryContainer,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    account.isPremium
                                        ? 'PRO'
                                        : (isFa ? 'رایگان' : 'FREE'),
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '$quotaLabel · ${account.nodeCount} ${isFa ? "سرور باز" : "unlocked servers"}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            if (account.lastError.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                account.lastError,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.error,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  );
                  final actions = busy
                      ? const <Widget>[
                          SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ]
                      : <Widget>[
                          if (!active)
                            FilledButton.tonal(
                              key: Key('windscribe_switch_${account.id}'),
                              onPressed: onActivate,
                              style: FilledButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                              child: Text(isFa ? 'فعال‌سازی' : 'Switch'),
                            ),
                          if (account.ikev2Username.isNotEmpty)
                            IconButton(
                              tooltip: isFa
                                  ? 'کپی نام کاربری/رمز IKEv2'
                                  : 'Copy IKEv2 Creds',
                              icon: const Icon(Icons.key_rounded, size: 18),
                              onPressed: () {
                                Clipboard.setData(
                                  ClipboardData(
                                    text:
                                        'User: ${account.ikev2Username}\nPass: ${account.ikev2Password}',
                                  ),
                                );
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      isFa
                                          ? 'مشخصات IKEv2 کپی شد'
                                          : 'IKEv2 credentials copied',
                                    ),
                                  ),
                                );
                              },
                            ),
                          if (onRefresh != null)
                            IconButton(
                              tooltip: isFa
                                  ? 'به‌روزرسانی حجم و سرورها'
                                  : 'Refresh',
                              icon: const Icon(Icons.refresh_rounded, size: 18),
                              onPressed: onRefresh,
                            ),
                          IconButton(
                            tooltip: deleteLabel,
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 18,
                            ),
                            onPressed: onDelete,
                          ),
                        ];
                  if (constraints.maxWidth < 430) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        info,
                        const SizedBox(height: 6),
                        Wrap(
                          alignment: WrapAlignment.end,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 2,
                          runSpacing: 2,
                          children: actions,
                        ),
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: info),
                      ...actions,
                    ],
                  );
                },
              ),
              if (!account.isPremium && account.trafficMax > 0) ...[
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    minHeight: 5,
                    value: (account.usedPercent / 100).clamp(0.0, 1.0),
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

/// Opens the Windscribe account sign-in dialog (username/password + optional
/// 2FA + interactive Windscribe puzzle CAPTCHA, OR Session Auth Hash).
Future<WindscribeState?> showWindscribeAddAccountDialog(
  BuildContext context,
  CoreController core,
) async {
  return showDialog<WindscribeState>(
    context: context,
    builder: (ctx) => _WindscribeAddDialog(core: core),
  );
}

/// Reads pixel dimensions synchronously from a PNG IHDR chunk, falling back
/// to [fallback] if bytes are not a valid PNG header.
@visibleForTesting
Size readWindscribePngSize(Uint8List bytes, Size fallback) {
  if (bytes.length >= 24 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A &&
      bytes[12] == 0x49 && // I
      bytes[13] == 0x48 && // H
      bytes[14] == 0x44 && // D
      bytes[15] == 0x52) { // R
    final data = ByteData.sublistView(bytes, 16, 24);
    final w = data.getUint32(0, Endian.big);
    final h = data.getUint32(4, Endian.big);
    if (w > 0 && h > 0) {
      return Size(w.toDouble(), h.toDouble());
    }
  }
  return fallback;
}

class _WindscribeCaptchaData {
  _WindscribeCaptchaData({
    required this.token,
    required this.backgroundBytes,
    required this.sliderBytes,
    required this.top,
    required this.bgSize,
    required this.sliderSize,
  });

  final String token;
  final Uint8List backgroundBytes;
  final Uint8List sliderBytes;
  final int top;
  final Size bgSize;
  final Size sliderSize;

  double get maxSlidePx => math.max(0.0, bgSize.width - sliderSize.width);
}

class _WindscribeAddDialog extends StatefulWidget {
  const _WindscribeAddDialog({required this.core});

  final CoreController core;

  @override
  State<_WindscribeAddDialog> createState() => _WindscribeAddDialogState();
}

class _WindscribeAddDialogState extends State<_WindscribeAddDialog> {
  int _tab = 0; // 0 = Username + Password, 1 = Windscribe Session Auth Hash
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _twoFaCtrl = TextEditingController();
  final _labelCtrl = TextEditingController();
  final _sessionCtrl = TextEditingController();
  bool _need2Fa = false;
  bool _busy = false;
  String? _err;
  bool _errIsNotice = false;

  // Interactive human CAPTCHA state when Windscribe asks for slider verification
  _WindscribeCaptchaData? _captcha;
  final _sliderKey = GlobalKey();
  double _sliderNorm = 0.0;
  double? _lastPointerY;
  final List<double> _trailX = [];
  final List<double> _trailY = [];

  double _sliderCenterY() {
    final box = _sliderKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize && box.size.height > 0) {
      return box.size.height / 2.0;
    }
    return 24.0;
  }

  @override
  void dispose() {
    _userCtrl.dispose();
    _passCtrl.dispose();
    _twoFaCtrl.dispose();
    _labelCtrl.dispose();
    _sessionCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit({bool withCaptcha = false}) async {
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      final WindscribeState st;
      if (_tab == 1) {
        st = await widget.core.windscribeLogin(
          username: '',
          password: '',
          label: _labelCtrl.text.trim(),
          sessionAuthHash: _sessionCtrl.text.trim(),
        );
      } else {
        final cap = _captcha;
        final solX = withCaptcha && cap != null
            ? (_sliderNorm * cap.maxSlidePx).round().toString()
            : '';
        st = await widget.core.windscribeLogin(
          username: _userCtrl.text.trim(),
          password: _passCtrl.text,
          twoFa: _twoFaCtrl.text.trim(),
          label: _labelCtrl.text.trim(),
          captchaToken: withCaptcha ? (cap?.token ?? '') : '',
          captchaSolution: solX,
          captchaTrailX: withCaptcha ? List<double>.from(_trailX) : const [],
          captchaTrailY: withCaptcha ? List<double>.from(_trailY) : const [],
        );
      }
      if (mounted) Navigator.of(context).pop(st);
    } on CoreApiException catch (e) {
      if (mounted) {
        final code = e.body?['code'] as String? ?? '';
        if (code == 'captcha_required' && e.body?['captcha'] is Map) {
          final rawCap = (e.body!['captcha'] as Map).cast<String, Object?>();
          final bgStr = rawCap['background'] as String? ?? '';
          final slStr = rawCap['slider'] as String? ?? '';
          final tok = rawCap['token'] as String? ?? '';
          final top = (rawCap['top'] as num?)?.toInt() ?? 0;
          if (bgStr.isNotEmpty && slStr.isNotEmpty && tok.isNotEmpty) {
            try {
              final bgBytes = base64Decode(bgStr);
              final slBytes = base64Decode(slStr);
              final bgSize = readWindscribePngSize(bgBytes, const Size(274, 150));
              final slSize = readWindscribePngSize(slBytes, const Size(44, 44));
              setState(() {
                _captcha = _WindscribeCaptchaData(
                  token: tok,
                  backgroundBytes: bgBytes,
                  sliderBytes: slBytes,
                  top: top,
                  bgSize: bgSize,
                  sliderSize: slSize,
                );
                _sliderNorm = 0;
                _lastPointerY = null;
                _trailX.clear();
                _trailY.clear();
                _err = e.message;
                _errIsNotice = true;
              });
              return;
            } on FormatException {
              // Fall through to show the API error message safely.
            }
          }
        }
        final isStaleCaptcha400 =
            withCaptcha && e.statusCode == 400 && code != 'captcha_required';
        final isFa = Localizations.localeOf(context).languageCode == 'fa';
        setState(() {
          if (e.statusCode == 428 ||
              e.message.toLowerCase().contains('two-factor') ||
              e.message.toLowerCase().contains('2fa')) {
            _need2Fa = true;
          }
          if (isStaleCaptcha400) {
            // Plain HTTP 400 without a fresh captcha_required payload means
            // the submitted puzzle token/solution was rejected or expired.
            // Clear it so the next submit fetches a fresh challenge cleanly.
            _captcha = null;
            _sliderNorm = 0;
            _lastPointerY = null;
            _trailX.clear();
            _trailY.clear();
            _err = isFa
                ? '${e.message}\nبرای دریافت پازل جدید، دوباره «ذخیره و همگام‌سازی» را بزنید.'
                : '${e.message}\nTap "Save & Sync" again to request a fresh puzzle.';
          } else {
            // Preserve _captcha on transient/2FA/retry errors (e.g. HTTP 502)
            // so the user doesn't lose the puzzle unnecessarily.
            _err = e.message;
          }
          _errIsNotice = false;
        });
      }
    } on Exception catch (e) {
      if (mounted) {
        setState(() {
          _err = e.toString();
          _errIsNotice = false;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final l = AppLocalizations.of(context);
    final cap = _captcha;
    return AlertDialog(
      key: const Key('windscribe_add_dialog'),
      title: Text(
        isFa ? 'افزودن اکانت ویندسکرایب' : 'Add Windscribe Account',
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<int>(
                segments: [
                  ButtonSegment(
                    value: 0,
                    label: Text(isFa ? 'نام کاربری و رمز' : 'Login'),
                  ),
                  ButtonSegment(
                    value: 1,
                    label: Text(isFa ? 'توکن سشن ویندسکرایب' : 'Session Hash'),
                  ),
                ],
                selected: {_tab},
                onSelectionChanged: _busy
                    ? null
                    : (s) => setState(() {
                        _tab = s.first;
                        _captcha = null;
                        _sliderNorm = 0;
                        _lastPointerY = null;
                        _trailX.clear();
                        _trailY.clear();
                        _err = null;
                      }),
              ),
              if (browserSignInSupported) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  key: const Key('windscribe_web_login_btn'),
                  icon: const Icon(Icons.public_rounded, size: 18),
                  label: Text(
                    isFa
                        ? 'ورود با وب (سایت ویندسکرایب)'
                        : 'Sign in with Web (Browser)',
                  ),
                  onPressed: _busy
                      ? null
                      : () async {
                          final nav = Navigator.of(context);
                          final st = await startWindscribeBrowserSignIn(
                            context,
                            widget.core,
                            label: _labelCtrl.text.trim(),
                          );
                          if (st != null && mounted) {
                            nav.pop(st);
                          }
                        },
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _labelCtrl,
                decoration: InputDecoration(
                  labelText: isFa
                      ? 'نام دلخواه (مثلاً: اکانت رایگان ۱)'
                      : 'Nickname (optional)',
                  border: const OutlineInputBorder(),
                ),
              ),
              if (_tab == 0) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _userCtrl,
                  decoration: InputDecoration(
                    labelText: isFa
                        ? 'نام کاربری ویندسکرایب'
                        : 'Windscribe Username',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _passCtrl,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: isFa ? 'رمز عبور' : 'Password',
                    border: const OutlineInputBorder(),
                  ),
                ),
                if (_need2Fa) ...[
                  const SizedBox(height: 10),
                  TextField(
                    controller: _twoFaCtrl,
                    decoration: InputDecoration(
                      labelText: isFa ? 'کد تایید دو مرحله‌ای (2FA)' : '2FA Code',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
                if (cap != null) ...[
                  const SizedBox(height: 12),
                  Directionality(
                    key: const Key('windscribe_captcha_ltr'),
                    textDirection: TextDirection.ltr,
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final availW = box.maxWidth.isFinite
                            ? box.maxWidth
                            : cap.bgSize.width;
                        final displayW = math.min(cap.bgSize.width, availW);
                        final scale = displayW / cap.bgSize.width;
                        final displayH = cap.bgSize.height * scale;
                        final slW = cap.sliderSize.width * scale;
                        final slH = cap.sliderSize.height * scale;
                        final maxLeft = math.max(0.0, displayW - slW);
                        final maxTop = math.max(0.0, displayH - slH);
                        final sliderX = _sliderNorm * maxLeft;
                        final sliderTop = (cap.top * scale).clamp(0.0, maxTop);
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: SizedBox(
                                width: displayW,
                                height: displayH,
                                child: Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    Positioned.fill(
                                      child: Image.memory(
                                        cap.backgroundBytes,
                                        fit: BoxFit.fill,
                                        gaplessPlayback: true,
                                      ),
                                    ),
                                    Positioned(
                                      key: const Key('windscribe_captcha_piece'),
                                      left: sliderX,
                                      top: sliderTop,
                                      width: slW,
                                      height: slH,
                                      child: Image.memory(
                                        cap.sliderBytes,
                                        fit: BoxFit.fill,
                                        gaplessPlayback: true,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            SizedBox(
                              width: displayW,
                              child: Listener(
                                key: _sliderKey,
                                onPointerDown: (e) {
                                  _lastPointerY = e.localPosition.dy;
                                },
                                onPointerMove: (e) {
                                  _lastPointerY = e.localPosition.dy;
                                },
                                child: Slider(
                                  key: const Key('windscribe_captcha_slider'),
                                  value: _sliderNorm,
                                  onChanged: _busy
                                      ? null
                                      : (v) {
                                          setState(() => _sliderNorm = v);
                                          if (_trailX.length < 50) {
                                            _trailX.add(v * cap.maxSlidePx);
                                            final centerY = _sliderCenterY();
                                            final yDelta =
                                                (_lastPointerY ?? centerY) -
                                                centerY;
                                            _trailY.add(
                                              cap.top.toDouble() + yDelta,
                                            );
                                          }
                                        },
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            SizedBox(
                              width: displayW,
                              child: FilledButton.tonalIcon(
                                key: const Key('windscribe_captcha_submit_btn'),
                                onPressed: _busy
                                    ? null
                                    : () => _submit(withCaptcha: true),
                                icon: const Icon(
                                  Icons.verified_user_rounded,
                                  size: 16,
                                ),
                                label: Text(
                                  isFa
                                      ? 'تایید پازل و ورود'
                                      : 'Verify Puzzle & Sign In',
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ] else ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _sessionCtrl,
                  decoration: InputDecoration(
                    labelText: isFa
                        ? 'کد سشن ویندسکرایب (session_auth_hash)'
                        : 'Windscribe session_auth_hash',
                    hintText: 'e.g. a1b2c3d4:...',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: () => openUrl('https://windscribe.com/myaccount'),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: Text(
                      isFa
                          ? 'باز کردن حساب ویندسکرایب در مرورگر'
                          : 'Open Windscribe account in browser',
                    ),
                  ),
                ),
              ],
              if (_err != null) ...[
                const SizedBox(height: 10),
                if (_errIsNotice)
                  Builder(
                    builder: (context) {
                      final scheme = Theme.of(context).colorScheme;
                      final noticeBg = Color.alphaBlend(
                        scheme.primary.withValues(alpha: 0.12),
                        scheme.surface,
                      );
                      final noticeFg = PersianColors.ensureReadable(
                        scheme.primary,
                        noticeBg,
                      );
                      return Container(
                        key: const Key('windscribe_captcha_notice'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: noticeBg,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _err!,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: noticeFg,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      );
                    },
                  )
                else
                  Text(
                    _err!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l.cancel),
        ),
        FilledButton(
          key: const Key('windscribe_submit_btn'),
          onPressed: _busy ? null : () => _submit(withCaptcha: cap != null),
          child: _busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(isFa ? 'ذخیره و همگام‌سازی' : 'Save & Sync'),
        ),
      ],
    );
  }
}
