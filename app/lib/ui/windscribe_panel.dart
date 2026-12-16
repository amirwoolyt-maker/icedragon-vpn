import 'package:flutter/material.dart';

import '../app_settings.dart';
import '../core/core_api.dart';
import '../core/core_controller.dart';
import '../core/models.dart';
import '../l10n/app_localizations.dart';
import 'achaemenid_symbols.dart';
import 'persian_theme_widgets.dart';
import 'widgets.dart';

/// Unlimited Windscribe multi-account management card allowing users to add
/// any number of their own Free or Pro Windscribe accounts and switch active
/// accounts in one click (no artificial app-side account cap).
class WindscribeAccountsSection extends StatefulWidget {
  const WindscribeAccountsSection({
    super.key,
    required this.core,
    required this.settings,
    this.onChanged,
  });

  final CoreController core;
  final AppSettings settings;
  final Future<void> Function()? onChanged;

  @override
  State<WindscribeAccountsSection> createState() =>
      _WindscribeAccountsSectionState();
}

class _WindscribeAccountsSectionState extends State<WindscribeAccountsSection> {
  WindscribeState? _state;
  bool _loading = true;
  bool _busy = false;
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

  Future<void> _activate(WindscribeAccountInfo acc) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyId = acc.id;
    });
    try {
      final st = await widget.core.windscribeActivate(acc.id);
      if (st.profiles.isNotEmpty) {
        final wsProf = st.profiles.cast<VpnProfile?>().firstWhere(
          (p) => p != null && p.source.toLowerCase() == 'windscribe',
          orElse: () => null,
        );
        if (wsProf != null) {
          widget.settings.update(
            homeConnectionMode: 'vpn',
            stagedVpnEngine: 'profiles',
            stagedProfileId: wsProf.id,
            stagedProfileName: wsProf.name,
            stagedProfileProtocol: wsProf.protocol,
            stagedProfileCountryCode: wsProf.countryCode,
            stagedProfileLatencyMs: wsProf.latencyMs,
          );
        }
      }
      await _notifyChanged(st);
      if (mounted) {
        final isFa = Localizations.localeOf(context).languageCode == 'fa';
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                isFa
                    ? 'اکانت «${acc.displayName}» فعال شد (${st.addedNodes} سرور آماده)'
                    : 'Switched to Windscribe "${acc.displayName}" (${st.addedNodes} nodes)',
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

    return Card(
      key: const Key('windscribe_accounts_section'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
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
                      Text(
                        isFa
                            ? 'حساب‌های ویندسکرایب (نامحدود · رایگان و Pro)'
                            : 'Windscribe Accounts (Unlimited Free & Pro)',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        isFa
                            ? 'بدون محدودیت هر تعداد اکانت شخصی اضافه کنید و با یک کلیک جابه‌جا شوید.'
                            : 'Save as many Windscribe Free or Pro accounts as you want and switch with 1 click.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  key: const Key('windscribe_add_account_btn'),
                  onPressed: _busy
                      ? null
                      : () async {
                          final next = await showWindscribeAddAccountDialog(
                            context,
                            widget.core,
                          );
                          if (next != null) {
                            await _notifyChanged(next);
                          }
                        },
                  icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                  label: Text(isFa ? 'افزودن اکانت' : 'Add Account'),
                ),
              ],
            ),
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
                      ? 'هنوز اکانت ویندسکرایب اضافه نکرده‌اید. دکمه «افزودن اکانت» را بزنید تا با نام کاربری و رمز یا فایل کانفیگ ویندسکرایب وارد شوید.'
                      : 'No Windscribe accounts added yet. Tap Add Account to sign in or import a Windscribe WireGuard/OpenVPN config.',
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
              Row(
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
                          '$quotaLabel · ${account.nodeCount} ${isFa ? "سرور" : "servers"}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (busy)
                    const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else ...[
                    if (!active)
                      FilledButton.tonal(
                        key: Key('windscribe_switch_${account.id}'),
                        onPressed: onActivate,
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        child: Text(isFa ? 'فعال‌سازی' : 'Switch'),
                      ),
                    if (onRefresh != null)
                      IconButton(
                        tooltip: isFa ? 'به‌روزرسانی حجم و سرورها' : 'Refresh',
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        onPressed: onRefresh,
                      ),
                    IconButton(
                      tooltip: deleteLabel,
                      icon: const Icon(Icons.delete_outline_rounded, size: 18),
                      onPressed: onDelete,
                    ),
                  ],
                ],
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

/// Opens a clean dialog letting the user sign into any existing Windscribe account
/// (with optional 2FA) OR import official Windscribe WireGuard/OpenVPN credentials.
Future<WindscribeState?> showWindscribeAddAccountDialog(
  BuildContext context,
  CoreController core,
) async {
  return showDialog<WindscribeState>(
    context: context,
    builder: (ctx) => _WindscribeAddDialog(core: core),
  );
}

class _WindscribeAddDialog extends StatefulWidget {
  const _WindscribeAddDialog({required this.core});

  final CoreController core;

  @override
  State<_WindscribeAddDialog> createState() => _WindscribeAddDialogState();
}

class _WindscribeAddDialogState extends State<_WindscribeAddDialog> {
  int _tab = 0; // 0 = Username + Password, 1 = Official WireGuard/OVPN config
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _twoFaCtrl = TextEditingController();
  final _labelCtrl = TextEditingController();
  final _cfgCtrl = TextEditingController();
  bool _isPro = false;
  bool _need2Fa = false;
  bool _busy = false;
  String? _err;

  @override
  void dispose() {
    _userCtrl.dispose();
    _passCtrl.dispose();
    _twoFaCtrl.dispose();
    _labelCtrl.dispose();
    _cfgCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      final WindscribeState st;
      if (_tab == 0) {
        st = await widget.core.windscribeLogin(
          username: _userCtrl.text.trim(),
          password: _passCtrl.text,
          twoFa: _twoFaCtrl.text.trim(),
          label: _labelCtrl.text.trim(),
        );
      } else {
        st = await widget.core.windscribeImportConfig(
          label: _labelCtrl.text.trim().isNotEmpty
              ? _labelCtrl.text.trim()
              : _userCtrl.text.trim(),
          username: _userCtrl.text.trim(),
          configText: _cfgCtrl.text.trim(),
          isPremium: _isPro,
        );
      }
      if (mounted) Navigator.of(context).pop(st);
    } on CoreApiException catch (e) {
      if (mounted) {
        setState(() {
          if (e.statusCode == 428 ||
              e.message.toLowerCase().contains('two-factor') ||
              e.message.toLowerCase().contains('2fa')) {
            _need2Fa = true;
          }
          _err = e.message;
        });
      }
    } on Exception catch (e) {
      if (mounted) setState(() => _err = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final l = AppLocalizations.of(context);
    return AlertDialog(
      key: const Key('windscribe_add_dialog'),
      title: Text(
        isFa ? 'افزودن اکانت ویندسکرایب' : 'Add Windscribe Account',
      ),
      content: SizedBox(
        width: 440,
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
                    label: Text(isFa ? 'فایل / متن کانفیگ' : 'Config Import'),
                  ),
                ],
                selected: {_tab},
                onSelectionChanged: _busy
                    ? null
                    : (s) => setState(() {
                        _tab = s.first;
                        _err = null;
                      }),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _labelCtrl,
                decoration: InputDecoration(
                  labelText: isFa
                      ? 'نام دلخواه (مثلاً: اکانت ۱ یا پرو کار)'
                      : 'Nickname (optional)',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _userCtrl,
                decoration: InputDecoration(
                  labelText: isFa
                      ? (_tab == 0
                            ? 'نام کاربری ویندسکرایب'
                            : 'نام کاربری (اختیاری)')
                      : 'Windscribe Username',
                  border: const OutlineInputBorder(),
                ),
              ),
              if (_tab == 0) ...[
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
              ] else ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _cfgCtrl,
                  minLines: 4,
                  maxLines: 7,
                  decoration: InputDecoration(
                    labelText: isFa
                        ? 'متن کانفیگ رسمی WireGuard یا OpenVPN ویندسکرایب'
                        : 'Windscribe WireGuard (.conf) or .ovpn text',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _isPro,
                  onChanged: _busy ? null : (v) => setState(() => _isPro = v),
                  title: Text(
                    isFa ? 'این اکانت Pro است (نامحدود)' : 'Pro Account (Unlimited)',
                  ),
                ),
              ],
              if (_err != null) ...[
                const SizedBox(height: 10),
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
          onPressed: _busy ? null : _submit,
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
