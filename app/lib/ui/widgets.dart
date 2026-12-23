import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../app_info.dart';
import '../app_settings.dart';
import '../core/android_core.dart';
import '../core/core_api.dart';
import '../core/models.dart';
import '../core/ports.dart';
import '../core/remote_flags.dart';
import '../core/updates.dart';
import '../l10n/app_localizations.dart';
import '../platform.dart';
import 'achaemenid_symbols.dart';
import 'country_names.dart';
import 'format.dart';
import 'local_country_names.dart';
import 'persian_theme_widgets.dart';

/// Where a Firefox Account is made: Mozilla's site.
const firefoxAccountSignUpUrl = 'https://accounts.firefox.com/';

/// Where an account made with Google or Apple sign-in gets a password.
const firefoxAccountSetPasswordUrl =
    'https://accounts.firefox.com/reset_password/';

/// The program's IceDragon emblem (assets/logo.png), [size] logical pixels square.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(size * 0.24),
    child: Image.asset(
      'assets/logo.png',
      width: size,
      height: size,
      filterQuality: FilterQuality.high,
      excludeFromSemantics: true,
    ),
  );
}

/// Status colors that read calmly in both themes without neon glare.
abstract final class StatusColors {
  static const good = Color(0xFF3F8E6E);
  static const busy = Color(0xFFC69447);
  static const bad = Color(0xFFB85852);
  static const idle = Color(0xFF8D8477);
}

/// How the app presents the engine state.
class PhaseLook {
  const PhaseLook(this.label, this.color, this.hint);

  final String label;
  final Color color;

  /// What the state means for states that need it, in the user's words
  /// where the core gives a code ([stateText]); empty otherwise.
  final String hint;

  static PhaseLook of(AppLocalizations l, CoreStatus s) {
    if (s.connectPending) {
      return PhaseLook(l.stateConnecting, StatusColors.busy, '');
    }
    if (s.connectFailure.isNotEmpty) {
      return PhaseLook(l.stateOff, StatusColors.idle, '');
    }
    final message = stateText(l, s.state);
    return switch (s.state.phase) {
      // Connected in either mode on the computer (Proxy or System proxy).
      // Asleep (no traffic yet, or idle) still counts as connected: the
      // proxy wakes on the first connection.
      Phase.running => PhaseLook(l.stateConnected, StatusColors.good, ''),
      Phase.starting => PhaseLook(l.stateConnecting, StatusColors.busy, ''),
      Phase.waiting when s.state.code == 'no_profile' => PhaseLook(
        l.stateWaiting,
        StatusColors.busy,
        message.isNotEmpty
            ? message
            : (l.localeName == 'fa'
                  ? 'در بخش تنظیمات یک پروفایل V2Ray یا VPN اضافه کنید'
                  : 'Add a V2Ray or VPN profile in Settings'),
      ),
      // The core's own words name its web dashboard; the app has a page.
      Phase.waiting when s.totalAccounts == 0 => PhaseLook(
        l.stateWaiting,
        StatusColors.busy,
        l.waitingForAccount,
      ),
      // No enabled account, but some exist: they are all turned off.
      Phase.waiting when s.state.code == StateCode.noAccounts => PhaseLook(
        l.stateWaiting,
        StatusColors.busy,
        l.waitingForEnabledAccount,
      ),
      Phase.waiting => PhaseLook(l.stateWaiting, StatusColors.busy, message),
      Phase.error when s.state.proxyPortInUse => PhaseLook(
        l.stateError,
        StatusColors.bad,
        l.proxyPortInUse('${portOf(s.state.address) ?? s.state.address}'),
      ),
      Phase.error => PhaseLook(l.stateError, StatusColors.bad, message),
      // Turned off on the phone.
      Phase.off => PhaseLook(l.stateOff, StatusColors.idle, ''),
      _ => PhaseLook(l.stateUnknown, StatusColors.idle, message),
    };
  }
}

/// The engine state in the user's words, by its code; the core's own
/// English for a state without one, or with a code this app does not know.
String stateText(AppLocalizations l, EngineState s) => switch (s.code) {
  StateCode.waitingForNetwork => l.waitingForNetwork,
  StateCode.noAccounts => l.waitingForAccount,
  StateCode.noUsableAccount => l.failNoAccount,
  StateCode.startFailed when portOf(s.address) != null => l.proxyStartFailed(
    '${portOf(s.address)}',
  ),
  _ => s.message,
};

