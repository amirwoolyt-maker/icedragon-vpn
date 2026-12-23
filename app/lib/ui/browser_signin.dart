import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart' as wf;
import 'package:webview_windows/webview_windows.dart' as ww;

import '../app_settings.dart';
import '../core/android_core.dart';
import '../core/core_api.dart';
import '../core/core_controller.dart';
import '../core/models.dart';
import '../desktop/desktop_bridge.dart';
import '../l10n/app_localizations.dart';
import 'pro_page.dart';
import 'signin_dialog.dart';
import 'widgets.dart';

/// Whether this platform has the in-app browser for the browser sign-in
/// (WebView2 on Windows, the system WebView on Android, WKWebView on
/// macOS).
bool get browserSignInSupported =>
    Platform.isWindows || Platform.isAndroid || Platform.isMacOS;

/// The Windows browser views share one WebView2 environment, made once per
/// run of the app with the sign-in proxy it is given then; the core is
/// asked for that proxy's port again each time ([CoreApi.openSignInProxy]).
bool _windowsEnvironmentReady = false;
int _windowsProxyPort = 0;

int _parseProxyPort(String? addr) {
  if (addr == null || !addr.contains(':')) return 0;
  return int.tryParse(addr.substring(addr.lastIndexOf(':') + 1)) ?? 0;
}

/// Adds an account the way the settings say: through the browser page
/// where that works, else with the email and password form. Free tier allows
/// up to [AppSettings.maxFreeMozillaAccounts] accounts; re-signing an existing
/// expired account ([email] non-empty) bypasses the creation cap.
Future<void> startAddAccount(
  BuildContext context,
  CoreController core,
  AppSettings settings, {
  String email = '',
}) async {
  if (email.trim().isEmpty) {
    final existing = core.accounts?.accounts.length ?? 0;
    if (!await ensureFreeMozillaQuota(
      context,
      settings,
      core: core,
      existingCount: existing,
    )) {
      return;
    }
    if (!context.mounted) return;
  }
  if (settings.signInMethod == SignInMethod.browser && browserSignInSupported) {
    await _openBrowserSignIn(
      Navigator.of(context, rootNavigator: true),
      core,
      email,
    );
  } else {
    await showSignInDialog(context, core, email: email);
  }
}

Future<void> _openBrowserSignIn(
  NavigatorState navigator,
  CoreController core,
  String email,
) => navigator.push<void>(
  MaterialPageRoute(
    builder: (_) => BrowserSignInPage(core: core, email: email),
  ),
);

/// The sign-in page Firefox desktop opens for sync: with these parameters
/// accounts.firefox.com reports the signed-in session over its WebChannel
/// (the fxaccounts:login message), which carries the session token the
/// core exchanges for the account's tokens.
String _loginUrl(String email) => Uri.https('accounts.firefox.com', '/', {
  'context': 'fx_desktop_v3',
  'service': 'sync',
  'action': 'email',
  if (email.isNotEmpty) 'email': email,
}).toString();

/// A Firefox user agent: accounts.firefox.com only speaks its WebChannel
/// to what looks like Firefox.
String get _userAgent => Platform.isAndroid
    ? 'Mozilla/5.0 (Android 14; Mobile; rv:145.0) Gecko/145.0 Firefox/145.0'
    : Platform.isMacOS
    ? 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:145.0) '
          'Gecko/20100101 Firefox/145.0'
    : 'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:145.0) '
          'Gecko/20100101 Firefox/145.0';

