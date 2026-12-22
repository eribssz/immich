import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/fork/account_registry.dart';
import 'package:immich_mobile/fork/grid_groups.dart';
import 'package:immich_mobile/fork/grid_source.dart';

void main() {
  testWidgets('the album menu row switches groups for albums only', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: MenuAnchor(
              menuChildren: const [ForkGroupsMenuItem()],
              builder: (_, controller, _) => TextButton(onPressed: controller.open, child: const Text('menu')),
            ),
          ),
        ),
      ),
    );
    final container = ProviderScope.containerOf(tester.element(find.text('menu')));
    for (final expected in [false, true]) {
      await tester.tap(find.text('menu'));
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(find.byType(Switch)).value, !expected);
      await tester.tap(expected ? find.byType(Switch) : find.text('Group by date'));
      await tester.pumpAndSettle();
      expect(container.read(forkGroupsProvider(ForkGridKind.album)), expected);
      expect(container.read(forkGroupsProvider(ForkGridKind.photos)), isTrue);
      expect(find.byType(Switch), findsNothing);
    }
  });

  test('the choice is saved with the account, on for accounts saved before', () {
    final account = ForkAccount.fromJson({'id': 'x', 'dbName': 'y'});
    expect((account.groupPhotos, account.groupAlbums), (true, true));
    account.groupAlbums = false;
    final read = ForkAccount.fromJson(account.toJson());
    expect((read.groupPhotos, read.groupAlbums), (true, false));
  });
}
