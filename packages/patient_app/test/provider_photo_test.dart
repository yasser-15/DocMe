import 'dart:async';
import 'dart:io';

import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patient_app/features/discover/provider_card.dart';
import 'package:patient_app/features/provider/provider_photo.dart';

import 'fake_server.dart';

/// Answers every request with [status] and a small picture.
class _Web implements HttpClient {
  _Web(this.status);

  final int status;
  final asked = <Uri>[];

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    asked.add(url);
    return _Request(status);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Request implements HttpClientRequest {
  _Request(this.status);

  final int status;

  @override
  Future<HttpClientResponse> close() async => _Response(status);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.statusCode);

  @override
  final int statusCode;

  @override
  int get contentLength => tinyImage.length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> data)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(tinyImage as List<int>).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final osei = ProviderListing.fromRow(providers.first);

  Future<_Web> pump(WidgetTester tester, Widget widget, int status) async {
    final web = _Web(status);
    debugNetworkImageHttpClientProvider = () => web;
    imageCache.clear();
    await tester.runAsync(() async {
      await pumpScreen(tester, widget);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    // Checked before a test's tear-downs run.
    debugNetworkImageHttpClientProvider = null;
    expect(tester.takeException(), isNull);
    return web;
  }

  testWidgets('the list has the first photo instead of the initials', (
    tester,
  ) async {
    final account = accountFor(FakeServer());
    final web = await pump(
      tester,
      ProviderCard(listing: osei, account: account),
      200,
    );
    expect('${web.asked.single}', 'http://api.test/api/photos/p1/');
    expect(find.byType(InitialsAvatar), findsNothing);
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
    expect(find.text('4.8 on Google (128)'), findsOneWidget);

    // Not decoded in full.
    final image = tester.widget<Image>(find.byType(Image)).image;
    expect(
      (image as ResizeImage).width,
      48 * 1.5 * tester.view.devicePixelRatio,
    );
  });

  testWidgets('a photo that fails to load leaves the initials', (tester) async {
    final account = accountFor(FakeServer());
    await pump(tester, ProviderCard(listing: osei, account: account), 404);
    expect(find.text('AO'), findsOneWidget);

    await pump(
      tester,
      Center(
        child: ProviderGallery(provider: osei.provider, account: account),
      ),
      404,
    );
    expect(find.text('AO'), findsNWidgets(2));
  });

  testWidgets('the gallery has every photo', (tester) async {
    final web = await pump(
      tester,
      Center(
        child: ProviderGallery(
          provider: osei.provider,
          account: accountFor(FakeServer()),
        ),
      ),
      200,
    );
    expect(web.asked.map((url) => url.path), [
      '/api/photos/p1/',
      '/api/photos/p2/',
    ]);
    expect(find.byType(InitialsAvatar), findsNothing);
    expect(find.bySemanticsLabel('Photo 2 of 2'), findsOneWidget);
  });

  testWidgets('without a photo, asks for nothing', (tester) async {
    final web = await pump(
      tester,
      ProviderCard(
        listing: ProviderListing.fromRow(providers.last),
        account: accountFor(FakeServer()),
      ),
      200,
    );
    expect(web.asked, isEmpty);
    expect(find.text('LF'), findsOneWidget);
  });
}
