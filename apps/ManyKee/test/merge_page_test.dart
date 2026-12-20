import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:manykee/src/merge/merge_page.dart';
import 'package:manykee/src/merge/merge_service.dart';
import 'package:manykee/src/theme.dart';
import 'package:manyui/manyui.dart';

const _pathA = '/vaults/a.kdbx';
const _pathB = '/vaults/b.kdbx';
const _openAButton = 'Open vault A (this vault)';

class _FakeMergeService implements MergeService {
  _FakeMergeService({this.savesByDownload = false});

  static const acceptedPassword = 'correct';

  @override
  final bool savesByDownload;

  String? openedA;
  String? openedB;
  Uint8List? bytesA;
  Uint8List? bytesB;
  String? savedTo;
  Object? saveError;

  @override
  bool get bothOpen => openedA != null && openedB != null;

  @override
  Future<void> openA({
    required String filePath,
    required String password,
    Uint8List? bytes,
  }) async {
    if (password != acceptedPassword) {
      throw Exception('invalid credentials or corrupt database');
    }
    openedA = filePath;
    bytesA = bytes;
  }

  @override
  Future<void> openB({
    required String filePath,
    required String password,
    Uint8List? bytes,
  }) async {
    if (password != acceptedPassword) {
      throw Exception('invalid credentials or corrupt database');
    }
    openedB = filePath;
    bytesB = bytes;
  }

  @override
  Future<MergeResult> preview() async => _result();

  MergeResult _result() => MergeResult(
    entriesAdded: 0,
    entriesUpdated: 0,
    entriesDeleted: 0,
    entriesRelocated: 0,
    groupsAdded: 0,
    groupsUpdated: 0,
    groupsDeleted: 0,
    groupsRelocated: 0,
    totalChanges: 0,
    conflictsCount: 0,
    warningsCount: 0,
    warnings: const <String>[],
  );

  @override
  bool isSourcePath(String path) => path == openedA || path == openedB;

  @override
  Future<MergeServiceResult> saveMergedCopy({
    required String outputPath,
    required String outputPassword,
  }) async {
    if (isSourcePath(outputPath)) {
      throw ArgumentError.value(outputPath, 'outputPath');
    }
    final error = saveError;
    if (error != null) throw error;
    savedTo = outputPath;
    return MergeServiceResult(mergeResult: _result(), outputPath: outputPath);
  }

  @override
  void dispose() {}
}

class _FakeFilePicker extends FilePicker {
  _FakeFilePicker({this.pickPath, this.savePath, this.pickBytes});

  final String? pickPath;
  final String? savePath;
  final Uint8List? pickBytes;
  int saveFileCalls = 0;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    final path = pickPath;
    if (path == null) return null;
    return FilePickerResult(<PlatformFile>[
      PlatformFile(
        path: path,
        name: path.split('/').last,
        size: pickBytes?.length ?? 0,
        bytes: pickBytes,
      ),
    ]);
  }

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    saveFileCalls++;
    return savePath;
  }
}

Widget _harness(MergeService service, {Uint8List? bytesA}) {
  return ProviderScope(
    child: MWidgetsApp(
      theme: manyKeeLightTheme,
      debugShowCheckedModeBanner: false,
      home: MergeDatabasesPage(
        currentFilePath: _pathA,
        currentFileBytes: bytesA,
        createService: () => service,
      ),
    ),
  );
}

Future<void> _enterPasswordAndOpen(
  WidgetTester tester,
  String password,
  String buttonLabel,
) async {
  await tester.tap(find.byType(MTextField));
  await tester.pump();
  await tester.enterText(find.byType(EditableText), password);
  await tester.pump();
  await tester.ensureVisible(find.widgetWithText(MButton, buttonLabel));
  await tester.pump();
  await tester.tap(find.widgetWithText(MButton, buttonLabel));
  await tester.pump();
  await tester.pump();
}

Future<void> _reachConfirmStep(
  WidgetTester tester,
  _FakeMergeService service, {
  Uint8List? bytesA,
}) async {
  await tester.pumpWidget(_harness(service, bytesA: bytesA));
  await _enterPasswordAndOpen(tester, 'correct', _openAButton);
  expect(service.openedA, _pathA);

  await tester.tap(find.widgetWithText(MButton, 'Choose file…'));
  await tester.pump();
  await tester.pump();
  expect(find.text('b.kdbx'), findsOneWidget);
  await _enterPasswordAndOpen(tester, 'correct', 'Open vault B');
  expect(service.openedB, _pathB);
  expect(find.text('Review merge'), findsOneWidget);
  await tester.pump();
}

Future<void> _enterOutputPasswordAndConfirm(
  WidgetTester tester, {
  String button = 'Save merged copy',
}) async {
  await tester.tap(find.byType(MTextField));
  await tester.pump();
  await tester.enterText(find.byType(EditableText), 'new-password');
  await tester.pump();
  await tester.ensureVisible(find.widgetWithText(MButton, button));
  await tester.pump();
  await tester.tap(find.widgetWithText(MButton, button));
  await tester.pump();
  await tester.pump();
}