/// Sends this app's web views (Android's WebView, macOS's WKWebView)
/// through the proxy at [address], or straight out again when it is null.
/// False when the system's web view cannot take a proxy: the view then
/// connects by itself.
Future<bool> _setViewProxy(String? address) async {
  try {
    return Platform.isAndroid
        ? await AndroidCore.setWebViewProxy(address)
        : await DesktopBridge.setWebViewProxy(address);
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

/// Follows the WebChannel of accounts.firefox.com, as Firefox desktop
/// would: answers the page's status questions, and reports the session the
/// page signs in with.
///
/// [reply] runs JavaScript in the page; [onSession] gets the account's
/// email and session token from the page's `fxaccounts:login` message. The
/// page sends it right after the password, before any code the sign-in
/// asks for (by email, or from an authenticator) is entered there: the
/// core waits until Mozilla reports the session confirmed, and the page
/// stays open for the code meanwhile.
class FxaWebChannel {
  FxaWebChannel({required this.reply, required this.onSession});

  final void Function(String js) reply;
  final void Function(String email, String sessionToken) onSession;

  String _token = '';

  static final _tokenPattern = RegExp(r'^[0-9a-f]{64}$');

  /// The JavaScript injected into every page of the sign-in. It forwards
  /// the page's WebChannel messages to [handle]; [post] is a statement
  /// sending its argument `o` (an object) to Dart. It defines
  /// `window.__iceDragonReply` for [reply].
  static String hookJs(String post) =>
      '''
(function () {
  if (window.__iceDragonHooked) return;
  window.__iceDragonHooked = true;
  var send = function (o) { try { $post } catch (e) {} };
  var onChannel = function (e) {
    var d = e.detail;
    if (typeof d === 'string') { try { d = JSON.parse(d); } catch (e) { return; } }
    if (d && d.message) send({ kind: 'webchannel', detail: d });
  };
  window.addEventListener('WebChannelMessageToChrome', onChannel);
  document.addEventListener('WebChannelMessageToChrome', onChannel);
  window.__iceDragonReply = function (id, messageId, command, data) {
    var detail = { id: id, message: { messageId: messageId, command: command, data: data } };
    window.dispatchEvent(new CustomEvent('WebChannelMessageToContent', { detail: detail }));
    document.dispatchEvent(new CustomEvent('WebChannelMessageToContent', { detail: detail }));
  };
})();
''';

  /// A message from the injected JavaScript: a JSON string (webview_flutter's
  /// channel) or an already decoded map (WebView2's web messages).
  void handle(Object? raw) {
    Object? m = raw;
    if (m is String) {
      try {
        m = jsonDecode(m);
      } on FormatException {
        return;
      }
    }
    if (m is! Map || m['kind'] != 'webchannel') return;
    _webchannel(m['detail']);
  }

  void _webchannel(Object? detail) {
    if (detail is! Map) return;
    final id = detail['id'];
    final message = detail['message'];
    if (id is! String || message is! Map) return;
    final command = message['command'];
    final messageId = message['messageId'];
    switch (command) {
      // What the page asks its browser before the sign-in: no user is
      // signed in, and linking this account is fine.
      case 'fxaccounts:fxa_status':
        _reply(id, messageId, command as String, {
          'capabilities': <String, Object?>{},
          'signedInUser': null,
        });
      case 'fxaccounts:can_link_account':
        _reply(id, messageId, command as String, {'ok': true});
      case 'fxaccounts:login' || 'fxaccounts:oauth_login':
        _login(message['data']);
    }
  }

  void _reply(String id, Object? messageId, String command, Object data) =>
      reply(
        'window.__iceDragonReply(${jsonEncode(id)}, ${jsonEncode(messageId)}, '
        '${jsonEncode(command)}, ${jsonEncode(data)})',
      );

  /// A session, once: the page may repeat its message (once confirmed, for
  /// one). A different session means the person signed in again in the
  /// page, and replaces the first.
  void _login(Object? data) {
    if (data is! Map) return;
    final token = data['sessionToken'] ?? data['token'];
    if (token is! String || !_tokenPattern.hasMatch(token)) return;
    if (token == _token) return;
    _token = token;
    final email = data['email'];
    onSession(email is String ? email : '', token);
  }
}

/// Signs an account in inside the app's browser view: the person uses
/// Mozilla's own page, and the captured session goes to the core.
class BrowserSignInPage extends StatefulWidget {
  const BrowserSignInPage({super.key, required this.core, this.email = ''});

  final CoreController core;
  final String email;

  @override
  State<BrowserSignInPage> createState() => _BrowserSignInPageState();
}

class _BrowserSignInPageState extends State<BrowserSignInPage> {
  late final FxaWebChannel _channel = FxaWebChannel(
    reply: _runJs,
    onSession: _gotSession,
  );

  ww.WebviewController? _windows;
  StreamSubscription<Object?>? _messages;
  StreamSubscription<ww.LoadingState>? _loadingSub;
  // Android and macOS: webview_flutter's view.
  wf.WebViewController? _view;
  String? _error;
  bool _loading = true;
  // The core's sign-in that follows the page's session, and the timer
  // asking for its state.
  String? _signIn;
  Timer? _follow;
  bool _reading = false;
  // Whether this page opened the core's sign-in proxy, and set it as the
  // web view's proxy (Android, macOS): both are undone when it closes.
  bool _proxyOpen = false;
  bool _viewProxySet = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    // Closed before the core finished: that sign-in ends too.
    _stopFollowing(cancel: true);
    _messages?.cancel();
    _loadingSub?.cancel();
    _windows?.dispose();
    if (_viewProxySet) _setViewProxy(null).ignore();
    if (_proxyOpen) widget.core.api?.closeSignInProxy().ignore();
    super.dispose();
  }

  Future<void> _init() async {
    final proxy = await _openProxy();
    try {
      if (Platform.isWindows) {
        await _initWindows(proxy);
      } else {
        await _initView(proxy);
      }
    } on Exception catch (e) {
      // No WebView2 runtime, or the webview failed to start.
      if (mounted) setState(() => _error = '$e');
    } on StateError catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  /// The core's sign-in proxy: the view reaches Mozilla's pages through
  /// it, which connects the way the core's own account requests do (every
  /// address of a name, its DNS servers), with no account and the VPN off.
  /// Alone, the view takes the one address the system's DNS gives, which
  /// some networks do not let through. Null when the core cannot open it:
  /// the view then connects by itself.
  Future<String?> _openProxy() async {
    final api = widget.core.api;
    if (api == null) return null;
    try {
      final address = await api.openSignInProxy(
        port: Platform.isWindows ? _windowsProxyPort : 0,
      );
      if (!mounted) {
        // Closed meanwhile: dispose did not know to close it.
        api.closeSignInProxy().ignore();
        return null;
      }
      _proxyOpen = true;
      return address;
    } on Exception {
      return null;
    }
  }

  Future<void> _initWindows(String? proxy) async {
    if (!_windowsEnvironmentReady) {
      try {
        await ww.WebviewController.initializeEnvironment(
          additionalArguments: proxy == null ? null : '--proxy-server=$proxy',
        );
        _windowsEnvironmentReady = true;
        if (proxy != null) {
          _windowsProxyPort = _parseProxyPort(proxy);
        }
      } on PlatformException {
        // Made already (a hot restart): it keeps what it was made with.
        _windowsEnvironmentReady = true;
      }
    } else if (proxy != null && _windowsProxyPort > 0) {
      final actualPort = _parseProxyPort(proxy);
      if (actualPort != 0 && actualPort != _windowsProxyPort) {
        if (_proxyOpen) {
          widget.core.api?.closeSignInProxy().ignore();
          _proxyOpen = false;
        }
        throw StateError(
          'Sign-in proxy port changed from $_windowsProxyPort to $actualPort; restart the app to rebind WebView2.',
        );
      }
    }
    final c = ww.WebviewController();
    try {
      await c.initialize();
      await c.setBackgroundColor(Colors.white);
      await c.setPopupWindowPolicy(ww.WebviewPopupWindowPolicy.sameWindow);
      await c.setUserAgent(_userAgent);
      await c.addScriptToExecuteOnDocumentCreated(
        FxaWebChannel.hookJs('window.chrome.webview.postMessage(o);'),
      );
      _messages = c.webMessage.listen(_channel.handle);
      _loadingSub = c.loadingState.listen((s) {
        if (mounted && s == ww.LoadingState.navigationCompleted) {
          setState(() => _loading = false);
        }
      });
      await c.loadUrl(_loginUrl(widget.email));
    } catch (_) {
      await _messages?.cancel();
      _messages = null;
      await _loadingSub?.cancel();
      _loadingSub = null;
      await c.dispose();
      rethrow;
    }
    if (!mounted) {
      await _messages?.cancel();
      _messages = null;
      await _loadingSub?.cancel();
      _loadingSub = null;
      await c.dispose();
      return;
    }
    setState(() => _windows = c);
  }

  Future<void> _initView(String? proxy) async {
    // Set before the first page loads: the override applies to the
    // requests that start after it.
    if (proxy != null) {
      final set = await _setViewProxy(proxy);
      if (!mounted) {
        if (set) _setViewProxy(null).ignore();
        return;
      }
      _viewProxySet = set;
    }
    final hook = FxaWebChannel.hookJs(
      'IceDragonFxa.postMessage(JSON.stringify(o));',
    );
    late final wf.WebViewController c;
    c = wf.WebViewController()
      ..setJavaScriptMode(wf.JavaScriptMode.unrestricted)
      ..setUserAgent(_userAgent)
      ..addJavaScriptChannel(
        'IceDragonFxa',
        onMessageReceived: (m) => _channel.handle(m.message),
      )
      ..setNavigationDelegate(
        wf.NavigationDelegate(
          // Injected twice: early, and again for pages whose start was
          // missed; the hook installs itself only once.
          onPageStarted: (_) => c.runJavaScript(hook),
          onPageFinished: (_) {
            c.runJavaScript(hook);
            if (mounted) setState(() => _loading = false);
          },
        ),
      )
      ..loadRequest(Uri.parse(_loginUrl(widget.email)));
    setState(() => _view = c);
  }

  void _runJs(String js) {
    _windows?.executeScript(js);
    _view?.runJavaScript(js);
  }

  /// The page signed in with a session: the core follows it from here. It
  /// waits until Mozilla reports the session confirmed, while the page
  /// stays open for any code the sign-in asks for, then adds the account.
  /// The page closes once the core is done, into the dialog the form uses
  /// for its result.
  Future<void> _gotSession(String email, String sessionToken) async {
    if (!mounted) return;
    final api = widget.core.api;
    final address = email.isNotEmpty ? email : widget.email;
    if (api == null || address.isEmpty) {
      setState(() => _error = AppLocalizations.of(context).signInFailed);
      return;
    }
    // Signed in again in the page: the earlier session is not followed.
    _stopFollowing(cancel: true);
    try {
      final started = await api.startBrowserSignIn(address, sessionToken);
      if (!mounted) {
        api.cancelSignIn(started.id).ignore();
        return;
      }
      _signIn = started.id;
      _follow = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _read(api, started.id),
      );
    } on CoreApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on CoreUnavailable catch (e) {
      if (mounted) {
        setState(
          () => _error = describeProblem(AppLocalizations.of(context), e),
        );
      }
    }
  }

  Future<void> _read(CoreApi api, String id) async {
    if (_reading) return;
    _reading = true;
    try {
      final state = await api.signInState(id);
      if (!mounted || id != _signIn || !state.finished) return;
      _stopFollowing(cancel: false);
      final navigator = Navigator.of(context);
      final page = ModalRoute.of(context);
      final core = widget.core;
      // The dialog opens over the page below this one.
      navigator.pop();
      if (!navigator.mounted) return;
      await showSignInDialog(
        navigator.context,
        core,
        started: state,
        onBrowserRetry: () async {
          // Let the previous page release its WebView and proxy first.
          await page?.completed;
          if (navigator.mounted) {
            await _openBrowserSignIn(navigator, core, state.email);
          }
        },
      );
    } on Exception {
      // Asked again on the next tick.
    } finally {
      _reading = false;
    }
  }

  void _stopFollowing({required bool cancel}) {
    _follow?.cancel();
    _follow = null;
    final id = _signIn;
    _signIn = null;
    if (cancel && id != null) widget.core.api?.cancelSignIn(id).ignore();
  }

  /// Falls back to the email and password form.
  void _useForm() {
    final core = widget.core;
    final email = widget.email;
    final navigator = Navigator.of(context);
    navigator.pop();
    if (!navigator.mounted) return;
    showSignInDialog(navigator.context, core, email: email);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final view = _windows != null
        ? ww.Webview(_windows!)
        : _view != null
        ? wf.WebViewWidget(controller: _view!)
        : null;
    return Scaffold(
      // No way to the form up here: two sign-in offers at once mislead.
      // The form stays only on the error screen, for when the browser
      // view itself cannot run.
      appBar: AppBar(title: Text(l.signInMethodBrowser)),
      body: _error != null
          ? _Problem(message: _error!, onUseForm: _useForm)
          : Stack(
              children: [
                if (view != null) Positioned.fill(child: view),
                if (_loading || view == null)
                  const Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: LinearProgressIndicator(),
                  ),
              ],
            ),
    );
  }
}