/// Words a [CoreUnavailable] for people.
String describeProblem(AppLocalizations l, CoreUnavailable e) =>
    switch (e.problem) {
      CoreProblem.starting => l.startingCore,
      CoreProblem.notAnswering => l.errNotAnswering,
      CoreProblem.refused => l.errRefused,
      CoreProblem.portInUse => l.errPortInUse(
        '${portOf(e.detail) ?? e.detail}',
      ),
      CoreProblem.noCore => l.errNoCore(e.detail),
      CoreProblem.exited => l.errCoreExited(e.detail),
    };

/// The color of a real delay: green when quick, amber when slow, red when
/// very slow.
Color delayColor(int ms) => ms < delayGoodMs
    ? StatusColors.good
    : ms < 1000
    ? StatusColors.busy
    : StatusColors.bad;

/// Mozilla lists its recommended location as a country of its own, code
/// REC (named "Recomended Location").
bool isRecommendedPlace(String code) => code.toUpperCase() == 'REC';

/// A location's name for people: the recommended location in the user's
/// language, otherwise the country's name ([countryName]).
String locationName(AppLocalizations l, String code, String name) =>
    isRecommendedPlace(code)
    ? l.recommendedLocation
    : countryName(l, code, name);

/// The phone home's colors: eye-comfort obsidian basalt with antique accents.
abstract final class Midnight {
  static const top = Color(0xFF1A1714);
  static const bottom = Color(0xFF161412);
  static const connected = Color(0xFF4D9A7A);
  static const busy = Color(0xFFC69447);
  static const error = Color(0xFFB55852);
  static const idle = Color(0xFFC4A462);
  static const muted = Color(0xFFA39886);
}

/// A dark theme for the phone's home and its navigation bar, with the
/// app's fonts.
ThemeData midnightTheme(ThemeData base) {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: Midnight.idle,
        brightness: Brightness.dark,
      ).copyWith(
        surface: Midnight.bottom,
        surfaceContainer: Midnight.bottom,
        onSurface: Colors.white,
        onSurfaceVariant: Midnight.muted,
        secondaryContainer: Colors.white.withValues(alpha: 0.10),
        onSecondaryContainer: Colors.white,
      );
  return ThemeData(
    colorScheme: scheme,
    fontFamily: base.textTheme.bodyMedium?.fontFamily,
    navigationBarTheme: base.navigationBarTheme.copyWith(
      backgroundColor: Midnight.bottom,
      surfaceTintColor: Colors.transparent,
    ),
  );
}

/// A country's name in the app's language; in English (and for a country
/// without a translation) the server list's name [name], else the English
/// name of its code, else the code. A [name] that is only the code (the core
/// sends the code when the server list does not name the country) counts as
/// no name.
String countryName(AppLocalizations l, String code, [String name = '']) {
  final upper = code.toUpperCase();
  final local = localCountryNames[l.localeName]?[upper];
  if (local != null) return local;
  final named = name.isNotEmpty && name.toUpperCase() != upper;
  return named ? name : countryNames[upper] ?? code;
}

/// A key that sorts names the way people of [language] expect, which
/// String.compareTo (code units) does not: accented Latin letters next to
/// their base letter; the Persian letters پ چ ژ ک گ in their place in the
/// alphabet rather than after the Arabic ones; in Arabic, alif with or
/// without hamza as one letter, and ه before و.
String nameSortKey(String language, String name) {
  final lower = name.toLowerCase();
  final out = StringBuffer();
  for (final rune in lower.runes) {
    final ch = String.fromCharCode(rune);
    final i = switch (language) {
      'fa' => _persianOrder.indexOf(ch),
      'ar' => _arabicOrder.indexWhere((letter) => letter.contains(ch)),
      _ => -1,
    };
    // Letters in alphabet order from U+0E00, past every Latin letter.
    out.write(i >= 0 ? String.fromCharCode(0x0E00 + i) : _latinBase[ch] ?? ch);
  }
  return out.toString();
}

const _persianOrder = 'آاأإبپتثجچحخدذرزژسشصضطظعغفقکكگلمنوؤهةیيئ';

