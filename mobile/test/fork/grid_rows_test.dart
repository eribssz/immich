import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/fork/grid_rows.dart';
import 'package:immich_mobile/fork/grid_segment.dart';
import 'package:immich_mobile/fork/grid_source.dart';
import 'package:immich_mobile/presentation/widgets/timeline/segment.model.dart';

const _width = 411.0;
const _spacing = 2.0;

List<double> _ratios(int count, [int seed = 1]) {
  final random = math.Random(seed);
  const shapes = [4 / 3, 3 / 4, 3 / 4, 16 / 9, 9 / 16, 1.0, 9 / 20, 4.5];
  return List.generate(count, (_) => shapes[random.nextInt(shapes.length)]);
}

List<ForkRow> _rows(List<double> ratios, [int columns = 3]) => forkWholeRows(
  ratios,
  start: 0,
  end: ratios.length,
  width: _width,
  spacing: _spacing,
  target: _width * (columns >= 3 ? 0.364 : 0.57),
);

double _used(List<double> ratios, ForkRow row) {
  final shapes = ratios.sublist(row.firstAsset, row.firstAsset + row.count);
  final widths = forkTileWidths(shapes, row, width: _width, spacing: _spacing);
  return widths.fold<double>(0, (sum, w) => sum + w) + _spacing * (widths.length - 1);
}

void main() {
  for (final columns in [2, 3]) {
    test('$columns per row: every photo once, in order, full rows, whole shapes', () {
      final ratios = _ratios(5000);
      final rows = _rows(ratios, columns);
      int next = 0;
      for (final row in rows) {
        expect(row.firstAsset, next);
        next += row.count;
        if (row.fillsWidth) {
          expect(_used(ratios, row), closeTo(_width, 0.01));
          final shapes = ratios.sublist(row.firstAsset, row.firstAsset + row.count);
          final widths = forkTileWidths(shapes, row, width: _width, spacing: _spacing);
          for (int i = 0; i < shapes.length; i++) {
            expect(widths[i] / row.height, closeTo(shapes[i], 0.001));
          }
        } else {
          expect(row, rows.last);
        }
      }
      expect(next, ratios.length);
      expect(ratios.length / rows.length, inInclusiveRange(columns - 0.9, columns + 0.9));
    });
  }

  test('a day with one or two photos keeps the normal size', () {
    final many = _rows(_ratios(300));
    final normal = many.fold<double>(0, (sum, row) => sum + row.height) / many.length;
    for (final ratios in [
      [3 / 4],
      [3 / 4, 3 / 4],
      [9 / 20],
    ]) {
      final row = _rows(ratios).single;
      expect(row.fillsWidth, isFalse);
      expect(row.height, inInclusiveRange(normal * 0.7, normal * 1.3));
      expect(_used(ratios, row), lessThan(_width));
    }
  });

  test('a panorama gets a row of its own', () {
    final rows = _rows([3 / 4, 3 / 4, 3 / 4, 5.0, 3 / 4, 3 / 4, 3 / 4]);
    expect(rows.singleWhere((row) => row.firstAsset == 3).count, 1);
  });

  test('a photo with another shape than expected still never runs off the screen', () {
    final row = _rows([4 / 3, 3 / 4, 1.0]).first;
    final widths = forkTileWidths(List.filled(row.count, 6.0), row, width: _width, spacing: _spacing);
    expect(widths.fold<double>(0, (sum, w) => sum + w), lessThanOrEqualTo(_width));
  });

  test('reads the shapes from the database text', () {
    expect(forkParseRatios(''), isEmpty);
    expect(forkParseRatios('1333,750,0,100,90000'), [1.333, 0.75, 1, kForkMinRatio, kForkMaxRatio]);
  });

  final buckets = [
    TimeBucket(date: DateTime(2026, 12, 19), assetCount: 7),
    TimeBucket(date: DateTime(2026, 12, 18), assetCount: 1),
    TimeBucket(date: DateTime(2026, 11, 2), assetCount: 23),
    TimeBucket(date: DateTime(2025, 11, 1), assetCount: 2),
  ];

  for (final grouped in [true, false]) {
    for (final whole in [true, false]) {
      test('segments join without gaps (grouped: $grouped, whole: $whole)', () {
        final segments = forkBuildSegments(
          buckets,
          ratios: whole ? _ratios(33) : null,
          width: _width,
          spacing: _spacing,
          columnCount: 3,
          rowTarget: _width * 0.364,
          groupBy: GroupAssetsBy.day,
          grouped: grouped,
          withToggleRow: true,
        );
        double end = 0;
        int child = 0;
        int asset = 0;
        for (final segment in segments.cast<ForkGridSegment>()) {
          expect(segment.startOffset, closeTo(end, 0.001));
          expect(segment.firstIndex, child);
          expect(segment.firstAssetIndex, asset);
          end = segment.endOffset;
          child = segment.lastIndex + 1;
          asset += segment.bucket.assetCount;
          for (int i = segment.firstIndex; i <= segment.lastIndex; i++) {
            final top = segment.indexToLayoutOffset(i);
            expect(segments.findByIndex(i), segment);
            expect(segments.findByOffset(top + 0.5), segment);
            expect(segment.getMinChildIndexForScrollOffset(top + 0.5), i);
            expect(segment.getMaxChildIndexForScrollOffset(top + 0.5), i);
          }
        }
        expect(asset, 33);
        for (int i = 0; i < 33; i++) {
          final segment = segments.firstWhere((s) => i < s.firstAssetIndex + s.bucket.assetCount);
          final row = forkChildOfAsset(segment, i)!;
          expect(forkFirstAssetOfChild(segment, row), lessThanOrEqualTo(i));
        }
        if (grouped) {
          expect(segments, hasLength(4));
        } else {
          expect(segments.where((s) => s.headerExtent > 0), hasLength(1));
          expect((segments.last.bucket as TimeBucket).date.isAfter(DateTime(2025)), isTrue);
        }
      });
    }
  }

  test('no photos, no segments', () {
    for (final grouped in [true, false]) {
      expect(
        forkBuildSegments(
          const [],
          ratios: const [],
          width: _width,
          spacing: _spacing,
          columnCount: 3,
          rowTarget: _width * 0.364,
          groupBy: GroupAssetsBy.day,
          grouped: grouped,
          withToggleRow: true,
        ),
        isEmpty,
      );
    }
  });
}
