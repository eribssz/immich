// Immich Fork: grid segments with rows of any height, used for whole photos
// and for the grid without date headers.
//
// Without headers, each segment is a run of rows whose first photo is from the
// same day. So the scroll handle, "go to date" and the date pill still know
// the dates.
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:flutter/widgets.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/fork/grid_groups.dart';
import 'package:immich_mobile/fork/grid_rows.dart';
import 'package:immich_mobile/presentation/widgets/timeline/constants.dart';
import 'package:immich_mobile/presentation/widgets/timeline/fixed/segment.model.dart';
import 'package:immich_mobile/presentation/widgets/timeline/header.widget.dart';
import 'package:immich_mobile/presentation/widgets/timeline/segment.model.dart';
import 'package:immich_mobile/presentation/widgets/timeline/segment_builder.dart';

class ForkGridSegment extends Segment {
  final List<ForkRow> rows;

  /// Top of each row from the beginning of the timeline.
  final Float64List tops;
  final double width;
  final bool wholePhotos;

  /// The row with the month and the groups toggle, when there are no date headers.
  final bool isToggleRow;

  const ForkGridSegment({
    required super.firstIndex,
    required super.lastIndex,
    required super.startOffset,
    required super.endOffset,
    required super.firstAssetIndex,
    required super.bucket,
    required super.headerExtent,
    required super.spacing,
    required super.header,
    required this.rows,
    required this.tops,
    required this.width,
    required this.wholePhotos,
    this.isToggleRow = false,
  });

  bool get _hasHeader => headerExtent > 0;
  int get _firstRowIndex => _hasHeader ? firstIndex + 1 : firstIndex;

  @override
  double indexToLayoutOffset(int index) {
    final row = index - _firstRowIndex;
    if (row < 0) {
      return startOffset;
    }
    return row < rows.length ? tops[row] : tops.last + rows.last.height + spacing;
  }

  /// The last row that starts at or before [offset], or before it when [strict]. -1 if none.
  int _rowAt(double offset, {bool strict = false}) {
    int low = 0;
    int high = rows.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (strict ? tops[mid] < offset : tops[mid] <= offset) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low - 1;
  }

  int _childAt(int row) => row < 0 ? firstIndex : _firstRowIndex + row;

  @override
  int getMinChildIndexForScrollOffset(double scrollOffset) => _childAt(_rowAt(scrollOffset));

  @override
  int getMaxChildIndexForScrollOffset(double scrollOffset) => _childAt(_rowAt(scrollOffset, strict: true));

  int childOfAsset(int assetIndex) {
    int low = 0;
    int high = rows.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (rows[mid].firstAsset <= assetIndex) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return _firstRowIndex + (low > 0 ? low - 1 : 0);
  }

  int firstAssetOfChild(int index) => rows[(index - _firstRowIndex).clamp(0, rows.length - 1)].firstAsset;

  @override
  Widget builder(BuildContext context, int index) {
    if (_hasHeader && index == firstIndex) {
      return isToggleRow
          ? ForkMonthToggleRow(date: (bucket as TimeBucket).date, height: headerExtent)
          : TimelineHeader(bucket: bucket, header: header, height: headerExtent, assetOffset: firstAssetIndex);
    }
    final row = rows[index - _firstRowIndex];
    return forkSegmentRow(row: row, width: width, spacing: spacing, wholePhotos: wholePhotos);
  }

  // The base class compares neither the rows nor the shapes
  @override
  bool operator ==(Object other) =>
      other is ForkGridSegment && super == other && const ListEquality<ForkRow>().equals(rows, other.rows);

  @override
  int get hashCode => Object.hash(super.hashCode, rows.length);
}

/// False when the rows of two grids differ even if the grids are equally tall.
bool forkSameRows(List<Segment> a, List<Segment> b) {
  for (int i = 0; i < a.length; i++) {
    final first = a[i];
    final second = b[i];
    if ((first is ForkGridSegment || second is ForkGridSegment) && first != second) {
      return false;
    }
  }
  return true;
}

/// Grid child that holds the photo at [assetIndex], or null for Immich's own segments.
int? forkChildOfAsset(Segment segment, int assetIndex) =>
    segment is ForkGridSegment ? segment.childOfAsset(assetIndex) : null;

