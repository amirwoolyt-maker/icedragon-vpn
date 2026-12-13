import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/core_controller.dart';
import '../core/models.dart';
import '../l10n/app_localizations.dart';
import '../platform.dart';
import 'qr_code.dart';
import 'widgets.dart';

/// Opens a Telegram proxy deep link cleanly on mobile (`tg://`) and converts it
/// to Telegram's universal `https://t.me/...` link on Windows where the shell
/// runner permits HTTP/HTTPS only, also copying the raw link to the clipboard.
Future<void> openTelegramDeepLink(BuildContext context, String rawLink) async {
  if (rawLink.isEmpty) return;
  await Clipboard.setData(ClipboardData(text: rawLink));
  var launchUrl = rawLink;
  if (Platform.isWindows && launchUrl.startsWith('tg://')) {
    launchUrl = launchUrl.replaceFirst('tg://', 'https://t.me/');
  }
  final ok = await openUrl(launchUrl);
  if (!context.mounted) return;
  final isFa = Localizations.localeOf(context).languageCode == 'fa';
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        ok
            ? (isFa ? 'لینک در تلگرام باز و در کلیپ‌بورد کپی شد' : 'Opened Telegram & copied link')
            : (isFa ? 'در کلیپ‌بورد کپی شد (تلگرام روی سیستم یافت نشد)' : 'Copied to clipboard'),
      ),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 2),
    ),
  );
}

/// Interactive Import Config / Link / Subscription dialog shared across Home & Settings.
Future<void> showProfileImportDialog(
  BuildContext context,
  CoreController core, {
  bool activateOnImport = false,
}) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) => _ProfileImportDialog(
      core: core,
      activateOnImport: activateOnImport,
    ),
  );
}

class _ProfileImportDialog extends StatefulWidget {
  const _ProfileImportDialog({
    required this.core,
    required this.activateOnImport,
  });

  final CoreController core;
  final bool activateOnImport;

  @override
  State<_ProfileImportDialog> createState() => _ProfileImportDialogState();
}

class _ProfileImportDialogState extends State<_ProfileImportDialog> {
  final _inputCtrl = TextEditingController();
  final _subCtrl = TextEditingController();
  bool _busy = false;
  String? _errText;