/// The Arabic alphabet; the forms in one entry sort as one letter.
const _arabicOrder = [
  'اأإآ', 'ب', 'ت', 'ث', 'ج', 'ح', 'خ', 'د', 'ذ', 'ر', 'ز', 'س', 'ش', 'ص', //
  'ض', 'ط', 'ظ', 'ع', 'غ', 'ف', 'ق', 'ك', 'ل', 'م', 'ن', 'هة', 'وؤ', 'يىئ',
];

/// Accented Latin letters by their base letter, for sorting.
const _latinBase = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ă': 'a', //
  'ạ': 'a', 'ả': 'a', 'ấ': 'a', 'ầ': 'a', 'ẩ': 'a', 'ẫ': 'a', 'ậ': 'a', //
  'ắ': 'a', 'ằ': 'a', 'ẳ': 'a', 'ẵ': 'a', 'ặ': 'a', 'ç': 'c', 'đ': 'd', //
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ẹ': 'e', 'ẻ': 'e', 'ẽ': 'e', //
  'ế': 'e', 'ề': 'e', 'ể': 'e', 'ễ': 'e', 'ệ': 'e', 'ə': 'e', 'ğ': 'g', //
  // The dot Dart's toLowerCase leaves after the i of Turkish İ.
  '̇': '',
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ı': 'i', 'ỉ': 'i', //
  'ĩ': 'i', 'ị': 'i', 'ñ': 'n', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', //
  'ö': 'o', 'ő': 'o', 'ø': 'o', 'ơ': 'o', 'ọ': 'o', 'ỏ': 'o', 'ố': 'o', //
  'ồ': 'o', 'ổ': 'o', 'ỗ': 'o', 'ộ': 'o', 'ớ': 'o', 'ờ': 'o', 'ở': 'o', //
  'ỡ': 'o', 'ợ': 'o', 'ş': 's', 'š': 's', 'ù': 'u', 'ú': 'u', 'û': 'u', //
  'ü': 'u', 'ű': 'u', 'ư': 'u', 'ụ': 'u', 'ủ': 'u', 'ũ': 'u', 'ứ': 'u', //
  'ừ': 'u', 'ử': 'u', 'ữ': 'u', 'ự': 'u', 'ý': 'y', 'ỳ': 'y', 'ỷ': 'y', //
  'ỹ': 'y', 'ỵ': 'y', 'ž': 'z',
};

/// Why connecting fails, in the user's words, and the core's own text for
/// the details: from the newer of the last failed wake and the last failed
/// test. Only a network failure (or an unknown one) asks to check the
/// internet.
({String text, String detail, String code}) failureText(
  AppLocalizations l,
  ProxyInfo? proxy,
  ConnectionTest? test, {
  bool isProfileEngine = false,
  String? profileName,
  bool isFa = false,
}) {
  final failed = test != null && !test.ok ? test : null;
  var code = '';
  var detail = '';
  if (proxy != null &&
      proxy.wakeError.isNotEmpty &&
      (failed?.at == null ||
          (proxy.wakeFailedAt?.isAfter(failed!.at!) ?? false))) {
    (code, detail) = (proxy.wakeErrorCode, proxy.wakeError);
  } else if (failed != null) {
    (code, detail) = (failed.errorCode, failed.error);
  }
  return (
    text: failureCodeText(
      l,
      code,
      isProfileEngine: isProfileEngine,
      profileName: profileName,
      isFa: isFa,
    ),
    detail: detail,
    code: code,
  );
}

/// What a [Failure] code means, in the user's words.
String failureCodeText(
  AppLocalizations l,
  String code, {
  bool isProfileEngine = false,
  String? profileName,
  bool isFa = false,
}) {
  if (isProfileEngine &&
      (code == Failure.unreachable || code == Failure.server || code == Failure.other)) {
    final target = (profileName != null && profileName.trim().isNotEmpty)
        ? profileName.trim()
        : 'VPN';
    return isFa
        ? 'اتصال به سرور $target برقرار نشد. سرور یا پورت دیگری را امتحان کنید.'
        : 'Couldn\'t connect via $target. Try another server or protocol.';
  }
  return switch (code) {
    Failure.noNetwork => l.failNoInternet,
    Failure.unreachable => l.failUnreachable,
    Failure.upstreamProxy => l.failUpstreamProxy,
    Failure.insideVpn => l.failInsideVpn,
    Failure.refused => l.failRefused,
    Failure.locationRefused => l.failLocationRefused,
    Failure.signIn => l.failSignIn,
    Failure.quota => l.failQuota,
    Failure.notEntitled => l.failNotEntitled,
    Failure.region => l.failRegion,
    Failure.server => l.failServer,
    Failure.noAccount => l.failNoAccount,
    Failure.testSite => l.failTestSite,
    // The core's own words only on a long press (detail).
    Failure.other => l.failOther,
    _ => l.connectRetrying,
  };
}

