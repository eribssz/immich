// Immich Fork: keeps the same photos on screen when date groups go on or off.
import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:immich_mobile/fork/grid_segment.dart';
import 'package:immich_mobile/presentation/widgets/timeline/segment.model.dart';

class ForkGridPosition {
  double? _pixels;
  int? _asset;
  double _intoRow = 0;
  double _listStart = 0;

  /// [topInset]: height of the bars over the top of the grid.
  void remember(ScrollController controller, List<Segment>? segments, RenderSliver? list, int columnCount) {
    if (!controller.hasClients || segments == null || segments.isEmpty || list == null) {
      return;
    }
    _pixels = controller.position.pixels;
    _asset = null;
    _listStart = list.constraints.precedingScrollExtent - list.constraints.overlap;
    final offset = _pixels! - _listStart;
    final segment = segments.findByOffset(offset);
    if (segment == null || offset <= segments.first.startOffset) {
      return;
    }
    final child = segment.getMinChildIndexForScrollOffset(offset);
    // At the very top nothing above the photos moves: keep the exact position
    if (child == 0) {
      return;
    }
    final row = math.max(0, child - segment.gridIndex);
    _asset = forkFirstAssetOfChild(segment, child) ?? segment.firstAssetIndex + row * columnCount;
    _intoRow = math.max(0, offset - segment.indexToLayoutOffset(child));
  }

  /// The scroll position to go back to, or null when there is none.
  double? take(List<Segment> segments, int columnCount) {
    final pixels = _pixels;
    final asset = _asset;
    _pixels = null;
    if (pixels == null || asset == null) {
      return pixels;
    }
    final segment = segments.firstWhereOrNull((s) => asset < s.firstAssetIndex + s.bucket.assetCount);
    if (segment == null) {
      return pixels;
    }
    final child =
        forkChildOfAsset(segment, asset) ?? segment.gridIndex + (asset - segment.firstAssetIndex) ~/ columnCount;
    final top = segment.indexToLayoutOffset(child);
    final height = segment.indexToLayoutOffset(child + 1) - top;
    return _listStart + top + math.min(_intoRow, math.max(0, height));
  }
}
