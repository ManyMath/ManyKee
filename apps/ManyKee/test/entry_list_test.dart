import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manyui/manyui.dart';
import 'package:manykee/src/vault/entry_list.dart';

Widget _list({String searchQuery = '', bool searchIndexReady = true}) {
  return MWidgetsApp(
    home: SizedBox(
      width: 360,
      height: 480,
      child: EntryList(
        entries: const [],
        selectedUuid: null,
        onSelect: (_) {},
        searchQuery: searchQuery,
        searchIndexReady: searchIndexReady,
        onSearchChanged: (_) {},
        onCreateEntry: () {},
      ),
    ),
  );
}

void main() {
  testWidgets('an empty group says so without repeating the add button', (
    tester,
  ) async {
    await tester.pumpWidget(_list());
    expect(find.text('No entries here yet'), findsOneWidget);
    expect(find.textContaining('Create an entry'), findsNothing);
  });

  testWidgets('a search that is still running says it is searching', (
    tester,
  ) async {
    await tester.pumpWidget(
      _list(searchQuery: 'bank', searchIndexReady: false),
    );
    expect(find.text('Searching…'), findsOneWidget);
    expect(find.textContaining('ndexing'), findsNothing);
  });

  testWidgets('a search with no results suggests what it matches', (
    tester,
  ) async {
    await tester.pumpWidget(_list(searchQuery: 'zzz'));
    expect(find.text('No matching entries'), findsOneWidget);
    expect(
      find.text('Try a different title, username, or URL.'),
      findsOneWidget,
    );
  });
}