/// The soft warning when the public IP is in another country than the
/// chosen one, with both countries named; null without a mismatch, and
/// always for the recommended location and the fastest one, which choose
/// no country.
String? exitMismatchText(AppLocalizations l, CoreStatus status) {
  final m = status.exitMismatch;
  final selection = status.selection.trim().toLowerCase();
  if (m == null ||
      selection.isEmpty ||
      selection == 'fastest' ||
      isRecommendedPlace(selection)) {
    return null;
  }
  return l.exitMismatch(
    countryName(l, m.exitCountryCode, m.exitCountryName),
    countryName(l, m.chosenCountryCode, m.chosenCountryName),
  );
}

/// Whether [code] says Mozilla refused the location the user chose, which
/// the home answers with a button to the recommended location.
bool isLocationRefused(String code) => code == Failure.locationRefused;

/// Where the phone's traffic goes, for its home page.
class HomePlace {
  const HomePlace(this.flag, this.name, this.caption, {this.auto = false});

  /// A country code for the flag ('REC' for the recommended location).
  final String flag;
  final String name;

  /// The line above the name: how the location is chosen, or what it is.
  final String caption;

  /// Chosen by the app (recommended or fastest): the caption says so.
  final bool auto;
}

/// The phone home's location. While connected: the country the traffic
/// leaves from (for the recommended location, the exit's country), under
/// how it was chosen; otherwise the chosen location.
HomePlace homeLocation(
  AppLocalizations l,
  CoreStatus status, {
  required bool connected,
  AppSettings? settings,
}) {
  // Reflect newly staged server/profile IMMEDIATELY before the user even presses Connect.
  if (settings != null &&
      settings.stagedVpnEngine == 'profiles' &&
      settings.stagedProfileId.isNotEmpty) {
    final liveProf = status.activeProfile;
    final matchesLive =
        liveProf != null && liveProf.id == settings.stagedProfileId;
    final name = matchesLive
        ? liveProf.name
        : (settings.stagedProfileName.isNotEmpty
              ? settings.stagedProfileName
              : (liveProf?.name ?? 'VPN Profile'));
    final proto = matchesLive
        ? liveProf.protocol
        : (settings.stagedProfileProtocol.isNotEmpty
              ? settings.stagedProfileProtocol
              : (liveProf?.protocol ?? 'vpn'));
    final cc = matchesLive
        ? liveProf.countryCode
        : settings.stagedProfileCountryCode;
    final lat = matchesLive
        ? liveProf.latencyMs
        : settings.stagedProfileLatencyMs;
    final code = cc.isNotEmpty
        ? cc.toUpperCase()
        : (proto == 'warp' || proto == 'masque')
        ? 'US'
        : 'REC';
    final protoLabel = proto == 'masque'
        ? 'WARP MASQUE'
        : proto.toUpperCase();
    final pingSuffix = lat > 0 ? ' · ${lat}ms' : '';
    return HomePlace(
      code,
      name,
      '$protoLabel$pingSuffix',
      auto: true,
    );
  }
  if (settings != null &&
      settings.stagedVpnEngine == 'mozilla' &&
      !connected) {
    final staged = settings.stagedMozillaCountry.toLowerCase();
    if (staged.isEmpty || staged == 'rec') {
      return HomePlace('REC', l.recommendedLocation, l.homeLocation);
    }
    if (staged == 'fastest') {
      return HomePlace('REC', l.modeFastest, l.homeLocation);
    }
    return HomePlace(
      staged.toUpperCase(),
      countryName(l, staged.toUpperCase(), ''),
      l.homeLocation,
    );
  }
  if (status.engineMode == 'profiles' && status.activeProfile != null) {
    final prof = status.activeProfile!;
    final code = prof.countryCode.isNotEmpty
        ? prof.countryCode.toUpperCase()
        : (prof.protocol == 'warp' || prof.protocol == 'masque')
        ? 'US'
        : 'REC';
    final protoLabel = prof.protocol == 'masque'
        ? 'WARP MASQUE'
        : prof.protocol.toUpperCase();
    final pingSuffix = prof.latencyMs > 0 ? ' · ${prof.latencyMs}ms' : '';
    return HomePlace(
      code,
      prof.name,
      '$protoLabel$pingSuffix',
      auto: true,
    );
  }
  final proxy = status.proxy;
  final exit = status.exit;
  final selection = status.selection.toLowerCase();
  final auto = switch (selection) {
    '' => l.recommendedLocation,
    'fastest' => l.modeFastest,
    _ => null,
  };
  if (connected && proxy != null) {
    final (code, name) = !isRecommendedPlace(proxy.countryCode)
        ? (proxy.countryCode, proxy.countryName)
        : exit != null && exit.countryCode.length == 2
        ? (exit.countryCode, exit.countryName)
        : ('', '');
    if (code.isNotEmpty) {
      return HomePlace(
        code,
        countryName(l, code, name),
        auto ?? l.connectedTo,
        auto: auto != null,
      );
    }
  }
  if (auto != null) return HomePlace('REC', auto, l.homeLocation);
  return HomePlace(
    status.selection.toUpperCase(),
    countryName(l, status.selection, status.selectionName),
    l.homeLocation,
  );
}

