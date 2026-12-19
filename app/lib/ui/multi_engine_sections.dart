import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_settings.dart';
import '../core/core_controller.dart';
import '../core/models.dart';
import '../l10n/app_localizations.dart';
import '../platform.dart';
import 'achaemenid_symbols.dart';
import 'pro_page.dart';
import 'qr_code.dart';
import 'widgets.dart';

/// Opens a Telegram proxy deep link directly in native Telegram (`tg://proxy` / `tg://socks`),
/// copying the link first so the user can also paste it into Telegram if no OS handler is registered.
/// Avoids opening `https://t.me/proxy` in a browser where Telegram Web reports "Unsupported".
Future<void> openTelegramDeepLink(BuildContext context, String rawLink) async {
  if (rawLink.isEmpty) return;
  await Clipboard.setData(ClipboardData(text: rawLink));
  final ok = await openUrl(rawLink);
  if (!context.mounted) return;
  final isFa = Localizations.localeOf(context).languageCode == 'fa';
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        ok
            ? (isFa
                  ? 'درخواست باز کردن تلگرام ارسال و لینک کپی شد'
                  : 'Opened Telegram & copied link')
            : (isFa
                  ? 'لینک کپی شد. آن را در تلگرام دسکتاپ یا موبایل (نه نسخه وب) باز یا پیست کنید.'
                  : 'Link copied. Paste/open it in native Telegram Desktop or Mobile (not Telegram Web).'),
      ),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 3),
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
                            final data = await Clipboard.getData(Clipboard.kTextPlain);
                            final text = data?.text?.trim() ?? '';
                            if (!mounted) return;
                            if (text.isEmpty) {
                              setState(() {
                                _errText = isFa
                                    ? 'کلیپ‌بورد خالی است یا متن معتبری کپی نشده است.'
                                    : 'Clipboard is empty.';
                              });
                              return;
                            }
                            final lower = text.toLowerCase();
                            final isSingleSub = !text.contains('\n') &&
                                !text.contains('\r') &&
                                (lower.startsWith('http://') || lower.startsWith('https://'));
                            setState(() {
                              _errText = null;
                              if (isSingleSub) {
                                _subCtrl.text = text;
                                _inputCtrl.clear();
                              } else {
                                _inputCtrl.text = text;
                              }
                            });
                          },
                    icon: const Icon(Icons.content_paste_rounded, size: 16),
                    label: Text(isFa ? 'از کلیپ‌بورد' : 'Paste'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () async {
                            try {
                              // Android SAF hides custom extensions like .ovpn / .conf
                              // when passed via XTypeGroup(extensions: ...).
                              final XFile? file = (Platform.isAndroid || Platform.isIOS)
                                  ? await openFile()
                                  : await openFile(
                                      acceptedTypeGroups: const [
                                        XTypeGroup(
                                          label: 'VPN Configs',
                                          extensions: [
                                            'ovpn',
                                            'conf',
                                            'txt',
                                            'json',
                                            'ini',
                                            'OVPN',
                                            'CONF',
                                          ],
                                          uniformTypeIdentifiers: [
                                            'public.data',
                                            'public.text',
                                            'public.plain-text',
                                          ],
                                        ),
                                        XTypeGroup(label: 'All Files'),
                                      ],
                                    );
                              if (file != null && mounted) {
                                final bytes = await file.readAsBytes();
                                final text = utf8
                                    .decode(bytes, allowMalformed: true)
                                    .replaceFirst('\uFEFF', '');
                                setState(() {
                                  _errText = null;
                                  _inputCtrl.text = text;
                                });
                              }
                            } on Exception catch (e) {
                              if (mounted) {
                                setState(() => _errText = e.toString());
                              }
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
                    final rawLower = raw.toLowerCase();
                    final looksLikeSubUrl = !raw.contains('\n') &&
                        !raw.contains('\r') &&
                        (rawLower.startsWith('http://') || rawLower.startsWith('https://'));
                    if (sub.isNotEmpty) {
                      await widget.core.fetchSubscription(
                        sub,
                        activate: widget.activateOnImport,
                      );
                    } else if (looksLikeSubUrl) {
                      await widget.core.fetchSubscription(
                        raw,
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
    this.settings,
  });

  final CoreController core;
  final Map<String, Object?> config;
  final Future<bool> Function(Map<List<String>, Object?>) onSaveConfig;
  final AppSettings? settings;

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
    _sniCtrl = TextEditingController(text: 'cloudflare.com');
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
    final liveSecret = (_view?.config['secret'] as String?)?.trim() ?? '';
    final cfgSecret = (_tg['secret'] as String?)?.trim() ?? '';
    final rawSecret = liveSecret.isNotEmpty ? liveSecret : cfgSecret;
    final isPlaceholderSecret =
        rawSecret.isEmpty ||
        rawSecret.toLowerCase() == 'dd00000000000000000000000000000000';
    final secret = isPlaceholderSecret ? '' : rawSecret;
    final isFakeTls = secret.toLowerCase().startsWith('ee');
    final stats = _view?.stats;
    final conflicts = _view?.portConflicts ?? const <PortConflictInfo>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          title: isFa ? 'پروکسی تلگرام (MTProto FakeTLS + SOCKS5)' : 'Telegram Proxy (MTProto & SOCKS5)',
          symbol: AchaemenidSymbol.simurgh,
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
          symbol: AchaemenidSymbol.cuneiform,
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
                      final count = _view?.proxies
                              .where((e) => e.kind != 'socks5')
                              .length ??
                          (secret.isNotEmpty ? 1 : 0);
                      if (!await ensureFreeTgProxyCreateQuota(
                        context,
                        widget.settings,
                        core: widget.core,
                        existingCount: count,
                      )) {
                        return;
                      }
                      if (!context.mounted) return;
                      await runShowingErrors(context, () async {
                        await widget.core.generateTgSecret(
                          'ee',
                          tlsDomain: _sniCtrl.text.trim(),
                        );
                        await widget.core.refresh();
                        await _refresh();
                      });
                    },
                    child: Text(isFa ? 'ساخت ee' : 'Gen ee'),
                  ),
                  OutlinedButton(
                    onPressed: () async {
                      final count = _view?.proxies
                              .where((e) => e.kind != 'socks5')
                              .length ??
                          (secret.isNotEmpty ? 1 : 0);
                      if (!await ensureFreeTgProxyCreateQuota(
                        context,
                        widget.settings,
                        core: widget.core,
                        existingCount: count,
                      )) {
                        return;
                      }
                      if (!context.mounted) return;
                      await runShowingErrors(context, () async {
                        await widget.core.generateTgSecret('dd');
                        await widget.core.refresh();
                        await _refresh();
                      });
                    },
                    child: Text(isFa ? 'ساخت dd' : 'Gen dd'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Builder(
                builder: (context) {
                  String normalizeHost(String h) {
                    final t = h.trim();
                    if (t.isEmpty || t == '0.0.0.0' || t == '::' || t == '[::]') {
                      return '127.0.0.1';
                    }
                    return t;
                  }
                  (String, String) splitHostPort(String raw, String defPort) {
                    final s = raw.trim();
                    final idx = s.lastIndexOf(':');
                    if (idx > 0 && !s.substring(idx + 1).contains(']')) {
                      return (normalizeHost(s.substring(0, idx)), s.substring(idx + 1));
                    }
                    return (normalizeHost(s), defPort);
                  }
                  final hostPort = _listenCtrl.text.trim().isNotEmpty
                      ? _listenCtrl.text.trim()
                      : '127.0.0.1:1443';
                  final (host, port) = splitHostPort(hostPort, '1443');
                  final fallbackMt = secret.isNotEmpty
                      ? 'tg://proxy?server=$host&port=$port&secret=$secret'
                      : '';
                  final (sHost, sPort) = splitHostPort(_socksCtrl.text, '10808');
                  final fallbackSocks = 'tg://socks?server=$sHost&port=$sPort';
                  final effectiveMt = (stats?.mtprotoLink.isNotEmpty ?? false) ? stats!.mtprotoLink : fallbackMt;
                  final effectiveTme = (stats?.tmeLink.isNotEmpty ?? false)
                      ? stats!.tmeLink
                      : (effectiveMt.startsWith('tg://')
                            ? effectiveMt.replaceFirst('tg://', 'https://t.me/')
                            : '');
                  final effectiveSocks = (stats?.socksLink.isNotEmpty ?? false) ? stats!.socksLink : fallbackSocks;
                  final running = stats?.running ?? false;

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (effectiveMt.isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Theme.of(context).colorScheme.outline),
                          ),
                          child: SelectableText(
                            effectiveMt,
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                      OutlinedButton.icon(
                        onPressed: () async {
                          await widget.onSaveConfig({
                            ['engine_mode']: 'tg_proxy',
                            ['telegram_proxy', 'enabled']: true,
                            ['telegram_proxy', 'proxy_only']: true,
                          });
                          await _refresh();
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context)
                            ..hideCurrentSnackBar()
                            ..showSnackBar(
                              SnackBar(
                                content: Text(
                                  isFa
                                      ? 'حالت پروکسی تلگرام آماده شد — اتصال/قطع فقط با دکمه پاور صفحه اصلی انجام می‌شود'
                                      : 'Telegram Proxy staged — use the main Power button on Home to connect or disconnect',
                                ),
                                behavior: SnackBarBehavior.floating,
                              ),
                            );
                        },
                        icon: const Icon(Icons.bookmark_added_outlined, size: 18),
                        label: Text(
                          running
                              ? (isFa ? 'پروکسی تلگرام متصل است (از صفحه اصلی قطع کنید)' : 'Telegram Proxy Active (Use Home Power to Disconnect)')
                              : (isFa ? 'آماده‌سازی پروکسی تلگرام (اتصال با دکمه پاور)' : 'Stage Telegram Proxy (Connect on Home)'),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: effectiveMt.isEmpty
                                ? null
                                : () async {
                              if (!running) {
                                await Clipboard.setData(ClipboardData(text: effectiveMt));
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      isFa
                                          ? 'لینک MTProto کپی شد. ابتدا پروکسی را با دکمه پاور صفحه اصلی روشن کنید.'
                                          : 'MTProto link copied. Turn on Proxy via the Home Power button first.',
                                    ),
                                    behavior: SnackBarBehavior.floating,
                                  ),
                                );
                                return;
                              }
                              await openTelegramDeepLink(context, effectiveMt);
                            },
                            icon: const Icon(Icons.send_rounded, size: 18),
                            label: Text(isFa ? 'باز کردن در تلگرام (MTProto)' : 'Connect MTProto'),
                          ),
                          if (effectiveTme.isNotEmpty)
                            OutlinedButton.icon(
                              onPressed: () async {
                                await Clipboard.setData(ClipboardData(text: effectiveTme));
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      isFa
                                          ? 'لینک قابل کلیک https://t.me/proxy کپی شد'
                                          : 'Copied https://t.me/proxy link',
                                    ),
                                    behavior: SnackBarBehavior.floating,
                                  ),
                                );
                              },
                              icon: const Icon(Icons.link_rounded, size: 18),
                              label: Text(isFa ? 'کپی لینک t.me' : 'Copy t.me Link'),
                            ),
                          OutlinedButton.icon(
                            onPressed: () async {
                              if (!running) {
                                await Clipboard.setData(ClipboardData(text: effectiveSocks));
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      isFa
                                          ? 'لینک SOCKS5 کپی شد. ابتدا پروکسی را با دکمه پاور صفحه اصلی روشن کنید.'
                                          : 'SOCKS5 link copied. Turn on Proxy via the Home Power button first.',
                                    ),
                                    behavior: SnackBarBehavior.floating,
                                  ),
                                );
                                return;
                              }
                              await openTelegramDeepLink(context, effectiveSocks);
                            },
                            icon: const Icon(Icons.call_rounded, size: 18),
                            label: Text(isFa ? 'اتصال SOCKS5 (تماس)' : 'Connect SOCKS5'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () async {
                              await Clipboard.setData(ClipboardData(text: effectiveMt));
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(isFa ? 'لینک پروکسی در کلیپ‌بورد کپی شد' : 'Proxy link copied'),
                                  behavior: SnackBarBehavior.floating,
                                ),
                              );
                            },
                            icon: const Icon(Icons.copy_rounded, size: 18),
                            label: Text(isFa ? 'کپی لینک' : 'Copy'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => showQrShareDialog(
                              context,
                              title: isFa ? 'بارکد QR پروکسی تلگرام' : 'Telegram Proxy QR',
                              payload: effectiveMt,
                              subtitle: isFa
                                  ? 'با دوربین یا تلگرام گوشی دیگر اسکن کنید'
                                  : 'Scan with another phone to connect Telegram',
                            ),
                            icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                            label: Text(isFa ? 'نمایش QR' : 'QR Code'),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
              if (stats != null) ...[
                const SizedBox(height: 10),
                Text(
                  isFa
                      ? 'وضعیت: ${stats.running ? "فعال" : "خاموش"} · اتصالات: ${stats.totalConns} · Media Rescue: ${stats.mediaRescueHits}'
                      : 'Status: ${stats.running ? "Running" : "Stopped"} · Total Conns: ${stats.totalConns} · Media Rescue Hits: ${stats.mediaRescueHits}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (stats.lastError.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    stats.lastError,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        Panel(
          title: isFa ? 'پورت‌ها، Cloudflare Worker و اسکن تداخل' : 'Ports, Worker Uplink & Conflict Check',
          symbol: AchaemenidSymbol.column,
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
                  labelText: isFa
                      ? 'آدرس Cloudflare Worker (اختیاری برای MTProto و تماس SOCKS5)'
                      : 'Cloudflare Worker URL (Optional for MTProto & SOCKS5)',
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
    this.settings,
  });

  final CoreController core;
  final Map<String, Object?> config;
  final Future<bool> Function(Map<List<String>, Object?>) onSaveConfig;
  final AppSettings? settings;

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
                onSelected: (_) {
                  widget.settings?.update(
                    homeConnectionMode: 'vpn',
                    stagedVpnEngine: 'mozilla',
                  );
                  ScaffoldMessenger.of(context)
                    ..hideCurrentSnackBar()
                    ..showSnackBar(
                      SnackBar(
                        content: Text(
                          isFa
                              ? 'موزیلا انتخاب شد — دکمه خاموش/روشن صفحه اصلی را بزنید.'
                              : 'Mozilla VPN staged — use the main Power button to connect.',
                        ),
                      ),
                    );
                },
              ),
              ChoiceChip(
                label: Text(isFa ? 'V2Ray / چندپروتکله' : 'V2Ray & Other VPNs'),
                selected: mode == 'profiles',
                onSelected: (_) {
                  widget.settings?.update(
                    homeConnectionMode: 'vpn',
                    stagedVpnEngine: 'profiles',
                    stagedProfileId: activeId,
                  );
                  ScaffoldMessenger.of(context)
                    ..hideCurrentSnackBar()
                    ..showSnackBar(
                      SnackBar(
                        content: Text(
                          isFa
                              ? 'حالت V2Ray انتخاب شد — دکمه خاموش/روشن صفحه اصلی را بزنید.'
                              : 'V2Ray / Profiles staged — use the main Power button to connect.',
                        ),
                      ),
                    );
                },
              ),
              ChoiceChip(
                label: Text(isFa ? 'فقط پروکسی تلگرام' : 'Telegram Proxy Only'),
                selected: mode == 'tg_proxy',
                onSelected: (_) {
                  widget.settings?.update(
                    homeConnectionMode: 'proxy',
                    stagedProxySubMode: 'telegram',
                  );
                  ScaffoldMessenger.of(context)
                    ..hideCurrentSnackBar()
                    ..showSnackBar(
                      SnackBar(
                        content: Text(
                          isFa
                              ? 'پروکسی تلگرام انتخاب شد — دکمه خاموش/روشن صفحه اصلی را بزنید.'
                              : 'Telegram Proxy staged — use the main Power button to connect.',
                        ),
                      ),
                    );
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
                            await showProfileImportDialog(context, widget.core, activateOnImport: false);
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
                                () => widget.core.pingProfiles(autoSelect: false),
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
                            if (!await ensureFreeWarpQuota(
                              context,
                              widget.settings,
                              core: widget.core,
                            )) {
                              return;
                            }
                            if (!context.mounted) return;
                            final messenger = ScaffoldMessenger.of(context);
                            setState(() => _busy = true);
                            try {
                              final ok = await runShowingErrors(
                                context,
                                () => widget.core.registerWarp(
                                  licenseKey: _warpLicCtrl.text.trim(),
                                  activate: false,
                                ),
                              );
                              if (ok) {
                                widget.settings?.recordWarpCreated();
                              }
                              if (ok && mounted) {
                                messenger.showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      isFa
                                          ? 'اکانت WARP با موفقیت ساخته شد'
                                          : 'Cloudflare WARP created',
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
                        if (!await ensureFreeWarpQuota(
                          context,
                          widget.settings,
                          core: widget.core,
                        )) {
                          return;
                        }
                        if (!context.mounted) return;
                        final messenger = ScaffoldMessenger.of(context);
                        setState(() => _busy = true);
                        try {
                          final ok = await runShowingErrors(
                            context,
                            () => widget.core.registerWarp(
                              licenseKey: _warpLicCtrl.text.trim(),
                              activate: false,
                              mode: 'masque',
                            ),
                          );
                          if (ok) {
                            widget.settings?.recordWarpCreated();
                          }
                          if (ok && mounted) {
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(
                                  isFa
                                      ? 'اکانت WARP MASQUE (HTTP/3) ساخته شد'
                                      : 'Cloudflare MASQUE (HTTP/3) created',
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
                    onTap: () {
                      widget.settings?.update(
                        homeConnectionMode: 'vpn',
                        stagedVpnEngine: 'profiles',
                        stagedProfileId: p.id,
                      );
                      ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(
                          SnackBar(
                            content: Text(
                              isFa
                                  ? '«${p.name}» انتخاب شد — برای اتصال دکمه اصلی را بزنید.'
                                  : 'Staged "${p.name}" — use the main Power button to connect.',
                            ),
                          ),
                        );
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

/// Opens Auto-Pilot calibration & SmartDNS presets directly from the Home screen.
Future<void> showAutoPilotSheet(
  BuildContext context,
  CoreController core,
  AppSettings settings,
) async {
  final isFa = Localizations.localeOf(context).languageCode == 'fa';
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => _AutoPilotSheetBody(
      core: core,
      settings: settings,
      isFa: isFa,
    ),
  );
}

class _AutoPilotSheetBody extends StatefulWidget {
  const _AutoPilotSheetBody({
    required this.core,
    required this.settings,
    required this.isFa,
  });

  final CoreController core;
  final AppSettings settings;
  final bool isFa;

  @override
  State<_AutoPilotSheetBody> createState() => _AutoPilotSheetBodyState();
}

class _AutoPilotSheetBodyState extends State<_AutoPilotSheetBody> {
  Map<String, Object?>? _config;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final cfg = await widget.core.settings();
      if (mounted) setState(() => _config = cfg);
    } on Exception {
      if (mounted) setState(() => _config = <String, Object?>{});
    }
  }

  Future<bool> _saveConfig(Map<List<String>, Object?> values) async {
    final ok = await runShowingErrors(
      context,
      () => widget.core.editSettings((config) {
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
    if (ok && mounted) {
      await _load();
    }
    return ok;
  }

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.sizeOf(context).height * 0.84;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH, maxWidth: 680),
      child: SingleChildScrollView(
        key: const Key('autopilot_sheet_scroll'),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        child: _config == null
            ? const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Center(child: CircularProgressIndicator()),
              )
            : AutoPilotSmartDnsPanel(
                core: widget.core,
                config: _config!,
                onSaveConfig: _saveConfig,
              ),
      ),
    );
  }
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
          symbol: AchaemenidSymbol.simurgh,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.25),
                  ),
                ),
                child: Text(
                  isFa
                      ? 'اتوپایلت برای کل ارتباط شبکه است: تنظیم Fragment برای VPN (موزیلا و سرورها)، هماهنگی TLS Split و پورت ۸۰/۴۴۳ برای پروکسی تلگرام، و تست DoH / SmartDNS برای دی‌ان‌اس.'
                      : 'Auto-Pilot serves your whole network stack: HelloSplit TLS fragmentation for VPN, WebSocket TLS Split & ports 80/443 for Telegram Proxy, and DoH / SmartDNS probing.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.4),
                ),
              ),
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
