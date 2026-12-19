import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_settings.dart';
import '../core/android_core.dart';
import '../core/core_controller.dart';
import 'mobile_strings.dart';
import 'mobile_theme.dart';

/// Manages and displays the temporary connection timer.
class ConnectionTimerManager {
  static Timer? _activeTimer;

  static Future<void> _expire(AppSettings settings, CoreController core) async {
    settings.update(connectionTimerEndMillis: 0, homeDnsEnabled: false);
    if (Platform.isAndroid) {
      try {
        if (await AndroidCore.isDnsOnly()) {
          await AndroidCore.setDnsOn(false);
        }
      } catch (_) {}
    } else if (core.status?.systemDns?.active == true) {
      try {
        await core.setSystemDns(active: false);
      } catch (_) {}
    }
    try {
      await core.setOn(false);
    } catch (_) {}
  }

  static void schedule(AppSettings settings, CoreController core) {
    _activeTimer?.cancel();
    if (!settings.proActive) {
      cancel(settings);
      return;
    }
    if (settings.connectionTimerEndMillis <= 0) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    final diff = settings.connectionTimerEndMillis - now;

    if (diff <= 0) {
      // Already expired: turn off connection cleanly
      unawaited(_expire(settings, core));
      return;
    }

    _activeTimer = Timer(Duration(milliseconds: diff), () {
      unawaited(_expire(settings, core));
    });
  }

  static void cancel(AppSettings settings) {
    _activeTimer?.cancel();
    _activeTimer = null;
    if (settings.connectionTimerEndMillis != 0) {
      settings.update(connectionTimerEndMillis: 0);
    }
  }

  static String remainingFormatted(int endMillis) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final diff = (endMillis - now) ~/ 1000;
    if (diff <= 0) return '00:00';
    final m = (diff ~/ 60).toString().padLeft(2, '0');
    final s = (diff % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}

/// Modal bottom sheet to pick a temporary connection timer.
Future<void> showConnectionTimerSheet({
  required BuildContext context,
  required AppSettings settings,
  required CoreController core,
}) {
  if (!settings.proActive) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          settings.language == 'fa'
              ? 'اتصال موقت با تایمر مختص کاربران VIP است.'
              : 'Connection timer is an exclusive VIP feature.',
        ),
      ),
    );
    return Future.value();
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 540),
    backgroundColor: DarkGlassPalette.cardSurface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      side: BorderSide(color: DarkGlassPalette.cardBorder),
    ),
    builder: (_) => _ConnectionTimerSheet(settings: settings, core: core),
  );
}

class _ConnectionTimerSheet extends StatefulWidget {
  const _ConnectionTimerSheet({required this.settings, required this.core});

  final AppSettings settings;
  final CoreController core;

  @override
  State<_ConnectionTimerSheet> createState() => _ConnectionTimerSheetState();
}

class _ConnectionTimerSheetState extends State<_ConnectionTimerSheet> {
  int _selectedMinutes = 30;
  final _customCtrl = TextEditingController();
  String? _customError;

  @override
  void dispose() {
    _customCtrl.dispose();
    super.dispose();
  }

  void _applySelected() {
    final raw = _customCtrl.text.trim();
    if (raw.isNotEmpty) {
      final parsed = int.tryParse(raw);
      if (parsed == null || parsed < 1 || parsed > 1440) {
        setState(() {
          _customError = widget.settings.language == 'fa'
              ? 'یک عدد بین ۱ تا ۱۴۴۰ دقیقه وارد کنید.'
              : 'Enter between 1 and 1440 minutes.';
        });
        return;
      }
      _apply(parsed);
      return;
    }
    _apply(_selectedMinutes);
  }

  void _apply(int minutes) {
    final endMillis = DateTime.now().millisecondsSinceEpoch + (minutes * 60 * 1000);
    widget.settings.update(connectionTimerEndMillis: endMillis);
    ConnectionTimerManager.schedule(widget.settings, widget.core);
    Navigator.pop(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          widget.settings.language == 'fa'
              ? 'تایمر اتصال موقت برای $minutes دقیقه تنظیم شد.'
              : 'Connection timer set for $minutes minutes.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final strings = MobileStrings.of(context);
    final isFa = widget.settings.language == 'fa';
    final hasActiveTimer = widget.settings.connectionTimerEndMillis > DateTime.now().millisecondsSinceEpoch;

    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 20, 20, 32 + viewInsetsBottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: DarkGlassPalette.purple.withValues(alpha: 0.16),
                  border: Border.all(color: DarkGlassPalette.purple.withValues(alpha: 0.4)),
                ),
                child: const Icon(Icons.timer_outlined, color: DarkGlassPalette.purple, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      strings.connectionTimerTitle,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      isFa
                          ? 'قطع خودکار اتصال پس از زمان دلخواه'
                          : 'Automatically disconnect after chosen duration',
                      style: theme.textTheme.bodySmall?.copyWith(color: DarkGlassPalette.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          if (hasActiveTimer) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: DarkGlassPalette.amber.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: DarkGlassPalette.amber.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.hourglass_top_rounded, color: DarkGlassPalette.amber, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      isFa
                          ? 'تایمر فعال: ${ConnectionTimerManager.remainingFormatted(widget.settings.connectionTimerEndMillis)} باقی‌مانده'
                          : 'Active timer: ${ConnectionTimerManager.remainingFormatted(widget.settings.connectionTimerEndMillis)} remaining',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: DarkGlassPalette.amber,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      ConnectionTimerManager.cancel(widget.settings);
                      setState(() {});
                    },
                    child: Text(isFa ? 'لغو تایمر' : 'Cancel'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
          Text(
            isFa ? 'مدت زمان اتصال:' : 'Duration:',
            style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final mins in [15, 30, 60, 120])
                ChoiceChip(
                  label: Text(isFa ? '$mins دقیقه' : '$mins min'),
                  selected: _customCtrl.text.trim().isEmpty && _selectedMinutes == mins,
                  onSelected: (sel) {
                    if (sel) {
                      setState(() {
                        _selectedMinutes = mins;
                        _customCtrl.clear();
                        _customError = null;
                      });
                    }
                  },
                ),
            ],
          ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('timer_custom_minutes_field'),
            controller: _customCtrl,
            keyboardType: TextInputType.number,
            textDirection: TextDirection.ltr,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              labelText: isFa ? 'زمان دلخواه (دقیقه)' : 'Custom duration (minutes)',
              hintText: isFa ? 'مثلاً 45 یا 90 یا 240' : 'e.g. 45, 90, 240',
              suffixText: isFa ? 'دقیقه' : 'min',
              errorText: _customError,
              border: const OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (val) {
              final parsed = int.tryParse(val.trim());
              setState(() {
                _customError = null;
                if (parsed != null && parsed >= 1 && parsed <= 1440) {
                  _selectedMinutes = parsed;
                }
              });
            },
            onSubmitted: (_) => _applySelected(),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            key: const Key('timer_start_btn'),
            onPressed: _applySelected,
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(isFa ? 'فعال‌سازی تایمر' : 'Start Timer'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              backgroundColor: DarkGlassPalette.purple,
            ),
          ),
        ],
      ),
    );
  }
}