/// The notes the home pages show: not the ports Mozilla refuses, which
/// apps (every app, in the phone's VPN) try before falling back to 443;
/// the logs keep those.
List<Notice> homeNotices(List<Notice> notices) => [
  for (final n in notices)
    if (n.kind != 'port') n,
];

/// A country's flag, 4:3 with rounded corners; a star for the recommended
/// location, and the code in a small box when there is no flag for it.
class CountryFlag extends StatelessWidget {
  const CountryFlag({super.key, required this.code, this.width = 28});

  final String code;
  final double width;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final height = width * 3 / 4;
    final fallback = Container(
      width: width,
      height: height,
      alignment: Alignment.center,
      color: scheme.secondaryContainer,
      child: Text(
        code.toUpperCase(),
        style: TextStyle(
          fontSize: height * 0.45,
          fontWeight: FontWeight.w700,
          color: scheme.onSecondaryContainer,
        ),
      ),
    );
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.6),
          width: 0.5,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: isRecommendedPlace(code)
          ? Container(
              width: width,
              height: height,
              alignment: Alignment.center,
              color: scheme.primaryContainer,
              child: Icon(
                Icons.auto_awesome_rounded,
                size: height * 0.7,
                color: scheme.onPrimaryContainer,
              ),
            )
          : code.length != 2
          ? fallback
          : bundledFlags.contains(code.toLowerCase())
          ? SvgPicture.asset(
              'assets/flags/${code.toLowerCase()}.svg',
              width: width,
              height: height,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback,
            )
          // Not carried: from the core, the code until it arrives.
          : FutureBuilder(
              future: RemoteFlags.load(code.toLowerCase()),
              builder: (context, snapshot) => switch (snapshot.data) {
                final svg? => SvgPicture.memory(
                  svg,
                  width: width,
                  height: height,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => fallback,
                ),
                null => fallback,
              },
            ),
    );
  }
}

/// The name of a routing region (`routing.region`) in the UI language.
String regionName(AppLocalizations l, String code) => switch (code) {
  'ir' => l.regionIr,
  'cn' => l.regionCn,
  'ru' => l.regionRu,
  'af' => l.regionAf,
  'tr' => l.regionTr,
  'id' => l.regionId,
  'br' => l.regionBr,
  _ => l.regionNone,
};

/// The languages, each in its own words.
const languageNames = {
  'en': 'English',
  'fa': 'فارسی',
  'ar': 'العربية',
  'zh': '简体中文',
  'zh_Hant': '繁體中文',
  'ru': 'Русский',
  'es': 'Español',
  'pt': 'Português (Brasil)',
  'tr': 'Türkçe',
  'fr': 'Français',
  'hu': 'Magyar',
  'id': 'Bahasa Indonesia',
  'az': 'Azərbaycan dili',
  'vi': 'Tiếng Việt',
  'bn': 'বাংলা',
};