  @override
  void dispose() {
    _inputCtrl.dispose();
    _subCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    return AlertDialog(
      icon: const Icon(Icons.add_link_rounded),
      title: Text(
        isFa ? 'افزودن کانفیگ، اشتراک یا فایل' : 'Import Config, Subscription or File',
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                isFa
                    ? 'لینک‌های VLESS, VMess, Trojan, SS, Hysteria2, TUIC, SSH, WireGuard (.conf) یا OpenVPN (.ovpn) پشتیبانی می‌شوند.'
                    : 'Supports VLESS, VMess, Trojan, Shadowsocks, Hysteria2, TUIC, SSH, WireGuard (.conf), OpenVPN (.ovpn) & sing-box JSON.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _inputCtrl,
                maxLines: 4,
                decoration: InputDecoration(
                  labelText: isFa ? 'متن لینک یا کانفیگ' : 'Paste URI or Config Text',
                  hintText: 'vless://... / trojan://... / hy2://... / [Interface] ...',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () async {
                            final data = await Clipboard.getData('text/plain');
                            if (data?.text != null && data!.text!.trim().isNotEmpty) {
                              _inputCtrl.text = data.text!.trim();
                            }
                          },
                    icon: const Icon(Icons.content_paste_rounded, size: 16),
                    label: Text(isFa ? 'از کلیپ‌بورد' : 'Paste'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () async {
                            const typeGroup = XTypeGroup(
                              label: 'VPN Configs',
                              extensions: ['conf', 'ovpn', 'txt', 'json', 'ini'],
                            );
                            final file = await openFile(acceptedTypeGroups: [typeGroup]);
                            if (file != null) {
                              final bytes = await file.readAsBytes();
                              _inputCtrl.text = utf8.decode(bytes, allowMalformed: true);
                            }
                          },
                    icon: const Icon(Icons.upload_file_rounded, size: 16),
                    label: Text(isFa ? 'انتخاب فایل' : 'From File'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () async {
                            setState(() {
                              _busy = true;
                              _errText = null;
                            });
                            try {
                              final decoded = await pickAndDecodeQrImage(context, widget.core);
                              if (decoded == null || decoded.isEmpty || !mounted) return;
                              if ((decoded.startsWith('http://') || decoded.startsWith('https://')) &&
                                  !decoded.contains('\n')) {
                                _subCtrl.text = decoded;
                              } else {
                                _inputCtrl.text = decoded;
                              }
                            } on Exception catch (e) {
                              if (mounted) {
                                setState(() => _errText = e.toString());
                              }
                            } finally {
                              if (mounted) setState(() => _busy = false);
                            }
                          },
                    icon: const Icon(Icons.qr_code_scanner_rounded, size: 16),
                    label: Text(isFa ? 'اسکن QR' : 'Scan QR'),
                  ),
                ],
              ),
              const Divider(height: 24),
              TextField(
                controller: _subCtrl,
                decoration: InputDecoration(
                  labelText: isFa ? 'یا لینک اشتراک (Subscription URL)' : 'Or Subscription URL',
                  hintText: 'https://...',
                  border: const OutlineInputBorder(),
                ),
              ),
              if (_errText != null) ...[
                const SizedBox(height: 10),
                Text(
                  _errText!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(isFa ? 'بستن' : 'Cancel'),
        ),
        FilledButton(
          onPressed: _busy
              ? null
              : () async {
                  final raw = _inputCtrl.text.trim();
                  final sub = _subCtrl.text.trim();
                  if (raw.isEmpty && sub.isEmpty) return;
                  setState(() {
                    _busy = true;
                    _errText = null;
                  });
                  try {
                    if (sub.isNotEmpty) {
                      await widget.core.fetchSubscription(
                        sub,
                        activate: widget.activateOnImport,
                      );
                    } else {
                      await widget.core.importProfiles(
                        raw,
                        activate: widget.activateOnImport,
                      );
                    }
                    if (context.mounted) Navigator.pop(context);
                  } on Exception catch (e) {
                    if (mounted) {
                      setState(() {
                        _busy = false;
                        _errText = e.toString();
                      });
                    }
                  }
                },
          child: _busy
              ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(isFa ? 'افزودن' : 'Import'),
        ),
      ],
    );
  }
}

/// Settings panel for Telegram MTProto FakeTLS/dd Proxy + SOCKS5 Worker relay.
class TelegramProxySettingsPanel extends StatefulWidget {
  const TelegramProxySettingsPanel({
    super.key,
    required this.core,
    required this.config,
    required this.onSaveConfig,
  });

  final CoreController core;
  final Map<String, Object?> config;
  final Future<bool> Function(Map<List<String>, Object?>) onSaveConfig;

  @override
  State<TelegramProxySettingsPanel> createState() => _TelegramProxySettingsPanelState();
}

class _TelegramProxySettingsPanelState extends State<TelegramProxySettingsPanel> {
  TgProxyStatusView? _view;
  bool _loading = true;
  late TextEditingController _listenCtrl;
  late TextEditingController _socksCtrl;
  late TextEditingController _sniCtrl;
  late TextEditingController _workerUrlCtrl;
  late TextEditingController _workerTokCtrl;

  Map<String, Object?> get _tg =>
      (widget.config['telegram_proxy'] as Map<String, Object?>?) ?? const {};

  @override
  void initState() {
    super.initState();
    _listenCtrl = TextEditingController(text: (_tg['listen'] as String?) ?? '127.0.0.1:1443');
    _socksCtrl = TextEditingController(text: (_tg['socks_listen'] as String?) ?? '127.0.0.1:10808');
    _sniCtrl = TextEditingController(text: 'web.telegram.org');
    _workerUrlCtrl = TextEditingController(text: (_tg['cf_worker_url'] as String?) ?? '');
    _workerTokCtrl = TextEditingController(text: (_tg['cf_worker_token'] as String?) ?? '');
    _refresh();
  }

