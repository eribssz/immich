// Immich Fork: decides which part of a big HDR photo to decode at full detail while it's zoomed
// in, and asks ForkHdr.kt for it.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:immich_mobile/fork/hdr_cache.dart';
import 'package:logging/logging.dart';

/// Android refuses to draw bitmaps over 100 MB, which is 26 million pixels.
const _maxPixels = 24 * 1000 * 1000;

/// How many pixels to decode at most when that includes some room around the screen.
const _maxPixelsWithMargin = 16 * 1000 * 1000;

/// Room on each side, as a share of what's on screen, so that a small pan doesn't need a new decode.
const _maxMargin = 0.5;

/// The next part is decoded when this much of the room is left.
const _marginLeft = 0.4;

/// Whole numbers in the smaller gain map and in the sampled pixels, so both line up.
const _grid = 64;

/// The detail is asked for when the reduced photo has this many screen pixels left for each of its
/// own, so that it's there by the time that is 1. It's kept a bit longer, so a pinch around that
/// point doesn't load it again and again.
const _askAt = 0.75;
const _keepAbove = 0.6;

final _log = Logger('ForkHdr');

/// A part of the photo, in pixels of the original, decoded with one in [sample] pixels.
class ForkHdrRegion {
  final Rect rect;
  final int sample;

  const ForkHdrRegion(this.rect, this.sample);

  @override
  bool operator ==(Object other) => other is ForkHdrRegion && other.rect == rect && other.sample == sample;

  @override
  int get hashCode => Object.hash(rect, sample);

  @override
  String toString() => 'ForkHdrRegion($rect, $sample)';
}

/// The part to have ready when [visible] (in pixels of the original) is on screen, with
/// [screenScale] screen pixels for each of them. Returns [current] if that will do, and null if the
/// reduced photo has enough detail.
ForkHdrRegion? planForkHdrRegion({
  required Size full,
  required Size reduced,
  required Rect visible,
  required double screenScale,
  ForkHdrRegion? current,
}) {
  final photo = Offset.zero & full;
  final skipped = full.width / reduced.width;
  final needed = screenScale * skipped;
  if (needed <= (current == null ? _askAt : _keepAbove)) {
    return null;
  }
  // Ahead of time, get what will be on screen when it's needed: the middle of what is there now.
  final ahead = math.min(needed, 1.0);
  final seen = Rect.fromCenter(
    center: visible.center,
    width: visible.width * ahead,
    height: visible.height * ahead,
  ).intersect(photo);
  if (seen.width < 1 || seen.height < 1) {
    return current;
  }

  // The most pixels that can be skipped with at least one left for each pixel of the screen, and
  // more of them than the reduced photo has.
  var sample = 1;
  while (sample * 2 * screenScale / ahead <= 1 && sample * 2 < skipped * 0.99) {
    sample *= 2;
  }
  double pixels(double margin) => seen.width * (1 + 2 * margin) * seen.height * (1 + 2 * margin) / (sample * sample);
  while (pixels(0) > _maxPixels) {
    sample *= 2;
  }
  final margin = ((math.sqrt(_maxPixelsWithMargin / pixels(0)) - 1) / 2).clamp(0.0, _maxMargin);

  Rect withMargin(double share) => Rect.fromLTRB(
    seen.left - seen.width * share,
    seen.top - seen.height * share,
    seen.right + seen.width * share,
    seen.bottom + seen.height * share,
  ).intersect(photo);

  if (current != null && current.sample <= sample) {
    final wanted = withMargin(margin * _marginLeft);
    final has = current.rect;
    if (has.left <= wanted.left && has.top <= wanted.top && has.right >= wanted.right && has.bottom >= wanted.bottom) {
      return current;
    }
  }

  final rect = withMargin(margin);
  final grid = (_grid * sample).toDouble();
  return ForkHdrRegion(
    Rect.fromLTRB(
      (rect.left / grid).floor() * grid,
      (rect.top / grid).floor() * grid,
      (rect.right / grid).ceil() * grid,
      (rect.bottom / grid).ceil() * grid,
    ).intersect(photo),
    sample,
  );
}

/// Keeps the detail of one photo up to date with the zoom, one decode at a time.
class ForkHdrDetailLoader {
  final ForkHdrPhoto photo;

  ({Rect visible, double screenScale})? _view;
  ForkHdrRegion? _region;
  bool _busy = false;
  bool _failed = false;

  ForkHdrDetailLoader(this.photo);

  /// [visible] is the part on screen in pixels of the original.
  void show(Rect visible, double screenScale) {
    _view = (visible: visible, screenScale: screenScale);
    unawaited(_run());
  }

  /// Lets the detail go.
  void clear() {
    _view = null;
    unawaited(_run());
  }

  Future<void> _run() async {
    final (full, reduced) = (photo.fullSize, photo.size);
    if (_busy || full == null || reduced == null) {
      return;
    }
    _busy = true;
    try {
      // The zoom goes on while a part is decoded, so look again after each one.
      while (true) {
        final view = _view;
        final next = view == null
            ? null
            : planForkHdrRegion(
                full: full,
                reduced: reduced,
                visible: view.visible,
                screenScale: view.screenScale,
                current: _region,
              );
        if (next == _region || (_failed && next != null)) {
          return;
        }
        await _load(next);
        _region = next;
      }
    } catch (e) {
      // The reduced photo stays. Trying again on every move would only heat up the phone.
      _failed = true;
      _log.warning('Could not load the HDR detail: $e');
    } finally {
      _busy = false;
    }
  }

  Future<void> _load(ForkHdrRegion? region) async {
    if (region == null) {
      return kForkHdrChannel.invokeMethod('detailOff', {'id': photo.id});
    }
    final result = await kForkHdrChannel.invokeMapMethod<String, Object?>('detail', {
      'id': photo.id,
      ...photo.source,
      'left': region.rect.left.toInt(),
      'top': region.rect.top.toInt(),
      'right': region.rect.right.toInt(),
      'bottom': region.rect.bottom.toInt(),
      'sample': region.sample,
    });
    if (result?['error'] case final error?) {
      throw PlatformException(code: 'detail', message: '$error');
    }
  }
}
