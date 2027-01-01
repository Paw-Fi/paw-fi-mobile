import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// How the user leaves the review.
enum YearReviewExit { close, pockets }

/// The page of the review at dashboard.moneko.io, inside the app.
///
/// The app lends the page its sign-in: the page asks for it before each
/// request and gets the short-lived access token, never the one that renews
/// it. Only the review itself can be open here, so no other page can ask. The
/// other side of this is `api/app-bridge.ts` in moneko-desktop.
class YearReviewWebView extends StatefulWidget {
  const YearReviewWebView({
    super.key,
    required this.uri,
    required this.session,
    required this.onReady,
    required this.onFailed,
    required this.onColor,
    required this.onChanged,
    required this.onLeaving,
    required this.onLeave,
    required this.onLink,
  });

  final Uri uri;

  /// `accessToken`, `language` and `theme`, or null when nobody is signed in.
  final Future<Map<String, String>?> Function() session;

  /// The page has taken over. It shows by itself what is loading from here on.
  final VoidCallback onReady;

  /// The page could not be shown. This widget is of no more use then.
  final VoidCallback onFailed;

  /// The colour the page has at its edges now.
  final ValueChanged<Color> onColor;

  /// A tap on the page changed the user's records.
  final VoidCallback onChanged;

  /// The user wants to go, but a tap is still on its way to the server.
  final VoidCallback onLeaving;
  final ValueChanged<YearReviewExit> onLeave;

  /// A link that leads out of the review.
  final ValueChanged<Uri> onLink;

  /// How long the page may take to start before it counts as failed.
  static const patience = Duration(seconds: 25);

  /// How long a tap may keep the user from leaving.
  static const patienceToLeave = Duration(seconds: 10);

  @override
  State<YearReviewWebView> createState() => YearReviewWebViewState();
}

class YearReviewWebViewState extends State<YearReviewWebView> {
  InAppWebViewController? _controller;
  Timer? _patience;
  EdgeInsets _insets = EdgeInsets.zero;
  bool _isReady = false;
  bool _isOver = false;

  /// A tap is still on its way to the server. Closing the page would lose it.
  bool _isBusy = false;

  /// Where the user goes once that tap has arrived.
  YearReviewExit? _leaving;

