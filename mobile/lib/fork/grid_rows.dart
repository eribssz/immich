// Immich Fork: rows of whole photos.
//
// Splits a run of photos into rows that fill the screen width, with every
// photo in its real shape. Row heights stay close to a target, so "3 per row"
// and "2 per row" are averages. A last row that would have to grow a lot keeps
// the normal height and leaves a space beside it.
import 'dart:math' as math;
import 'dart:typed_data';

/// Whole photos show at this many photos per row or fewer.
const kForkWholePhotosMaxColumns = 3;

/// Shapes past these limits are cropped, or they would be too thin to tap:
/// very long screenshots and very wide panoramas.
const kForkMinRatio = 0.4;
const kForkMaxRatio = 6.0;

const _maxPerRow = 12;

/// Width divided by height. Square when the size isn't known.
double forkRatio(int? width, int? height) {
  if (width == null || height == null || width <= 0 || height <= 0) {
    return 1;
  }
  return (width / height).clamp(kForkMinRatio, kForkMaxRatio);
}

class ForkRow {
  /// Position of the first photo, counted from the start of the timeline.
  final int firstAsset;
  final int count;
  final double height;

  /// False when the row is short and leaves a space at its end.
  final bool fillsWidth;

  const ForkRow(this.firstAsset, this.count, this.height, {this.fillsWidth = true});

  @override
  bool operator ==(Object other) =>
      other is ForkRow &&
      other.firstAsset == firstAsset &&
      other.count == count &&
      other.height == height &&
      other.fillsWidth == fillsWidth;

  @override
  int get hashCode => Object.hash(firstAsset, count, height, fillsWidth);
}

/// Rows of whole photos for the photos from [start] up to [end].
/// [ratios] holds the shape of every photo of the timeline.
List<ForkRow> forkWholeRows(
  List<double> ratios, {
  required int start,
  required int end,
  required double width,
  required double spacing,
  required int columnCount,
}) {
  final n = end - start;
  if (n <= 0 || width <= 0) {
    return const [];
  }
  final target = width * (columnCount >= 3 ? 0.364 : 0.57);
  final tallest = target * 1.45;
  final lowest = target * 0.55;

  // cost[j]: the best split of the first j photos; from[j]: where its last row starts
  final cost = Float64List(n + 1)..fillRange(1, n + 1, double.infinity);
  final from = Int32List(n + 1);
  for (int j = 1; j <= n; j++) {
    double sum = 0;
    for (int i = j - 1; i >= 0 && j - i <= _maxPerRow; i--) {
      sum += ratios[start + i];
      final height = (width - spacing * (j - i - 1)) / sum;
      final off = math.log(height / target);
      double rowCost = off * off;
      if (height > tallest) {
        rowCost = j == n ? 0.12 : 9 + rowCost;
      } else if (height < lowest && j - i > 1) {
        rowCost += 2;
      }
      if (cost[i] + rowCost < cost[j]) {
        cost[j] = cost[i] + rowCost;
        from[j] = i;
      }
      // Adding more photos only makes the row lower
      if (height < lowest) {
        break;
      }
    }
  }

  final rows = <ForkRow>[];
  for (int j = n; j > 0; j = from[j]) {
    final i = from[j];
    double sum = 0;
    for (int k = i; k < j; k++) {
      sum += ratios[start + k];
    }
    final height = (width - spacing * (j - i - 1)) / sum;
    final short = j == n && height > tallest;
    rows.add(ForkRow(start + i, j - i, short ? target : height, fillsWidth: !short));
  }
  return rows.reversed.toList(growable: false);
}

/// Rows of squares, [columnCount] in each.
List<ForkRow> forkSquareRows({
  required int start,
  required int end,
  required double width,
  required double spacing,
  required int columnCount,
}) {
  final tile = math.max(0.0, width - spacing * (columnCount - 1)) / columnCount;
  return [
    for (int i = start; i < end; i += columnCount)
      ForkRow(i, math.min(columnCount, end - i), tile, fillsWidth: end - i >= columnCount),
  ];
}

/// Tile widths of a row of whole photos, from the shapes of the photos really in it.
List<double> forkTileWidths(List<double> ratios, ForkRow row, {required double width, required double spacing}) {
  final widths = [for (final ratio in ratios) ratio * row.height];
  final available = width - spacing * (widths.length - 1);
  final total = widths.fold<double>(0, (sum, w) => sum + w);
  if (total <= 0 || (!row.fillsWidth && total <= available)) {
    return widths;
  }
  final scale = available / total;
  return [for (final w in widths) w * scale];
}
