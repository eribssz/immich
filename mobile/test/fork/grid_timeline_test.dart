import 'dart:math' as math;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/config/app_config.dart';
import 'package:immich_mobile/domain/models/config/timeline_config.dart';
import 'package:immich_mobile/domain/models/events.model.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/domain/utils/event_stream.dart';
import 'package:immich_mobile/fork/bar_hides_on_scroll.dart';
import 'package:immich_mobile/fork/day_pill.dart';
import 'package:immich_mobile/fork/grid_groups.dart';
import 'package:immich_mobile/fork/grid_rows.dart';
import 'package:immich_mobile/fork/grid_source.dart';
import 'package:immich_mobile/presentation/widgets/images/thumbnail_tile.widget.dart';
import 'package:immich_mobile/presentation/widgets/timeline/header.widget.dart';
import 'package:immich_mobile/presentation/widgets/timeline/scrubber.widget.dart';
import 'package:immich_mobile/presentation/widgets/timeline/timeline.widget.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/providers/timeline/multiselect.provider.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:mocktail/mocktail.dart';

import '../fixtures/asset.stub.dart';
import '../unit/presentation/presentation_context.dart';

const _shapes = [(4000, 3000), (3000, 4000), (3000, 4000), (1080, 2400), (4000, 3000), (9000, 2000), (3000, 3000)];

