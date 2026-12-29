import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// Stands in for the web view of the phone and for its browser.
class FakeWebViews extends InAppWebViewPlatform {
  /// Every page the app opened. The last one is on screen.
  final List<FakePage> pages = [];
  FakePage get page => pages.last;

  /// What the app handed to the browser of the phone.
  final List<Uri> openedOutside = [];

  static FakeWebViews install() {
    final views = FakeWebViews();
    InAppWebViewPlatform.instance = views;
    return views;
  }

  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) => _PlatformView(params, this);

  @override
  PlatformInAppBrowser createPlatformInAppBrowserStatic() => _Browser(this);
}

/// The page in the web view. It talks to the app as the real one does.
class FakePage extends PlatformInAppWebViewController {
  FakePage(this.address)
    : url = address,
      super.implementation(
        const PlatformInAppWebViewControllerCreationParams(id: 0),
      );

  /// What the app opened, and where the page went since.
  final Uri address;
  Uri url;
  final List<String> scripts = [];

  late PlatformInAppWebViewWidgetCreationParams app;
  final _handlers = <String, JavaScriptHandlerCallback>{};

  Future<Object?> call(String name, [List<Object?> arguments = const []]) =>
      Future.sync(() => _handlers[name]!(arguments));

  /// Without loading anything, as the router of the page does it.
  void moveTo(String path) {
    url = address.resolve(path);
    app.onUpdateVisitedHistory!(
      app.controllerFromPlatform!(this),
      WebUri.uri(url),
      false,
    );
  }

  /// A link is tapped. True: the page may follow it itself.
  Future<bool> follow(String link) async {
    final policy = await app.shouldOverrideUrlLoading!(
      app.controllerFromPlatform!(this),
      NavigationAction(
        request: URLRequest(url: WebUri(link)),
        isForMainFrame: true,
      ),
    );
    return policy == NavigationActionPolicy.ALLOW;
  }

  @override
  void addJavaScriptHandler({
    required String handlerName,
    required JavaScriptHandlerCallback callback,
  }) => _handlers[handlerName] = callback;

  @override
  Future<WebUri?> getUrl() async => WebUri.uri(url);

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async => scripts.add(source);
}

class _PlatformView extends PlatformInAppWebViewWidget {
  _PlatformView(super.params, this.views) : super.implementation();

  final FakeWebViews views;

  @override
  Widget build(BuildContext context) => _View(params: params, views: views);

  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) =>
      params.controllerFromPlatform!(controller) as T;

  @override
  void dispose() {}
}

class _View extends StatefulWidget {
  const _View({required this.params, required this.views});

  final PlatformInAppWebViewWidgetCreationParams params;
  final FakeWebViews views;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  late final page = FakePage(widget.params.initialUrlRequest!.url!.uriValue)
    ..app = widget.params;

  @override
  void initState() {
    super.initState();
    widget.views.pages.add(page);
    widget.params.onWebViewCreated!(
      widget.params.controllerFromPlatform!(page),
    );
  }

  @override
  Widget build(BuildContext context) => const Text('the page');
}

class _Browser extends PlatformInAppBrowser {
  _Browser(this.views)
    : super.implementation(const PlatformInAppBrowserCreationParams());

  final FakeWebViews views;

  @override
  Future<void> openWithSystemBrowser({required WebUri url}) async =>
      views.openedOutside.add(url.uriValue);
}
