import 'dart:async';
import 'dart:io';

import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/households/presentation/widgets/household_invite_qr_sheet.dart';

class _InviteFilePicker extends FilePickerPlatform {
  final saved = Completer<Uint8List>.sync();

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    List<String>? allowedExtensions,
    DarwinOptions darwinOptions = const DarwinOptions(),
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    expect(fileName, 'Moneko-invite-QR.png');
    expect(mimeType, 'image/png');
    saved.complete(bytes);
    return null; // Dismissed file picker permits another export action.
  }
}

void main() {
  const url = 'https://moneko.io/invites/space_Example123';

  testWidgets('QR download and share export the same PNG on a compact sheet', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(640, 880);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final previousFilePicker = FilePickerPlatform.instance;
    final filePicker = _InviteFilePicker();
    FilePickerPlatform.instance = filePicker;
    addTearDown(() => FilePickerPlatform.instance = previousFilePicker);

    final temporaryDirectory = Directory.systemTemp.createTempSync('test-qr');
    addTearDown(() => temporaryDirectory.deleteSync(recursive: true));
    const temporaryDirectoryChannel = MethodChannel(
      'plugins.flutter.io/path_provider',
    );
    const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
      final shared = Completer<Uint8List>.sync();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      temporaryDirectoryChannel,
      (_) async => temporaryDirectory.path,
    );
    messenger.setMockMethodCallHandler(shareChannel, (call) async {
      expect(call.method, 'shareFiles');
      final arguments = call.arguments as Map<Object?, Object?>;
      final path = (arguments['paths'] as List<Object?>).single as String;
      expect(path, endsWith('/Moneko-invite-QR.png'));
      expect(arguments['mimeTypes'], ['image/png']);
      expect(arguments['originWidth'], greaterThan(0));
      shared.complete(File(path).readAsBytesSync());
      return 'success';
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(temporaryDirectoryChannel, null);
      messenger.setMockMethodCallHandler(shareChannel, null);
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [currentUserIdProvider.overrideWithValue('owner')],
        child: MaterialApp(
          theme: ThemeData.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    showHouseholdInviteQr(context, url: url, userId: 'owner'),
                child: const Text('Open invite'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open invite'));
    await tester.pumpAndSettle();
    expect(find.text('Invitation QR code'), findsOneWidget);

    final download = find.text('Download QR image');
    await tester.ensureVisible(download);
    await tester.pumpAndSettle();
    expect(download.hitTestable(), findsOneWidget);
    final downloaded = await tester.runAsync(() async {
      await tester.tap(download);
      return filePicker.saved.future.timeout(const Duration(seconds: 5));
    });
    expect(downloaded, isNotNull);
    expect(downloaded!.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
    await tester.pumpAndSettle();

    final shareButton = find.text('Share QR image');
    await tester.ensureVisible(shareButton);
    await tester.pumpAndSettle();
    expect(shareButton.hitTestable(), findsOneWidget);
    final sharedPng = await tester.runAsync(() async {
      await tester.tap(shareButton);
      return shared.future.timeout(const Duration(seconds: 5));
    });
    expect(sharedPng, downloaded);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
