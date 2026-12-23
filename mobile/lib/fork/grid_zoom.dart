// Immich Fork: zoom levels on big screens. The app stores a level from 2
// (biggest photos) to 6, which is the photos per row on a phone. On a tablet
// the same levels fit more photos:
//   2  whole photos, about 3 per row
//   3  whole photos in rows about 230 high
//   4, 5, 6  squares of about 196, 146 and 118
// Sizes are logical pixels, so turning the tablet keeps the photo size.
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:immich_mobile/fork/grid_rows.dart';

/// A tablet or an open foldable, whichever way it is held. False for a phone.
bool forkIsBigScreen() {
  final view = WidgetsBinding.instance.platformDispatcher.views.firstOrNull;
  return view != null && (view.physicalSize / view.devicePixelRatio).shortestSide >= 600;
}

/// Photos per row for a zoom level, where they are squares.
int forkColumns(int level, double width) {
  if (!forkIsBigScreen()) {
    return level;
  }
  final tile = switch (level) {
    <= 2 => width / 3,
    3 => 238,
    4 => 196,
    5 => 146,
    _ => 118,
  };
  return math.max(3, (width / tile).round());
}

/// Row height to aim for where photos are whole, or null where they are squares.
double? forkRowTarget(int level, double width) {
  if (level > kForkWholePhotosMaxColumns) {
    return null;
  }
  if (forkIsBigScreen()) {
    return level <= 2 ? width * 0.364 : math.min(230, width * 0.305);
  }
  return width * (level >= 3 ? 0.364 : 0.57);
}