  @override
  void dispose() {
    _listenCtrl.dispose();
    _socksCtrl.dispose();
    _sniCtrl.dispose();
    _workerUrlCtrl.dispose();
    _workerTokCtrl.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final view = await widget.core.tgProxyStatus();
      if (mounted) {
        setState(() {
          _view = view;
          _loading = false;
        });
      }
    } on Exception {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final enabled = _tg['enabled'] == true || (widget.config['engine_mode'] as String?) == 'tg_proxy';
    final proxyOnly = (widget.config['engine_mode'] as String?) == 'tg_proxy';
    final mediaRescue = _tg['media_rescue'] != false;
    final port80 = _tg['allow_port80_fallback'] != false;
    final tlsSplit = _tg['use_tls_split'] != false;
    final secret = (_tg['secret'] as String?) ?? 'dd00000000000000000000000000000000';
    final isFakeTls = secret.toLowerCase().startsWith('ee');
    final stats = _view?.stats;
    final conflicts = _view?.portConflicts ?? const <PortConflictInfo>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          title: isFa ? 'پروکسی تلگرام (MTProto FakeTLS + SOCKS5)' : 'Telegram Proxy (MTProto & SOCKS5)',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: enabled,
                title: Text(isFa ? 'فعال‌سازی پروکسی داخلی تلگرام' : 'Enable Built-in Telegram Proxy'),
                subtitle: Text(
                  isFa
                      ? 'اجرای سرور MTProto محلی بر بستر WebSocket Anycast (رایگان و بدون سهمیه موزیلا)'
                      : 'Runs local MTProto WebSocket bridge over Telegram Anycast CDNs',
                ),
                onChanged: (v) async {
                  await widget.onSaveConfig({
                    ['telegram_proxy', 'enabled']: v,
                    if (!v && proxyOnly) ['engine_mode']: 'mozilla',
                  });
                  unawaited(_refresh());
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: proxyOnly,
                title: Text(isFa ? 'حالت Proxy-Only (بدون نیاز به VPN سیستم)' : 'Proxy-Only Mode (No System VPN)'),
                subtitle: Text(
                  isFa
                      ? 'فقط تلگرام را بدون فعال‌سازی VpnService و بدون نیاز به حساب موزیلا متصل می‌کند'
                      : 'Runs without Android VpnService permission and without any Mozilla account',
                ),
                onChanged: (v) async {
                  await widget.onSaveConfig({
                    ['engine_mode']: v ? 'tg_proxy' : 'mozilla',
                    ['telegram_proxy', 'enabled']: true,
                    ['telegram_proxy', 'proxy_only']: v,
                  });
                  unawaited(_refresh());
                },
              ),
              const Divider(height: 20),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: mediaRescue,
                title: Text(isFa ? 'Media Rescue (نجات و شتاب دانلود مدیا)' : 'Media Rescue Mode'),
                subtitle: Text(
                  isFa
                      ? 'اسلات‌های مجزای DC مدیا، بافر ۲۵۶ کیلوبایتی و دامنه جایگزین kws-1'
                      : 'Separate media DC warm slots, 256 KiB buffers & kws-1 shard fallback',
                ),
                onChanged: (v) => widget.onSaveConfig({['telegram_proxy', 'media_rescue']: v}),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: port80,
                title: Text(isFa ? 'پورت جایگزین HTTP 80 (در صورت فیلتر شدن 443)' : 'Port 80 Fallback alongside 443'),
                onChanged: (v) => widget.onSaveConfig({['telegram_proxy', 'allow_port80_fallback']: v}),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: tlsSplit,
                title: Text(isFa ? 'شکستن TLS (HelloSplit) برای اتصال CDN' : 'TLS HelloSplit for WebSocket CDN'),
                onChanged: (v) => widget.onSaveConfig({['telegram_proxy', 'use_tls_split']: v}),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Panel(
          title: isFa ? 'رمزگذاری Secret و لینک اتصال تلگرام' : 'FakeTLS Secret & One-Tap Connect',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                isFa
                    ? 'نوع فعلی: ${isFakeTls ? "FakeTLS (ee)" : "Obfuscated Padded (dd)"}'
                    : 'Active type: ${isFakeTls ? "FakeTLS (ee)" : "Obfuscated Padded (dd)"}',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              SelectableText(secret, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 12),
              TextField(
                controller: _sniCtrl,
                decoration: InputDecoration(
                  labelText: isFa ? 'دامنه SNI برای FakeTLS (ee)' : 'FakeTLS SNI Domain',
                  isDense: true,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () async {
                      await widget.core.generateTgSecret('ee', tlsDomain: _sniCtrl.text.trim());
                      await _refresh();
                    },
                    child: Text(isFa ? 'ساخت ee' : 'Gen ee'),
                  ),
                  OutlinedButton(
                    onPressed: () async {
                      await widget.core.generateTgSecret('dd');
                      await _refresh();
                    },
                    child: Text(isFa ? 'ساخت dd' : 'Gen dd'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: (stats?.mtprotoLink.isNotEmpty ?? false)
                        ? () => openTelegramDeepLink(context, stats!.mtprotoLink)
                        : null,
                    icon: const Icon(Icons.send_rounded, size: 18),
                    label: Text(isFa ? 'اتصال یک‌کلیکی (MTProto)' : 'Connect MTProto'),
                  ),
                  OutlinedButton.icon(
                    onPressed: (stats?.socksLink.isNotEmpty ?? false)
                        ? () => openTelegramDeepLink(context, stats!.socksLink)
                        : null,
                    icon: const Icon(Icons.call_rounded, size: 18),
                    label: Text(isFa ? 'اتصال SOCKS5 (تماس)' : 'Connect SOCKS5'),
                  ),
                  OutlinedButton.icon(
                    onPressed: (stats?.mtprotoLink.isNotEmpty ?? false)
                        ? () => showQrShareDialog(
                              context,
                              title: isFa ? 'بارکد QR پروکسی تلگرام' : 'Telegram Proxy QR',
                              payload: stats!.mtprotoLink,
                              subtitle: isFa
                                  ? 'با دوربین یا تلگرام گوشی دیگر اسکن کنید'
                                  : 'Scan with another phone to connect Telegram',
                            )
                        : null,
                    icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                    label: Text(isFa ? 'نمایش QR' : 'QR Code'),
                  ),
                ],
              ),
              if (stats != null) ...[
                const SizedBox(height: 10),
                Text(
                  isFa
                      ? 'وضعیت: ${stats.running ? "فعال" : "خاموش"} · اتصالات: ${stats.totalConns} · Media Rescue: ${stats.mediaRescueHits}'
                      : 'Status: ${stats.running ? "Running" : "Stopped"} · Total Conns: ${stats.totalConns} · Media Rescue Hits: ${stats.mediaRescueHits}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        Panel(
          title: isFa ? 'پورت‌ها، Cloudflare Worker و اسکن تداخل' : 'Ports, Worker Uplink & Conflict Check',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _listenCtrl,
                      decoration: InputDecoration(
                        labelText: isFa ? 'آدرس MTProto' : 'MTProto Listen',
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _socksCtrl,
                      decoration: InputDecoration(
                        labelText: isFa ? 'آدرس SOCKS5 تلگرام' : 'TG SOCKS5 Listen',
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _workerUrlCtrl,
                decoration: InputDecoration(
                  labelText: isFa ? 'آدرس Cloudflare Worker (اختیاری برای تماس SOCKS5)' : 'Cloudflare Worker URL (Optional)',
                  hintText: 'https://my-worker.workers.dev',
                  isDense: true,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _workerTokCtrl,
                decoration: InputDecoration(
                  labelText: isFa ? 'توکن احراز هویت Worker (اختیاری)' : 'Worker Auth Token (Optional)',
                  isDense: true,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: () async {
                      await widget.onSaveConfig({
                        ['telegram_proxy', 'listen']: _listenCtrl.text.trim(),
                        ['telegram_proxy', 'socks_listen']: _socksCtrl.text.trim(),
                        ['telegram_proxy', 'cf_worker_url']: _workerUrlCtrl.text.trim(),
                        ['telegram_proxy', 'cf_worker_token']: _workerTokCtrl.text.trim(),
                      });
                      await _refresh();
                    },
                    child: Text(isFa ? 'ذخیره تنظیمات پروکسی' : 'Save Proxy Ports & Worker'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _loading ? null : _refresh,
                    icon: const Icon(Icons.radar_rounded, size: 16),
                    label: Text(isFa ? 'بررسی تداخل پورت' : 'Scan Ports'),
                  ),
                ],
              ),
              if (conflicts.isNotEmpty) ...[
                const SizedBox(height: 10),
                for (final c in conflicts)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      c.occupied ? Icons.warning_amber_rounded : Icons.check_circle_outline_rounded,
                      color: c.occupied ? StatusColors.busy : StatusColors.good,
                      size: 18,
                    ),
                    title: Text('${c.label} (${c.host}:${c.port})'),
                    subtitle: Text(
                      c.occupied
                          ? (isFa ? 'اشغال شده (${c.protocol})' : 'Occupied (${c.protocol})')
                          : (isFa ? 'آزاد و آماده' : 'Available'),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Settings panel managing V2Ray, WireGuard, WARP, OpenVPN & SSH profiles.
class ProtocolsSettingsPanel extends StatefulWidget {
  const ProtocolsSettingsPanel({
    super.key,
    required this.core,
    required this.config,
    required this.onSaveConfig,
  });

  final CoreController core;
  final Map<String, Object?> config;
  final Future<bool> Function(Map<List<String>, Object?>) onSaveConfig;

  @override
  State<ProtocolsSettingsPanel> createState() => _ProtocolsSettingsPanelState();
}

class _ProtocolsSettingsPanelState extends State<ProtocolsSettingsPanel> {
  ProfileList? _list;
  bool _busy = false;
  final _warpLicCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _warpLicCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final list = await widget.core.listProfiles();
      if (mounted) setState(() => _list = list);
    } on Exception {
      // Poller handles offline core state.
    }
  }

  @override
  Widget build(BuildContext context) {
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final mode = _list?.engineMode ?? (widget.config['engine_mode'] as String? ?? 'mozilla');
    final profiles = _list?.profiles ?? const <VpnProfile>[];
    final activeId = _list?.activeProfileId ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          title: isFa ? 'موتور فعال شبکه' : 'Active VPN Engine Mode',
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: Text(isFa ? 'موزیلا VPN' : 'Mozilla VPN'),
                selected: mode == 'mozilla' || mode.isEmpty,
                onSelected: (_) async {
                  await widget.core.activateProfile('', engineMode: 'mozilla');
                  await _load();
                },
              ),
              ChoiceChip(
                label: Text(isFa ? 'V2Ray / چندپروتکله' : 'V2Ray & Other VPNs'),
                selected: mode == 'profiles',
                onSelected: (_) async {
                  await widget.core.activateProfile(activeId, engineMode: 'profiles');
                  await _load();
                },
              ),
              ChoiceChip(
                label: Text(isFa ? 'فقط پروکسی تلگرام' : 'Telegram Proxy Only'),
                selected: mode == 'tg_proxy',
                onSelected: (_) async {
                  await widget.core.activateProfile('', engineMode: 'tg_proxy');
                  await _load();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Panel(
          title: isFa ? 'مدیریت سرورها و WARP' : 'Servers, Subscriptions & Cloudflare WARP',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: _busy
                        ? null
                        : () async {
                            await showProfileImportDialog(context, widget.core, activateOnImport: true);
                            await _load();
                          },
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: Text(isFa ? 'افزودن کانفیگ / اشتراک' : 'Import Link / File / Sub'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy || profiles.isEmpty
                        ? null
                        : () async {
                            setState(() => _busy = true);
                            try {
                              await runShowingErrors(
                                context,
                                () => widget.core.pingProfiles(autoSelect: true),
                              );
                              await _load();
                            } finally {
                              if (mounted) setState(() => _busy = false);
                            }
                          },
                    icon: const Icon(Icons.speed_rounded, size: 18),
                    label: Text(isFa ? 'پینگ و انتخاب سریع‌ترین' : 'Ping & Select Fastest'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _warpLicCtrl,
                      decoration: InputDecoration(
                        labelText: isFa ? 'کلید WARP+ (اختیاری)' : 'WARP+ License Key (Optional)',
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    onPressed: _busy
                        ? null
                        : () async {
                            final messenger = ScaffoldMessenger.of(context);
                            setState(() => _busy = true);
                            try {
                              final ok = await runShowingErrors(
                                context,
                                () => widget.core.registerWarp(
                                  licenseKey: _warpLicCtrl.text.trim(),
                                  activate: true,
                                ),
                              );
                              if (ok && mounted) {
                                messenger.showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      isFa
                                          ? 'اکانت WARP با موفقیت ساخته و فعال شد'
                                          : 'Cloudflare WARP created & activated',
                                    ),
                                  ),
                                );
                              }
                              await _load();
                            } finally {
                              if (mounted) setState(() => _busy = false);
                            }
                          },
                    icon: const Icon(Icons.cloud_done_rounded, size: 18),
                    label: Text(isFa ? 'ساخت WARP رایگان' : 'Create WARP'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () async {
                        final messenger = ScaffoldMessenger.of(context);
                        setState(() => _busy = true);
                        try {
                          final ok = await runShowingErrors(
                            context,
                            () => widget.core.registerWarp(
                              licenseKey: _warpLicCtrl.text.trim(),
                              activate: true,
                              mode: 'masque',
                            ),
                          );
                          if (ok && mounted) {
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(
                                  isFa
                                      ? 'اکانت WARP MASQUE (HTTP/3) ساخته و فعال شد'
                                      : 'Cloudflare MASQUE (HTTP/3) created & activated',
                                ),
                              ),
                            );
                          }
                          await _load();
                        } finally {
                          if (mounted) setState(() => _busy = false);
                        }
                      },
                icon: const Icon(Icons.bolt_rounded, size: 18),
                label: Text(isFa ? 'ساخت WARP MASQUE (ضدفیلتر HTTP/3)' : 'Create WARP MASQUE (HTTP/3)'),
              ),
              const SizedBox(height: 12),
              if (profiles.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    isFa
                        ? 'هنوز سروری اضافه نشده. لینک VLESS / VMess / Trojan / SS / Hysteria2 / TUIC / WG / .ovpn / SSH را وارد کنید.'
                        : 'No servers yet. Import VLESS, VMess, Trojan, SS, Hysteria2, TUIC, SSH, WireGuard, or OpenVPN configs.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                )
              else
                for (final p in profiles) ...[
                  const Divider(height: 1),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: ProfileFlagBadge(
                      countryCode: p.countryCode,
                      name: p.name,
                      protocol: p.protocol,
                      width: 34,
                    ),
                    title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${p.protocol.toUpperCase()} · ${p.server}:${p.port}${p.latencyMs > 0 ? " · ${p.latencyMs}ms" : ""}',
                        ),
                        if (p.capabilityNote.isNotEmpty)
                          Text(
                            p.capabilityNote,
                            style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.tertiary),
                          ),
                      ],
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (p.rawUri.isNotEmpty) ...[
                          IconButton(
                            tooltip: isFa ? 'نمایش QR' : 'QR Code',
                            icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                            onPressed: () => showQrShareDialog(
                              context,
                              title: p.name,
                              payload: p.rawUri,
                              subtitle: '${p.protocol.toUpperCase()} · ${p.server}:${p.port}',
                            ),
                          ),
                          IconButton(
                            tooltip: isFa ? 'کپی لینک' : 'Copy URI',
                            icon: const Icon(Icons.copy_rounded, size: 18),
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: p.rawUri));
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(AppLocalizations.of(context).saved)),
                              );
                            },
                          ),
                        ],
                        IconButton(
                          tooltip: isFa ? 'حذف' : 'Delete',
                          icon: const Icon(Icons.delete_outline_rounded, size: 18),
                          onPressed: () async {
                            await runShowingErrors(
                              context,
                              () => widget.core.deleteProfile(p.id),
                            );
                            await _load();
                          },
                        ),
                      ],
                    ),
                    onTap: () async {
                      await runShowingErrors(
                        context,
                        () => widget.core.activateProfile(p.id, engineMode: 'profiles'),
                      );
                      await _load();
                    },
                  ),
                ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Auto-Pilot Network Calibration & SmartDNS Preset Switcher panel.