/// Bundled UI fonts for English and the Arabic script; other languages
/// keep the platform typography and its script-specific fallbacks.
String? languageFont(String code) => switch (code) {
  'en' => 'Inter',
  'fa' || 'ar' => 'Vazirmatn',
  _ => null,
};

/// A title or label in its own language's font.
TextStyle? languageStyle(String code) => switch (languageFont(code)) {
  final font? => TextStyle(fontFamily: font),
  null => null,
};

/// The margin around a page: narrower on a phone.
EdgeInsets pagePadding(BuildContext context) =>
    MediaQuery.sizeOf(context).width < 600
    ? const EdgeInsets.fromLTRB(16, 16, 16, 20)
    : const EdgeInsets.fromLTRB(28, 24, 28, 28);

/// Marks a page opened with its own top bar (Android), which names it.
class OwnTopBar extends InheritedWidget {
  const OwnTopBar({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<OwnTopBar>() != null;

  @override
  bool updateShouldNotify(OwnTopBar oldWidget) => false;
}

/// A page's title; nothing when the page has its own top bar.
class PageTitle extends StatelessWidget {
  const PageTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => OwnTopBar.of(context)
      ? const SizedBox.shrink()
      : Text(text, style: Theme.of(context).textTheme.headlineSmall);
}

/// A titled card section: renders as an ancient carved Persepolis stone tablet
/// in Achaemenid mode, or a sleek modern card in Original IceDragon mode.
class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.title,
    this.icon,
    this.symbol,
    this.trailing,
    this.padding = const EdgeInsets.all(20),
  });

  final String? title;
  final IconData? icon;
  final AchaemenidSymbol? symbol;
  final Widget? trailing;
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = PersianColors.of(context);
    final body = Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null) ...[
            Row(
              children: [
                if (p.isAchaemenid && symbol != null) ...[
                  AchaemenidSymbolBadge(
                    symbol: symbol!,
                    size: 28,
                    color: p.goldAccent,
                    backgroundColor: p.goldAccent.withValues(alpha: 0.12),
                    borderColor: p.stoneBorder,
                  ),
                  const SizedBox(width: 9),
                ] else if (icon != null) ...[
                  Icon(
                    icon,
                    size: 18,
                    color: p.isAchaemenid
                        ? p.goldAccent
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Text(
                    title!,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: p.isAchaemenid
                          ? p.goldAccent
                          : theme.colorScheme.onSurfaceVariant,
                      fontWeight: p.isAchaemenid ? FontWeight.w700 : null,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
            if (p.isAchaemenid) ...[
              const SizedBox(height: 8),
              SizedBox(
                height: 8,
                width: double.infinity,
                child: CustomPaint(
                  painter: TileworkFriezePainter(color: p.goldAccent),
                ),
              ),
              const SizedBox(height: 10),
            ] else
              const SizedBox(height: 14),
          ],
          child,
        ],
      ),
    );
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: body,
    );
  }
}

/// The color of a quota by the share used, as the web dashboard shows it:
/// amber from 10 points before the account-switch threshold, red from the
/// threshold (where another account takes over, or, with none left, the
/// last share is being used). Without a threshold, the core's default.
Color quotaColor(double usedPercent, double thresholdPercent) {
  final threshold = thresholdPercent > 0 ? thresholdPercent : 95.0;
  return usedPercent >= threshold
      ? StatusColors.bad
      : usedPercent >= threshold - 10
      ? StatusColors.busy
      : StatusColors.good;
}

/// A usage bar with the account-switch threshold marked.
class QuotaBar extends StatelessWidget {
  const QuotaBar({super.key, required this.percent, this.threshold = 0});