void main() {
  tearDown(() => FilePicker.platform = _FakeFilePicker());

  testWidgets('a failed open shows the friendly message, not the raw error', (
    tester,
  ) async {
    final service = _FakeMergeService();
    await tester.pumpWidget(_harness(service));

    await _enterPasswordAndOpen(tester, 'wrong', _openAButton);

    expect(
      find.text('Could not unlock the vault. Check the password.'),
      findsOneWidget,
    );
    expect(find.textContaining('invalid credentials'), findsNothing);
    expect(service.openedA, isNull);
    // Still on step A.
    expect(find.text(_openAButton), findsWidgets);
  });

  testWidgets('refuses to save the merged copy over database A', (
    tester,
  ) async {
    FilePicker.platform = _FakeFilePicker(pickPath: _pathB, savePath: _pathA);
    final service = _FakeMergeService();
    await _reachConfirmStep(tester, service);

    await tester.ensureVisible(
      find.widgetWithText(MButton, 'Choose destination…'),
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(MButton, 'Choose destination…'));
    await tester.pump();

    expect(find.textContaining('cannot overwrite vault A'), findsOneWidget);
    expect(find.text('Choose destination…'), findsOneWidget);
    expect(find.text(_pathA), findsNothing);
  });

  testWidgets('refuses a merged copy name that lands on an existing file', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('manykee-merge-');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/merged.kdbx').writeAsStringSync('last merge');
    FilePicker.platform = _FakeFilePicker(
      pickPath: _pathB,
      savePath: '${dir.path}/merged',
    );
    final service = _FakeMergeService();
    await _reachConfirmStep(tester, service);

    await tester.ensureVisible(
      find.widgetWithText(MButton, 'Choose destination…'),
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(MButton, 'Choose destination…'));
    await tester.pump();

    expect(
      find.text(
        'Could not use that file. merged.kdbx already exists. '
        'Choose another name.',
      ),
      findsOneWidget,
    );
    expect(find.text('Choose destination…'), findsOneWidget);
  });

  testWidgets('refuses to save the merged copy over database B', (
    tester,
  ) async {
    FilePicker.platform = _FakeFilePicker(pickPath: _pathB, savePath: _pathB);
    final service = _FakeMergeService();
    await _reachConfirmStep(tester, service);

    await tester.ensureVisible(
      find.widgetWithText(MButton, 'Choose destination…'),
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(MButton, 'Choose destination…'));
    await tester.pump();

    expect(find.textContaining('cannot overwrite vault A'), findsOneWidget);
    expect(find.text('Choose destination…'), findsOneWidget);
  });

  testWidgets('a failed save says so without the raw error', (tester) async {
    FilePicker.platform = _FakeFilePicker(
      pickPath: _pathB,
      savePath: '/vaults/merged.kdbx',
    );
    final service = _FakeMergeService()
      ..saveError = Exception('KeePassError(-4): Failed to save database: io');
    await _reachConfirmStep(tester, service);
    await tester.ensureVisible(
      find.widgetWithText(MButton, 'Choose destination…'),
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(MButton, 'Choose destination…'));
    await tester.pump();
    await _enterOutputPasswordAndConfirm(tester);

    expect(find.text('Could not save the merged copy.'), findsOneWidget);
    expect(find.textContaining('KeePassError'), findsNothing);
    expect(find.text('Merge complete'), findsNothing);
  });

  testWidgets('in the browser, merges picked bytes and downloads the copy', (
    tester,
  ) async {
    final bytesA = Uint8List.fromList(<int>[1, 2, 3]);
    final bytesB = Uint8List.fromList(<int>[4, 5, 6]);
    final picker = _FakeFilePicker(pickPath: _pathB, pickBytes: bytesB);
    FilePicker.platform = picker;
    final service = _FakeMergeService(savesByDownload: true);
    await _reachConfirmStep(tester, service, bytesA: bytesA);

    expect(service.bytesA, bytesA);
    expect(service.bytesB, bytesB);
    expect(find.text('Choose destination…'), findsNothing);
    expect(
      find.text('The merged copy downloads as merged.kdbx.'),
      findsOneWidget,
    );

    expect(find.text('Nothing has been saved yet.'), findsOneWidget);
    // No changes reads as one line, with no tinted panel inside the card.
    expect(find.text('No differences found.'), findsOneWidget);
    expect(find.textContaining('Total changes'), findsNothing);
    expect(find.byType(MInsetPanel), findsNothing);
    await _enterOutputPasswordAndConfirm(
      tester,
      button: 'Download merged copy',
    );

    expect(picker.saveFileCalls, 0);
    expect(service.savedTo, 'merged.kdbx');
    expect(find.text('Merge complete'), findsOneWidget);
    expect(find.text('The merged vault was downloaded as:'), findsOneWidget);
  });

  testWidgets('saves the merged copy to a new file', (tester) async {
    FilePicker.platform = _FakeFilePicker(
      pickPath: _pathB,
      savePath: '/vaults/merged.kdbx',
    );
    final service = _FakeMergeService();
    await _reachConfirmStep(tester, service);

    await tester.ensureVisible(
      find.widgetWithText(MButton, 'Choose destination…'),
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(MButton, 'Choose destination…'));
    await tester.pump();
    expect(find.text('/vaults/merged.kdbx'), findsOneWidget);

    await tester.tap(find.byType(MTextField));
    await tester.pump();
    await tester.enterText(find.byType(EditableText), 'new-password');
    await tester.pump();
    await tester.ensureVisible(
      find.widgetWithText(MButton, 'Save merged copy'),
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(MButton, 'Save merged copy'));
    await tester.pump();
    await tester.pump();

    expect(service.savedTo, '/vaults/merged.kdbx');
    expect(find.text('Merge complete'), findsOneWidget);
  });
}