/// The browser view failed: what went wrong, and the form as the way out.
class _Problem extends StatelessWidget {
  const _Problem({required this.message, required this.onUseForm});

  final String message;
  final VoidCallback onUseForm;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.public_off_rounded,
                size: 40,
                color: theme.colorScheme.error,
              ),
              const SizedBox(height: 12),
              Text(l.browserSignInBroken, style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: onUseForm,
                child: Text(l.browserSignInFallback),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens Windscribe web login (`https://windscribe.com/login`) inside the
/// app's anti-filtering sign-in proxy WebView and returns the signed-in state
/// once `ws_session_auth_hash` / `session_auth_hash` is captured.
Future<WindscribeState?> startWindscribeBrowserSignIn(
  BuildContext context,
  CoreController core, {
  String label = '',
  String initialUrl = 'https://windscribe.com/login',
}) {
  return Navigator.of(context, rootNavigator: true).push<WindscribeState>(
    MaterialPageRoute(
      builder: (_) => WindscribeBrowserSignInPage(
        core: core,
        label: label,
        initialUrl: initialUrl,
      ),
    ),
  );
}

class WindscribeBrowserSignInPage extends StatefulWidget {
  const WindscribeBrowserSignInPage({
    super.key,
    required this.core,
    this.label = '',
    this.initialUrl = 'https://windscribe.com/login',
  });

  final CoreController core;
  final String label;
  final String initialUrl;

  @override
  State<WindscribeBrowserSignInPage> createState() =>
      _WindscribeBrowserSignInPageState();
}

class _WindscribeBrowserSignInPageState
    extends State<WindscribeBrowserSignInPage> {
  String get _loginUrl => widget.initialUrl;

  ww.WebviewController? _windows;
  wf.WebViewController? _view;
  StreamSubscription<dynamic>? _messages;
  StreamSubscription<ww.LoadingState>? _loadingSub;
  Timer? _cookiePoll;
  bool _proxyOpen = false;
  bool _viewProxySet = false;
  bool _loading = true;
  bool _completing = false;
  bool _polling = false;
  final Set<String> _failedHashes = {};
  String? _error;

  static const String _readSessionJs =
      '(function(){return (document.cookie||"") + ";" + '
      '"ws_session_auth_hash=" + (localStorage.getItem("ws_session_auth_hash")||"") + ";" + '
      '"session_auth_hash=" + (localStorage.getItem("session_auth_hash")||"");})()';

  static final RegExp _sessionHashPattern = RegExp(
    r'(?:ws_session_auth_hash|session_auth_hash)[=:\s"]+([A-Za-z0-9_:-]{16,})',
  );

  static const String _clearStorageOnceJs =
      '(function(){try{'
      'if(location.hostname.indexOf("windscribe.com")!==-1&&window.name!=="__id_ws_clean"){'
      'localStorage.clear();sessionStorage.clear();window.name="__id_ws_clean";'
      '}}catch(_){}})();';

  static String _hookJs(String postCall) => '''
(function() {
  if (window.__idWsHooked) return;
  window.__idWsHooked = true;
  function emit(hash) {
    if (!hash || typeof hash !== 'string') return;
    hash = hash.trim();
    if (hash.length < 16) return;
    $postCall
  }
  function scanText(t) {
    if (!t || typeof t !== 'string') return;
    try {
      var m = t.match(/(?:ws_session_auth_hash|session_auth_hash)["'=:\\s]+([A-Za-z0-9_:-]{16,})/);
      if (m && m[1]) emit(m[1]);
    } catch (_) {}
  }
  var origFetch = window.fetch;
  if (origFetch) {
    window.fetch = function() {
      return origFetch.apply(this, arguments).then(function(res) {
        try {
          var u = String((res && res.url) || '');
          if (u.indexOf('/login') !== -1 || u.indexOf('/Session') !== -1 || u.indexOf('/AuthToken') !== -1) {
            res.clone().text().then(scanText);
          }
        } catch (_) {}
        return res;
      });
    };
  }
  var origSend = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.send = function() {
    this.addEventListener('load', function() {
      try {
        var u = String(this.responseURL || '');
        if (u.indexOf('/login') !== -1 || u.indexOf('/Session') !== -1 || u.indexOf('/AuthToken') !== -1) {
          scanText(this.responseText || '');
        }
      } catch (_) {}
    });
    return origSend.apply(this, arguments);
  };
})();
''';

  static const String _clearStorageJs =
      '(function(){'
      'try{localStorage.clear();}catch(_){}'
      'try{sessionStorage.clear();}catch(_){}'
      '})();';

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _cookiePoll?.cancel();
    _messages?.cancel();
    _loadingSub?.cancel();
    _windows?.dispose();
    if (_viewProxySet) _setViewProxy(null).ignore();
    if (_proxyOpen) widget.core.api?.closeSignInProxy().ignore();
    super.dispose();
  }

  Future<void> _init() async {
    final api = widget.core.api;
    String? proxy;
    if (api != null) {
      try {
        proxy = await api.openSignInProxy(
          port: Platform.isWindows ? _windowsProxyPort : 0,
        );
        if (!mounted) {
          api.closeSignInProxy().ignore();
          return;
        }
        _proxyOpen = true;
      } on Exception {
        proxy = null;
      }
    }
    try {
      if (Platform.isWindows) {
        if (!_windowsEnvironmentReady) {
          try {
            await ww.WebviewController.initializeEnvironment(
              additionalArguments:
                  proxy == null ? null : '--proxy-server=$proxy',
            );
            _windowsEnvironmentReady = true;
            if (proxy != null) {
              _windowsProxyPort = _parseProxyPort(proxy);
            }
          } on PlatformException {
            // Already initialized.
            _windowsEnvironmentReady = true;
          }
        } else if (proxy != null && _windowsProxyPort > 0) {
          final actualPort = _parseProxyPort(proxy);
          if (actualPort != 0 && actualPort != _windowsProxyPort) {
            if (_proxyOpen) {
              api?.closeSignInProxy().ignore();
              _proxyOpen = false;
            }
            throw StateError(
              'Sign-in proxy port changed from $_windowsProxyPort to $actualPort; restart the app to rebind WebView2.',
            );
          }
        }
        final c = ww.WebviewController();
        try {
          await c.initialize();
          await c.setBackgroundColor(Colors.white);
          await c.setPopupWindowPolicy(ww.WebviewPopupWindowPolicy.sameWindow);
          await c.addScriptToExecuteOnDocumentCreated(_clearStorageOnceJs);
          await c.addScriptToExecuteOnDocumentCreated(
            _hookJs(
              'window.chrome.webview.postMessage({type:"ws_session",hash:hash});',
            ),
          );
          _messages = c.webMessage.listen((msg) {
            if (msg is Map && msg['type'] == 'ws_session') {
              _handleCapturedHash('${msg['hash'] ?? ''}');
            }
          });
          _loadingSub = c.loadingState.listen((s) {
            if (mounted && s == ww.LoadingState.navigationCompleted) {
              setState(() => _loading = false);
            }
          });
          await c.clearCookies();
          await c.loadUrl(_loginUrl);
        } catch (_) {
          await _messages?.cancel();
          _messages = null;
          await _loadingSub?.cancel();
          _loadingSub = null;
          await c.dispose();
          rethrow;
        }
        if (!mounted) {
          await _messages?.cancel();
          _messages = null;
          await _loadingSub?.cancel();
          _loadingSub = null;
          await c.dispose();
          return;
        }
        setState(() => _windows = c);
        _startCookiePoll();
      } else {
        if (proxy != null) {
          final set = await _setViewProxy(proxy);
          if (!mounted) {
            if (set) _setViewProxy(null).ignore();
            return;
          }
          _viewProxySet = set;
        }
        final hook = _hookJs('IceDragonWS.postMessage(hash);');
        late final wf.WebViewController c;
        c = wf.WebViewController()
          ..setJavaScriptMode(wf.JavaScriptMode.unrestricted)
          ..setBackgroundColor(Colors.white)
          ..addJavaScriptChannel(
            'IceDragonWS',
            onMessageReceived: (m) => _handleCapturedHash(m.message),
          )
          ..setNavigationDelegate(
            wf.NavigationDelegate(
              onPageStarted: (_) {
                if (mounted) setState(() => _loading = true);
                c.runJavaScript(hook);
              },
              onPageFinished: (_) async {
                if (mounted) setState(() => _loading = false);
                await c.runJavaScript(hook);
              },
              onWebResourceError: (err) {
                if (err.isForMainFrame == true && mounted) {
                  setState(() {
                    _loading = false;
                    _error = err.description;
                  });
                }
              },
            ),
          );
        if (Platform.isAndroid) {
          await AndroidCore.clearWebViewData();
        }
        await wf.WebViewCookieManager().clearCookies();
        await c.clearCache();
        await c.clearLocalStorage();
        await c.loadRequest(Uri.parse(_loginUrl));
        if (!mounted) return;
        setState(() => _view = c);
        _startCookiePoll();
      }
    } on Exception catch (e) {
      if (mounted) setState(() => _error = '$e');
    } on StateError catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  void _startCookiePoll() {
    _cookiePoll?.cancel();
    _cookiePoll = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _pollSessionQuietly(),
    );
  }

  Future<String> _readSessionText() async {
    try {
      if (Platform.isWindows && _windows != null) {
        return '${await _windows!.executeScript(_readSessionJs) ?? ''}';
      } else if (_view != null) {
        return '${await _view!.runJavaScriptReturningResult(_readSessionJs)}';
      }
    } catch (_) {}
    return '';
  }

  Future<void> _pollSessionQuietly() async {
    if (_polling || _completing || !mounted) return;
    _polling = true;
    try {
      final text = await _readSessionText();
      final match = _sessionHashPattern.firstMatch(text);
      if (match != null && mounted && !_completing) {
        final found = match.group(1)!.trim();
        if (!_failedHashes.contains(found)) {
          await _handleCapturedHash(found);
        }
      }
    } finally {
      _polling = false;
    }
  }

  Future<void> _handleCapturedHash(String rawHash) async {
    final hash = rawHash.trim();
    if (_completing || hash.length < 16 || !mounted) return;
    _cookiePoll?.cancel();
    _cookiePoll = null;
    setState(() => _completing = true);
    try {
      final st = await widget.core.windscribeLogin(
        username: '',
        password: '',
        label: widget.label,
        sessionAuthHash: hash,
      );
      if (mounted) Navigator.of(context).pop(st);
    } on Exception catch (e) {
      _failedHashes.add(hash);
      if (mounted) {
        setState(() {
          _completing = false;
          _error = '$e';
        });
        _startCookiePoll();
      }
    }
  }

  Future<void> _switchAccount() async {
    if (_completing) return;
    _failedHashes.clear();
    _startCookiePoll();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (Platform.isWindows && _windows != null) {
        await _windows!.executeScript(_clearStorageJs);
        await _windows!.clearCookies();
        await _windows!.loadUrl('https://windscribe.com/logout');
        await Future<void>.delayed(const Duration(milliseconds: 900));
        if (!mounted || _windows == null) return;
        await _windows!.clearCookies();
        await _windows!.loadUrl(_loginUrl);
      } else if (_view != null) {
        await _view!.runJavaScript(_clearStorageJs);
        if (Platform.isAndroid) {
          await AndroidCore.clearWebViewData();
        }
        await wf.WebViewCookieManager().clearCookies();
        await _view!.clearCache();
        await _view!.clearLocalStorage();
        await _view!.loadRequest(Uri.parse('https://windscribe.com/logout'));
        await Future<void>.delayed(const Duration(milliseconds: 900));
        if (!mounted || _view == null) return;
        if (Platform.isAndroid) {
          await AndroidCore.clearWebViewData();
        }
        await wf.WebViewCookieManager().clearCookies();
        await _view!.loadRequest(Uri.parse(_loginUrl));
      }
    } catch (_) {
      // Best-effort clear; still reload login URL below.
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _probeManualSession() async {
    final text = await _readSessionText();
    final match = _sessionHashPattern.firstMatch(text);
    if (match != null) {
      await _handleCapturedHash(match.group(1)!);
      return;
    }
    if (!mounted) return;
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isFa
              ? 'هنوز سشن ویندسکرایب پیدا نشد؛ ابتدا در صفحه سایت وارد اکانت شوید.'
              : 'No Windscribe session detected yet; complete sign-in in the page first.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final view = Platform.isWindows
        ? (_windows != null ? ww.Webview(_windows!) : null)
        : (_view != null ? wf.WebViewWidget(controller: _view!) : null);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          isFa ? 'ورود با وب (ویندسکرایب)' : 'Windscribe Web Sign-in',
        ),
        actions: [
          IconButton(
            key: const Key('windscribe_web_logout_btn'),
            tooltip: isFa ? 'خروج / ورود با اکانت دیگر' : 'Switch account',
            onPressed: _completing ? null : _switchAccount,
            icon: const Icon(Icons.logout_rounded, size: 19),
          ),
          TextButton.icon(
            onPressed: _completing ? null : _probeManualSession,
            icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
            label: Text(isFa ? 'تایید ورود' : 'Verify Login'),
          ),
        ],
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(isFa ? 'بازگشت' : 'Back'),
                    ),
                  ],
                ),
              ),
            )
          : Stack(
              children: [
                if (view != null) Positioned.fill(child: view),
                if (_loading || _completing || view == null)
                  const Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: LinearProgressIndicator(),
                  ),
              ],
            ),
    );
  }
}