  final double percent;
  final double threshold;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final value = (percent / 100).clamp(0.0, 1.0);
    final color = quotaColor(percent, threshold);
    return SizedBox(
      height: 8,
      child: LayoutBuilder(
        builder: (context, box) => Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: value,
                  color: color,
                  backgroundColor: scheme.surfaceContainerHighest,
                ),
              ),
            ),
            if (threshold > 0 && threshold < 100)
              PositionedDirectional(
                start: box.maxWidth * threshold / 100 - 1,
                top: -3,
                bottom: -3,
                child: Tooltip(
                  message: AppLocalizations.of(context)
                      .switchAt(threshold.round()),
                  child: Container(width: 2, color: scheme.onSurfaceVariant),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A small rounded label.
class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.color, this.icon});

  final String text;
  final Color? color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = color ?? scheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: c),
            const SizedBox(width: 5),
          ],
          Text(
            text,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(color: c),
          ),
        ],
      ),
    );
  }
}

/// Runs [action] and shows its error, if any, in a snack bar.
Future<bool> runShowingErrors(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
    return true;
  } on CoreApiException catch (e) {
    if (context.mounted) showError(context, e.message);
  } on CoreUnavailable catch (e) {
    if (context.mounted) {
      showError(context, describeProblem(AppLocalizations.of(context), e));
    }
  } on VpnNotAllowed {
    if (context.mounted) {
      showError(context, AppLocalizations.of(context).vpnNotAllowed);
    }
  }
  return false;
}

void showError(BuildContext context, String message) {
  final width = MediaQuery.sizeOf(context).width;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        width: width >= 560 ? 520 : null,
      ),
    );
}

/// An on/off choice in a "⋮" menu, as narrow as its name: a check box
/// that shows the state, then the name (CheckedPopupMenuItem keeps a
/// check's room even when off, which leaves the menu wide and empty).
PopupMenuItem<void> checkMenuItem({
  required String label,
  required bool checked,
  required VoidCallback onTap,
}) => PopupMenuItem<void>(
  onTap: onTap,
  child: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(
        checked
            ? Icons.check_box_rounded
            : Icons.check_box_outline_blank_rounded,
        size: 22,
      ),
      const SizedBox(width: 12),
      Flexible(child: Text(label)),
    ],
  ),
);

/// A small on/off switch with its name beside it, for a page's toolbar
/// (auto-scroll in the logs); the name toggles it too.
class LabeledSwitch extends StatelessWidget {
  const LabeledSwitch({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(8),
    onTap: () => onChanged(!value),
    child: Padding(
      padding: const EdgeInsetsDirectional.only(start: 8, end: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // A narrow phone, or a long name: the name gives way.
          Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
          const SizedBox(width: 4),
          Transform.scale(
            scale: 0.75,
            child: Switch(value: value, onChanged: onChanged),
          ),
        ],
      ),
    ),
  );
}

/// Opens the web page [url]; on a device without a browser (a TV), says
/// to open it on a phone or a computer, with the address to read. Not for
/// the dashboard's link, which holds a sign-in and works on this device
/// only.
Future<void> openLink(BuildContext context, String url) async {
  if (await openUrl(url) || !context.mounted) return;
  await showLink(context, url);
}

/// Shows a readable address when no system handler can open it.
Future<void> showLink(BuildContext context, String url) async {
  final l = AppLocalizations.of(context);
  final theme = Theme.of(context);
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l.noBrowserTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.noBrowserText),
          const SizedBox(height: 12),
          SelectableText(
            ltr(url),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l.close),
        ),
      ],
    ),
  );
}

/// The Download button, where the app does not install updates itself:
/// opens the release's file for this copy of the app ([downloadUrl]) as
/// [openLink] does.
Future<void> openDownload(BuildContext context, Release release) async {
  final url = await downloadUrl(release);
  if (context.mounted) await openLink(context, url);
}