  @override
  void initState() {
    super.initState();
    _log('loading ${widget.uri}');
    _patience = Timer(
      YearReviewWebView.patience,
      () => _fail('no start within ${YearReviewWebView.patience.inSeconds} s'),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final insets = MediaQuery.viewPaddingOf(context);
    if (insets == _insets) return;
    _insets = insets;
    if (_isReady) unawaited(_sendInsets());
  }

  @override
  void dispose() {
    _patience?.cancel();
    super.dispose();
  }

  /// Leaves once the last tap has reached the server. Asked again, it leaves at
  /// once.
  void leave(YearReviewExit exit) {
    if (!_isBusy || _leaving != null) return _end(() => widget.onLeave(exit));
    _leaving = exit;
    _patience = Timer(YearReviewWebView.patienceToLeave, () => leave(exit));
    widget.onLeaving();
  }

  void _end(VoidCallback tell) {
    if (_isOver || !mounted) return;
    _isOver = true;
    _patience?.cancel();
    tell();
  }

  /// In debug builds only, and never the sign-in.
  void _log(String message) {
    if (kDebugMode) debugPrint('[YearReview] $message');
  }

  void _fail(String reason) {
    _log('failed: $reason');
    final exit = _leaving;
    exit == null ? _end(widget.onFailed) : leave(exit);
  }

  bool _isReview(Uri? uri) =>
      uri != null &&
      uri.scheme == widget.uri.scheme &&
      uri.host == widget.uri.host &&
      uri.port == widget.uri.port &&
      uri.pathSegments.firstOrNull == widget.uri.pathSegments.first;

  /// Android tells a web page nothing about the bars it draws over it.
  Future<void> _sendInsets() async => _controller?.evaluateJavascript(
    source:
        "for (const [side, size] of [['top', ${_insets.top}], "
        "['bottom', ${_insets.bottom}]]) document.documentElement.style"
        ".setProperty('--app-inset-' + side, size + 'px')",
  );

  Future<Map<String, String>?> _session(List<dynamic> _) async {
    if (_isOver || !_isReview(await _controller?.getUrl())) return null;
    if (!_isReady) {
      _isReady = true;
      _log('the page has started');
      _patience?.cancel();
      await _sendInsets();
      if (mounted) widget.onReady();
    }
    final session = await widget.session();
    if (session == null) _log('no session for the page');
    return session;
  }

  void _listen(InAppWebViewController controller) {
    _controller = controller;
    void listen(String name, JavaScriptHandlerCallback callback) =>
        controller.addJavaScriptHandler(handlerName: name, callback: callback);

    listen('yearReviewSession', _session);
    listen('yearReviewColor', (arguments) {
      final color = _colorOf(arguments.firstOrNull);
      if (color != null && !_isOver && mounted) widget.onColor(color);
    });
    listen('yearReviewChanged', (_) => widget.onChanged());
    listen('yearReviewBusy', (arguments) {
      _isBusy = arguments.firstOrNull == true;
      final exit = _leaving;
      if (!_isBusy && exit != null) leave(exit);
    });
    listen(
      'yearReviewLeave',
      (arguments) => leave(
        arguments.firstOrNull == YearReviewExit.pockets.name
            ? YearReviewExit.pockets
            : YearReviewExit.close,
      ),
    );
  }

  static Color? _colorOf(Object? text) {
    if (text is! String || text.length != 7 || !text.startsWith('#')) {
      return null;
    }
    final value = int.tryParse(text.substring(1), radix: 16);
    return value == null ? null : Color(0xFF000000 | value);
  }

  @override
  Widget build(BuildContext context) {
    return InAppWebView(
      initialUrlRequest: URLRequest(url: WebUri.uri(widget.uri)),
      initialSettings: InAppWebViewSettings(
        useShouldOverrideUrlLoading: true,
        transparentBackground: true,
        supportZoom: false,
        disallowOverScroll: true,
        overScrollMode: OverScrollMode.NEVER,
        allowsBackForwardNavigationGestures: false,
        allowsLinkPreview: false,
        contentInsetAdjustmentBehavior:
            ScrollViewContentInsetAdjustmentBehavior.NEVER,
        allowFileAccess: false,
        allowContentAccess: false,
        geolocationEnabled: false,
      ),
      onWebViewCreated: _listen,
      shouldOverrideUrlLoading: (_, action) async {
        final uri = action.request.url;
        if (_isReview(uri)) return NavigationActionPolicy.ALLOW;
        if (uri != null && action.isForMainFrame) widget.onLink(uri.uriValue);
        return NavigationActionPolicy.CANCEL;
      },
      // The page can go elsewhere without loading anything: to the sign-in when
      // it has none, or to the dashboard. Neither belongs into the app.
      onUpdateVisitedHistory: (_, url, __) {
        if (url == null || _isReview(url)) return;
        url.path == '/dashboard'
            ? leave(YearReviewExit.close)
            : _fail('the page went to ${url.path}');
      },
      onReceivedError: (_, request, error) {
        final reason = '${error.type} ${error.description} (${request.url})';
        (request.isForMainFrame ?? true) ? _fail(reason) : _log(reason);
      },
      onReceivedHttpError: (_, request, response) {
        final reason = 'HTTP ${response.statusCode} (${request.url})';
        (request.isForMainFrame ?? true) ? _fail(reason) : _log(reason);
      },
      onConsoleMessage: (_, message) {
        if (message.messageLevel == ConsoleMessageLevel.ERROR) {
          _log('page error: ${message.message}');
        }
      },
      onWebContentProcessDidTerminate: (_) => _fail('the web view stopped'),
      onRenderProcessGone: (_, __) => _fail('the web view stopped'),
    );
  }
}