/// First photo of the grid child at [index], or null for Immich's own segments.
int? forkFirstAssetOfChild(Segment segment, int index) =>
    segment is ForkGridSegment ? segment.firstAssetOfChild(index) : null;

List<Segment> forkBuildSegments(
  List<Bucket> buckets, {
  required List<double>? ratios,
  required double width,
  required double spacing,
  required int columnCount,
  required double? rowTarget,
  required GroupAssetsBy groupBy,
  required bool grouped,
  required bool withToggleRow,
}) {
  List<ForkRow> rowsOf(int start, int end) => ratios != null && rowTarget != null
      ? forkWholeRows(ratios, start: start, end: end, width: width, spacing: spacing, target: rowTarget)
      : forkSquareRows(start: start, end: end, width: width, spacing: spacing, columnCount: columnCount);

  final segments = <Segment>[];
  int childIndex = 0;
  double offset = 0;

  void add(
    Bucket bucket,
    List<ForkRow> rows, {
    required double headerExtent,
    required HeaderType header,
    required bool rowsFollow,
    bool isToggleRow = false,
  }) {
    final startOffset = offset;
    final hasHeader = headerExtent > 0;
    double top = startOffset + (hasHeader ? headerExtent + spacing : 0);
    final tops = Float64List(rows.length);
    for (int i = 0; i < rows.length; i++) {
      tops[i] = top;
      top += rows[i].height + spacing;
    }
    // Segments touch each other, so every scroll position belongs to one
    offset = rowsFollow ? top : top - spacing;
    final firstIndex = childIndex;
    childIndex += rows.length + (hasHeader ? 1 : 0);
    segments.add(
      ForkGridSegment(
        firstIndex: firstIndex,
        lastIndex: childIndex - 1,
        startOffset: startOffset,
        endOffset: offset,
        firstAssetIndex: rows.first.firstAsset,
        bucket: bucket,
        headerExtent: headerExtent,
        spacing: spacing,
        header: header,
        rows: rows,
        tops: tops,
        width: width,
        wholePhotos: ratios != null && rowTarget != null,
        isToggleRow: isToggleRow,
      ),
    );
  }

  final filled = buckets.where((bucket) => bucket.assetCount > 0).toList(growable: false);

  if (grouped) {
    int assetIndex = 0;
    DateTime? previousDate;
    for (final bucket in filled) {
      final header = switch (groupBy) {
        GroupAssetsBy.month => HeaderType.month,
        GroupAssetsBy.day || GroupAssetsBy.auto =>
          bucket is TimeBucket && bucket.date.month != previousDate?.month ? HeaderType.monthAndDay : HeaderType.day,
        GroupAssetsBy.none => HeaderType.none,
      };
      add(
        bucket,
        rowsOf(assetIndex, assetIndex + bucket.assetCount),
        headerExtent: SegmentBuilder.headerExtent(header),
        header: header,
        rowsFollow: false,
      );
      assetIndex += bucket.assetCount;
      if (bucket is TimeBucket) {
        previousDate = bucket.date;
      }
    }
    return segments;
  }

  final total = filled.fold<int>(0, (sum, bucket) => sum + bucket.assetCount);
  final rows = rowsOf(0, total);
  int bucketIndex = 0;
  int bucketEnd = filled.isEmpty ? 0 : filled.first.assetCount;
  int next = 0;
  while (next < rows.length) {
    while (rows[next].firstAsset >= bucketEnd) {
      bucketEnd += filled[++bucketIndex].assetCount;
    }
    final first = next;
    int count = 0;
    while (next < rows.length && rows[next].firstAsset < bucketEnd) {
      count += rows[next++].count;
    }
    final day = filled[bucketIndex];
    final toggle = first == 0 && withToggleRow && day is TimeBucket;
    add(
      day is TimeBucket ? TimeBucket(date: day.date, assetCount: count) : Bucket(assetCount: count),
      rows.sublist(first, next),
      headerExtent: toggle ? kTimelineHeaderExtent : 0,
      header: toggle ? HeaderType.month : HeaderType.none,
      rowsFollow: next < rows.length,
      isToggleRow: toggle,
    );
  }
  return segments;
}