/// No account yet: a large notice, with Add account where the page has no
/// such button of its own ([onAdd]).
class NoAccountsPanel extends StatelessWidget {
  const NoAccountsPanel({super.key, this.onAdd});

  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Panel(
      // Across the whole panel, so its middle is the panel's.
      child: SizedBox(
        width: double.infinity,
        child: Column(
          children: [
            const SizedBox(height: 12),
            Icon(
              Icons.group_add_outlined,
              size: 40,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 12),
            Text(
              l.noAccounts,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              l.noAccountsHint,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (onAdd != null) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: onAdd,
                icon: const Icon(Icons.add_rounded),
                label: Text(l.addAccount),
              ),
            ],
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}

/// Infers a 2-letter ISO country code from Unicode flag emojis or known country
/// tokens in a server label (offline instant fallback alongside backend GeoIP).
String inferCountryCodeFromLabel(String name) {
  final runes = name.runes.toList(growable: false);
  for (var i = 0; i + 1 < runes.length; i++) {
    final r1 = runes[i];
    final r2 = runes[i + 1];
    if (r1 >= 0x1F1E6 && r1 <= 0x1F1FF && r2 >= 0x1F1E6 && r2 <= 0x1F1FF) {
      return String.fromCharCodes([
        65 + (r1 - 0x1F1E6),
        65 + (r2 - 0x1F1E6),
      ]);
    }
  }
  final lower = name.toLowerCase();
  const hints = <String, String>{
    'germany': 'DE',
    'frankfurt': 'DE',
    'آلمان': 'DE',
    'netherlands': 'NL',
    'amsterdam': 'NL',
    'هلند': 'NL',
    'united states': 'US',
    'usa': 'US',
    'آمریکا': 'US',
    'finland': 'FI',
    'helsinki': 'FI',
    'فنلاند': 'FI',
    'france': 'FR',
    'paris': 'FR',
    'فرانسه': 'FR',
    'united kingdom': 'GB',
    'london': 'GB',
    'انگلیس': 'GB',
    'turkey': 'TR',
    'istanbul': 'TR',
    'ترکیه': 'TR',
    'dubai': 'AE',
    'emirates': 'AE',
    'امارات': 'AE',
    'singapore': 'SG',
    'سنگاپور': 'SG',
    'japan': 'JP',
    'tokyo': 'JP',
    'ژاپن': 'JP',
    'canada': 'CA',
    'کانادا': 'CA',
    'switzerland': 'CH',
    'sweden': 'SE',
    'austria': 'AT',
    'poland': 'PL',
    'romania': 'RO',
  };
  for (final e in hints.entries) {
    if (lower.contains(e.key)) return e.value;
  }
  final match = RegExp(
    r'(?:^|[\s\[\(\-_·])(AE|AT|AU|BE|BG|CA|CH|CZ|DE|DK|EE|ES|FI|FR|GB|GE|HK|HU|IE|IL|IN|IQ|IR|IT|JP|KR|LT|LU|LV|MD|MY|NL|NO|PL|RO|RU|SE|SG|TR|TW|UA|US|ZA)(?:$|[\s\]\)\-_·])',
  ).firstMatch(name);
  return match?.group(1) ?? '';
}

/// Renders a country flag for custom profiles when detected, or a crisp protocol/WARP emblem.
class ProfileFlagBadge extends StatelessWidget {
  const ProfileFlagBadge({
    super.key,
    required this.countryCode,
    required this.name,
    required this.protocol,
    this.width = 36,
  });

  final String countryCode;
  final String name;
  final String protocol;
  final double width;

  @override
  Widget build(BuildContext context) {
    final code = countryCode.trim().isNotEmpty
        ? countryCode.trim().toUpperCase()
        : inferCountryCodeFromLabel(name);
    if (code.length == 2) {
      return CountryFlag(code: code, width: width);
    }
    final scheme = Theme.of(context).colorScheme;
    final height = width * 3 / 4;
    final isWarp =
        protocol.toLowerCase() == 'warp' ||
        protocol.toLowerCase() == 'masque';
    final p = PersianColors.of(context);
    final warpTone = p.isAchaemenid ? p.goldAccent : const Color(0xFFF38020);
    final bg = isWarp
        ? warpTone.withValues(alpha: 0.20)
        : scheme.primaryContainer;
    final fg = isWarp
        ? (p.isAchaemenid ? p.goldAccent : const Color(0xFFFFA94D))
        : scheme.onPrimaryContainer;
    return Container(
      width: width,
      height: height,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: (isWarp ? warpTone : scheme.primary).withValues(
            alpha: 0.45,
          ),
          width: 0.8,
        ),
      ),
      child: isWarp
          ? Icon(Icons.cloud_done_rounded, size: height * 0.65, color: fg)
          : Text(
              protocol.isNotEmpty
                  ? protocol.substring(0, protocol.length >= 2 ? 2 : 1).toUpperCase()
                  : 'VP',
              style: TextStyle(
                fontSize: height * 0.42,
                fontWeight: FontWeight.w800,
                color: fg,
              ),
            ),
    );
  }
}
