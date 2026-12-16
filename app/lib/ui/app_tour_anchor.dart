import 'package:flutter/material.dart';

/// Targets on the live Home screen highlighted by the interactive blackout spotlight tutorial.
enum AppTourTarget {
  powerOrb,
  scrollNav,
  serversArea,
  autoPilot,
  settingsBtn,
}

/// Coordinates spotlight target measurement and replay requests from Settings back to Home.
class AppTourController {
  /// Fires whenever the user taps "Replay Tutorial" in Settings so Shell
  /// returns to Home (closing Settings on Desktop & Mobile) and illuminates the live buttons.
  static final ValueNotifier<int> replayRequests = ValueNotifier<int>(0);

  /// Fires alongside replayRequests so nested MobileShell resets its tab cleanly.
  static final ValueNotifier<int> homeResetRequests = ValueNotifier<int>(0);

  static int _activeHosts = 0;
  static final Map<AppTourTarget, Rect? Function()> _measurers = {};

  static bool get hasHost => _activeHosts > 0;

  static void attachHost() {
    _activeHosts++;
  }

  static void detachHost() {
    if (_activeHosts > 0) _activeHosts--;
  }

  /// Requests navigating back to Home and launching the live spotlight tutorial.
  static void requestReplay() {
    homeResetRequests.value++;
    replayRequests.value++;
  }

  /// Returns the global screen [Rect] of [target] if currently visible on screen.
  static Rect? rectFor(AppTourTarget target) => _measurers[target]?.call();
}

/// Lightweight target wrapper with zero GlobalKey duplication across responsive layout switches.
class AppTourAnchor extends StatefulWidget {
  const AppTourAnchor({
    super.key,
    required this.target,
    required this.child,
  });

  final AppTourTarget target;
  final Widget child;

  @override
  State<AppTourAnchor> createState() => _AppTourAnchorState();
}

class _AppTourAnchorState extends State<AppTourAnchor> {
  Rect? _measure() {
    if (!mounted) return null;
    final ro = context.findRenderObject();
    if (ro is! RenderBox || !ro.hasSize || !ro.attached) return null;
    final size = ro.size;
    if (size.width <= 0 || size.height <= 0) return null;
    final topLeft = ro.localToGlobal(Offset.zero);
    return topLeft & size;
  }

  @override
  void initState() {
    super.initState();
    AppTourController._measurers[widget.target] = _measure;
  }

  @override
  void didUpdateWidget(covariant AppTourAnchor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.target != widget.target &&
        AppTourController._measurers[oldWidget.target] == _measure) {
      AppTourController._measurers.remove(oldWidget.target);
    }
    AppTourController._measurers[widget.target] = _measure;
  }

  @override
  void dispose() {
    if (AppTourController._measurers[widget.target] == _measure) {
      AppTourController._measurers.remove(widget.target);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