class AutoPilotSmartDnsPanel extends StatefulWidget {
  const AutoPilotSmartDnsPanel({
    super.key,
    required this.core,
    required this.config,
    required this.onSaveConfig,
  });

  final CoreController core;
  final Map<String, Object?> config;
  final Future<bool> Function(Map<List<String>, Object?>) onSaveConfig;

  @override
  State<AutoPilotSmartDnsPanel> createState() => _AutoPilotSmartDnsPanelState();
}

class _AutoPilotSmartDnsPanelState extends State<AutoPilotSmartDnsPanel> {
  AutoPilotReport? _report;
  SmartDnsState? _dnsState;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _loadDns();
  }

  Future<void> _loadDns() async {
    try {
      final st = await widget.core.getSmartDns();
      if (mounted) setState(() => _dnsState = st);
    } on Exception {
      // Ignore if offline.
    }
  }

  @override
  Widget build(BuildContext context) {
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final autoPilot = widget.config['autopilot_enabled'] == true;
    final presets = _dnsState?.presets ?? const <SmartDnsPreset>[];
    final activePreset = _dnsState?.activePreset ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          title: isFa ? 'کالیبراسیون خودکار شبکه (Auto-Pilot)' : 'Network Auto-Pilot Calibration',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: autoPilot,
                title: Text(isFa ? 'اتوپایلت هوشمند در تغییر شبکه' : 'Smart Auto-Pilot Calibration'),
                subtitle: Text(
                  isFa
                      ? 'بررسی همزمان HelloSplit، پورت 80/443، CDN تلگرام و سریع‌ترین DoH'
                      : 'Multi-probe testing of HelloSplit, ports 80/443, Telegram CDN & fastest DoH',
                ),
                onChanged: (v) => widget.onSaveConfig({['autopilot_enabled']: v}),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: _running
                        ? null
                        : () async {
                            setState(() => _running = true);
                            try {
                              await runShowingErrors(context, () async {
                                final rep = await widget.core.runAutoPilot(apply: false);
                                if (mounted) setState(() => _report = rep);
                              });
                            } finally {
                              if (mounted) setState(() => _running = false);
                            }
                          },
                    icon: _running
                        ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.auto_mode_rounded, size: 18),
                    label: Text(isFa ? 'شروع تست Auto-Pilot' : 'Run Auto-Pilot'),
                  ),
                  if (_report != null)
                    OutlinedButton.icon(
                      onPressed: _running
                          ? null
                          : () async {
                              setState(() => _running = true);
                              try {
                                await runShowingErrors(context, () async {
                                  final rep = await widget.core.runAutoPilot(apply: true);
                                  if (mounted) setState(() => _report = rep);
                                });
                              } finally {
                                if (mounted) setState(() => _running = false);
                              }
                            },
                      icon: const Icon(Icons.done_all_rounded, size: 18),
                      label: Text(isFa ? 'اعمال بهترین تنظیمات' : 'Apply Recommended'),
                    ),
                ],
              ),
              if (_report != null) ...[
                const SizedBox(height: 12),
                Text(_report!.summary, style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Text(
                  'HelloSplit: ${_report!.recommendedHelloSplit} · Port: ${_report!.recommendedPort} · TG CDN: ${_report!.telegramCdnReachable ? "OK" : "Blocked"}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                for (final c in _report!.checks)
                  Row(
                    children: [
                      Icon(
                        c.ok ? Icons.check_circle_outline : Icons.cancel_outlined,
                        size: 16,
                        color: c.ok ? StatusColors.good : StatusColors.bad,
                      ),
                      const SizedBox(width: 6),
                      Expanded(child: Text(c.name, style: Theme.of(context).textTheme.bodySmall)),
                      if (c.latencyMs > 0)
                        Text('${c.latencyMs}ms', style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        Panel(
          title: 'SmartDNS Presets',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final preset in presets)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    preset.id == activePreset
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: preset.id == activePreset
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  title: Text(preset.name),
                  subtitle: Text(preset.description),
                  onTap: () async {
                    await widget.core.applySmartDns(preset.id);
                    await _loadDns();
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }
}