void main() {
  const count = 400;
  // Newest first, 1 to 9 photos a day, over this year and the last ones
  final buckets = <TimeBucket>[];
  final assets = <BaseAsset>[];
  final now = DateTime.now();
  final random = math.Random(3);
  for (int day = 0; assets.length < count; day++) {
    final date = DateTime(now.year, 3, 20 - day * 3);
    final n = math.min(1 + random.nextInt(9), count - assets.length);
    buckets.add(TimeBucket(date: date, assetCount: n));
    for (int i = 0; i < n; i++) {
      final (width, height) = _shapes[random.nextInt(_shapes.length)];
      assets.add(
        LocalAssetStub.image1.copyWith(id: 'a${assets.length}', width: width, height: height, createdAt: date),
      );
    }
  }
  DateTime dayOf(int index) => assets[index].createdAt;

  setUpAll(() async {
    registerFallbackValue(LocalAssetStub.image1);
    await initializeDateFormatting();
  });

  Future<void> pumpPage(
    WidgetTester tester, {
    int columns = 3,
    ForkGridKind? kind = ForkGridKind.photos,
    GroupAssetsBy groupBy = GroupAssetsBy.day,
    bool withScrubber = false,
    bool failRatios = false,
    Size size = const Size(1206, 2622),
    double pixelRatio = 3,
  }) async {
    final context = await PresentationContext.create();
    addTearDown(context.dispose);
    when(() => context.service.asset.service.watchAsset(any())).thenAnswer((_) => const Stream.empty());
    tester.view.devicePixelRatio = pixelRatio;
    tester.view.physicalSize = size;
    tester.view.padding = const FakeViewPadding(top: 90, bottom: 72);
    addTearDown(tester.view.reset);
    forkBarHidden.value = false;

    final service = TimelineService((
      assetSource: (i, n) async => assets.sublist(i, math.min(i + n, assets.length)),
      bucketSource: () => Stream.value(buckets),
      origin: TimelineOrigin.main,
    ));
    addTearDown(service.dispose);
    if (kind != null) {
      service.useForkGrid(
        kind,
        () async => failRatios ? throw StateError('no') : [for (final a in assets) forkRatio(a.width, a.height)],
      );
    }

    final router = RootStackRouter.build(
      routes: [
        AutoRoute(
          initial: true,
          page: PageInfo(
            'Timeline',
            builder: (_) => Scaffold(
              extendBody: true,
              body: ForkBarScrollListener(
                child: Timeline(
                  withScrubber: withScrubber,
                  bottomSheet: const SizedBox.shrink(),
                  topSliverWidget: const SliverToBoxAdapter(child: SizedBox(height: 200, child: Text('memories'))),
                  appBar: kind == ForkGridKind.album
                      ? const SliverAppBar(pinned: true, expandedHeight: 400, title: Text('album'))
                      : const SliverAppBar(floating: true, snap: true, title: Text('photos')),
                ),
              ),
              bottomNavigationBar: const ForkSlidingBar(
                activeIndex: 0,
                child: SizedBox(height: 60, child: Center(child: Text('bar'))),
              ),
            ),
          ),
        ),
      ],
    );

    await tester.pumpTestWidget(
      context,
      Router.withConfig(config: router.config()),
      overrides: [
        timelineServiceProvider.overrideWithValue(service),
        appConfigProvider.overrideWithValue(
          AppConfig(
            timeline: TimelineConfig(tilesPerRow: columns, groupAssetsBy: groupBy),
          ),
        ),
      ],
      expectSettle: false,
    );
    await tester.pumpAndSettle();
  }

  ScrollPosition position(WidgetTester tester) => tester
      .state<ScrollableState>(find.descendant(of: find.byType(Timeline), matching: find.byType(Scrollable)).first)
      .position;

  Map<int, Rect> tiles(WidgetTester tester) => {
    for (final element in find.byType(ThumbnailTile).evaluate())
      if ((element.widget as ThumbnailTile).asset case final LocalAsset asset)
        int.parse(asset.id.substring(1)): tester.getRect(find.byWidget(element.widget)),
  };

  int firstBelow(WidgetTester tester, double y) =>
      (tiles(tester).entries.where((e) => e.value.bottom > y).map((e) => e.key).toList()..sort()).first;

  double pillOpacity(WidgetTester tester) {
    final pill = find.descendant(of: find.byType(ForkDayPill), matching: find.byType(AnimatedOpacity)).evaluate();
    final shown = pill.where(
      (e) => find.descendant(of: find.byWidget(e.widget), matching: find.byType(Material)).evaluate().isNotEmpty,
    );
    return shown.isEmpty ? 0 : (shown.last.widget as AnimatedOpacity).opacity;
  }

  for (final columns in [2, 3]) {
    testWidgets('$columns per row: whole photos in full rows', (tester) async {
      await pumpPage(tester, columns: columns);
      position(tester).jumpTo(1500);
      await tester.pumpAndSettle();
      final shown = tiles(tester);
      expect(shown.length, greaterThan(3));
      final rows = <double, List<Rect>>{};
      shown.forEach((index, rect) {
        expect(
          rect.width / rect.height,
          closeTo(forkRatio(assets[index].width, assets[index].height), 0.02),
          reason: 'photo $index is not cropped',
        );
        rows.putIfAbsent(rect.top, () => []).add(rect);
      });
      for (final row in rows.values) {
        expect(row.map((r) => r.right).reduce(math.max), lessThanOrEqualTo(402.01));
      }
      expect(rows.values.where((row) => (row.map((r) => r.right).reduce(math.max) - 402).abs() < 0.1), isNotEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a tablet fits more photos per row, a phone held sideways does not', (tester) async {
    const sideways = Size(2560, 1600);
    const upright = Size(1600, 2560);
    // Level, screen, whole photos or squares, photos per row or row height
    for (final (level, size, whole, expected) in [
      (2, sideways, true, 2560 / 2.125 * 0.364),
      (3, sideways, true, 230.0),
      (4, sideways, false, 6.0),
      (5, sideways, false, 8.0),
      (6, sideways, false, 10.0),
      (2, upright, true, 1600 / 2.125 * 0.364),
      (3, upright, true, 1600 / 2.125 * 0.305),
      (4, upright, false, 4.0),
      (5, upright, false, 5.0),
      (6, upright, false, 6.0),
    ]) {
      await pumpPage(tester, columns: level, size: size, pixelRatio: 2.125);
      position(tester).jumpTo(1500);
      await tester.pumpAndSettle();
      final width = size.width / 2.125;
      final shown = tiles(tester);
      expect(shown, isNotEmpty);
      if (whole) {
        for (final MapEntry(key: index, value: rect) in shown.entries) {
          expect(rect.width / rect.height, closeTo(forkRatio(assets[index].width, assets[index].height), 0.02));
        }
        final rows = {for (final rect in shown.values) rect.top: rect.height}.values.toList();
        final average = rows.fold<double>(0, (sum, h) => sum + h) / rows.length;
        expect(average, inInclusiveRange(expected * 0.7, expected * 1.35), reason: 'level $level on $size');
      } else {
        for (final rect in shown.values) {
          expect(rect.width, closeTo((width - 2 * (expected - 1)) / expected, 0.01), reason: 'level $level on $size');
          expect(rect.height, closeTo(rect.width, 0.01));
        }
      }
      // The place is found again at every level
      EventStream.shared.emit(ViewerClosedEvent(assets[300]));
      await tester.pumpAndSettle();
      expect(tiles(tester), contains(300));
      await tester.pumpWidget(const SizedBox());
    }
    await pumpPage(tester, columns: 5, size: const Size(2622, 1206));
    position(tester).jumpTo(600);
    await tester.pumpAndSettle();
    expect(tiles(tester).values.first.width, closeTo((874 - 8) / 5, 0.01));
  });

  testWidgets('squares stay at 4 per row, in other grids, and if the shapes cannot be read', (tester) async {
    for (final (columns, kind, fail) in [
      (4, ForkGridKind.photos, false),
      (3, null, false),
      (3, ForkGridKind.photos, true),
    ]) {
      await pumpPage(tester, columns: columns, kind: kind, failRatios: fail);
      final tile = (402 - 2 * (columns - 1)) / columns;
      for (final rect in tiles(tester).values) {
        expect(rect.width, closeTo(tile, 0.01));
        expect(rect.height, closeTo(tile, 0.01));
      }
      expect(find.byType(ForkGroupsToggle), findsOneWidget);
      expect(find.text('Days'), kind == null ? findsNothing : findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a closed viewer brings its photo into view', (tester) async {
    await pumpPage(tester);
    for (final index in [250, 120, 399, 3]) {
      EventStream.shared.emit(ViewerClosedEvent(assets[index]));
      await tester.pumpAndSettle();
      final rect = tiles(tester)[index]!;
      expect(rect.top, greaterThanOrEqualTo(30));
      expect(rect.bottom, lessThanOrEqualTo(874 - 60 + 0.01));
    }
  });

  testWidgets('the toggle in Photos removes the headers and brings them back, staying at the top', (tester) async {
    for (final columns in [3, 4]) {
      await pumpPage(tester, columns: columns);
      expect(find.byType(TimelineHeader), findsWidgets);
      position(tester).jumpTo(60);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Days'));
      await tester.pumpAndSettle();
      expect(find.byType(TimelineHeader), findsNothing);
      expect(find.byType(ForkMonthToggleRow), findsOneWidget);
      expect(position(tester).pixels, 60);
      position(tester).jumpTo(0);
      await tester.pumpAndSettle();
      expect(find.text('All'), findsOneWidget);
      // No spaces between days: photos run on
      final shown = tiles(tester);
      final indexes = shown.keys.toList()..sort();
      expect(indexes, List.generate(indexes.length, (i) => i));
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(find.byType(TimelineHeader), findsWidgets);
      expect(find.text('Days'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('switching groups inside an album keeps the same photos on screen', (tester) async {
    for (final columns in [2, 3, 5]) {
      await pumpPage(tester, columns: columns, kind: ForkGridKind.album);
      expect(find.text('Days'), findsNothing);
      position(tester).jumpTo(3000);
      await tester.pumpAndSettle();
      const barBottom = 30.0 + kToolbarHeight;
      final container = ProviderScope.containerOf(tester.element(find.byType(ForkDayPill)));
      for (int i = 0; i < 2; i++) {
        final before = firstBelow(tester, barBottom);
        container.read(forkGroupsProvider(ForkGridKind.album).notifier).toggle();
        await tester.pumpAndSettle();
        final after = firstBelow(tester, barBottom);
        expect((after - before).abs(), lessThanOrEqualTo(columns * 2), reason: '$columns per row, switch $i');
      }
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('the pill shows the day of the top photos while a finger scrolls, then goes away', (tester) async {
    for (final kind in [ForkGridKind.photos, ForkGridKind.album]) {
      await pumpPage(tester, kind: kind);
      expect(pillOpacity(tester), 0);
      final gesture = await tester.startGesture(const Offset(200, 700));
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump();
      expect(pillOpacity(tester), 0, reason: 'not over the memories');
      for (int i = 0; i < 40; i++) {
        await gesture.moveBy(const Offset(0, -30));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(pillOpacity(tester), 1);
      final list = tester.renderObject<RenderSliver>(
        find.byWidgetPredicate((w) => w.runtimeType.toString() == 'SliverSegmentedList'),
      );
      final top = math.max(30.0, list.constraints.overlap);
      final label = forkDayLabel(dayOf(firstBelow(tester, top)));
      expect(find.descendant(of: find.byType(ForkDayPill), matching: find.text(label)), findsWidgets);
      await gesture.up();
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      await tester.pump(kForkDayPillStays + const Duration(milliseconds: 400));
      expect(pillOpacity(tester), 0);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('no pill when grouped by month, in other grids, or on jumps', (tester) async {
    for (final (kind, groupBy) in [(ForkGridKind.photos, GroupAssetsBy.month), (null, GroupAssetsBy.day)]) {
      await pumpPage(tester, kind: kind, groupBy: groupBy);
      if (kind != null) {
        expect(find.text('Months'), findsOneWidget);
      }
      await tester.drag(find.byType(Timeline), const Offset(0, -600));
      await tester.pump();
      expect(pillOpacity(tester), 0);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    }
    await pumpPage(tester);
    for (int i = 0; i < 20; i++) {
      position(tester).jumpTo(1000.0 + i * 200);
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(pillOpacity(tester), 0);
    await tester.pumpAndSettle();
  });

  testWidgets('dragging the scroll handle shows no day pill and keeps the month label', (tester) async {
    await pumpPage(tester, withScrubber: true);
    await tester.drag(find.byType(Timeline), const Offset(0, -600));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 900));
    await tester.drag(find.byType(Timeline), const Offset(0, -200));
    await tester.pump();
    expect(pillOpacity(tester), 1);
    await tester.pump(const Duration(milliseconds: 850));
    expect(pillOpacity(tester), 0);
    expect(find.byType(Scrubber), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('the year shows for other years', (tester) async {
    expect(forkDayLabel(DateTime(2019, 5, 4)), contains('2019'));
    expect(forkDayLabel(DateTime(now.year, 5, 4)), isNot(contains('${now.year}')));
  });

  testWidgets('selecting photos: whole photos can be picked, the toggle hides', (tester) async {
    await pumpPage(tester);
    position(tester).jumpTo(250);
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(ForkDayPill)));
    final first = tiles(tester).entries.firstWhere((e) => e.value.top > 150 && e.value.bottom < 700).key;
    await tester.longPressAt(tiles(tester)[first]!.center);
    await tester.pumpAndSettle();
    expect(container.read(multiSelectProvider).selectedAssets.map((a) => (a as LocalAsset).id), ['a$first']);
    expect(find.text('Days'), findsNothing);
    // Hold and drag over the next photos selects everything in between
    final gesture = await tester.startGesture(tiles(tester)[first]!.center);
    await tester.pump(const Duration(milliseconds: 700));
    final last = tiles(tester).entries.lastWhere((e) => e.value.bottom < 700).key;
    await gesture.moveTo(tiles(tester)[last]!.center);
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveBy(const Offset(1, 0));
    await tester.pumpAndSettle();
    await gesture.up();
    await tester.pumpAndSettle();
    final picked = container.read(multiSelectProvider).selectedAssets.map((a) => (a as LocalAsset).id).toSet();
    expect(picked, containsAll([for (int i = first + 1; i <= last; i++) 'a$i']));
    container.read(multiSelectProvider.notifier).reset();
    await tester.pumpAndSettle();
  });

  testWidgets('the bottom bar hides on the way down and returns on the way up', (tester) async {
    await pumpPage(tester);
    final home = tester.getRect(find.text('bar')).top;
    Future<void> drag(double dy) async {
      await tester.dragFrom(const Offset(200, 450), Offset(0, dy));
      await tester.pumpAndSettle();
    }

    await drag(-400);
    expect(tester.getRect(find.text('bar')).top, greaterThan(home + 50));
    expect(tester.getRect(find.text('bar')).top, greaterThanOrEqualTo(874));
    await drag(60);
    expect(tester.getRect(find.text('bar')).top, home);
    await drag(-300);
    expect(forkBarHidden.value, isTrue);
    // Tapping Photos or jumping to the top brings it back too
    EventStream.shared.emit(const ScrollToTopEvent());
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('bar')).top, home);
    // The last photos end above the bar
    position(tester).jumpTo(position(tester).maxScrollExtent);
    await tester.pumpAndSettle();
    expect(tiles(tester)[count - 1]!.bottom, lessThanOrEqualTo(874 - 60 + 0.01));
  });
}
