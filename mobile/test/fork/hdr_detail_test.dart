import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/fork/hdr_cache.dart';
import 'package:immich_mobile/fork/hdr_detail.dart';

const _mp50 = Size(8160, 6120);
const _mp50Reduced = Size(4096, 3072);
const _mp200 = Size(16320, 12240);

ForkHdrRegion? _plan(Rect visible, double screenScale, {Size full = _mp50, ForkHdrRegion? current}) =>
    planForkHdrRegion(full: full, reduced: _mp50Reduced, visible: visible, screenScale: screenScale, current: current);

/// What a 1440 x 3120 screen shows of the photo around [center].
Rect _onScreen(Offset center, double screenScale) =>
    Rect.fromCenter(center: center, width: 1440 / screenScale, height: 3120 / screenScale);

bool _covers(Rect outer, Rect inner) =>
    outer.left <= inner.left && outer.top <= inner.top && outer.right >= inner.right && outer.bottom >= inner.bottom;

void main() {
  test('the detail comes before the reduced photo runs out of pixels, which is at 0.5 and 0.25', () {
    const center = Offset(4080, 3060);
    expect(_plan(_onScreen(center, 0.37), 0.37), isNull);
    final early = _plan(_onScreen(center, 0.4), 0.4)!;
    expect(early.sample, 1);
    expect(_covers(early.rect, _onScreen(center, 0.502).intersect(Offset.zero & _mp50)), isTrue);
    // A quarter of a 200 MP photo first, then all of it.
    expect(_plan(_onScreen(center, 0.18), 0.18, full: _mp200), isNull);
    expect(_plan(_onScreen(center, 0.2), 0.2, full: _mp200)?.sample, 2);
    expect(_plan(_onScreen(center, 0.4), 0.4, full: _mp200)?.sample, 2);
    expect(_plan(_onScreen(center, 0.51), 0.51, full: _mp200)?.sample, 1);
  });

  test('a part always covers the screen with enough pixels, and Android can draw it', () {
    final random = math.Random(1);
    for (final full in [_mp50, _mp200, const Size(6120, 8160), const Size(8165, 6123), const Size(16000, 4000)]) {
      final photo = Offset.zero & full;
      final reduced = full * (4096 / full.longestSide);
      ForkHdrRegion? current;
      for (var i = 0; i < 5000; i++) {
        final screenScale = math.pow(2, random.nextDouble() * 6 - 3).toDouble();
        final center = Offset(random.nextDouble() * full.width, random.nextDouble() * full.height);
        final visible = _onScreen(center, screenScale);
        final region = planForkHdrRegion(
          full: full,
          reduced: reduced,
          visible: visible,
          screenScale: screenScale,
          current: random.nextBool() ? current : null,
        );
        current = region;
        final needed = screenScale * full.width / reduced.width;
        if (region == null) {
          expect(needed <= 0.75 || visible.intersect(photo).isEmpty, isTrue, reason: '$full $screenScale $center');
          continue;
        }
        final reason = '$full $screenScale $center $region';
        final rect = region.rect;
        if (needed >= 1) {
          expect(_covers(rect, visible.intersect(photo)), isTrue, reason: reason);
        }
        expect(region.sample, lessThan(full.width / reduced.width), reason: reason);
        expect(_covers(photo, rect), isTrue, reason: reason);
        expect(region.sample == 1 || region.sample * screenScale <= 1, isTrue, reason: reason);
        // ForkHdrDetail.kt adds up to 64 pixels on each side.
        final bytes = (rect.width / region.sample + 128) * (rect.height / region.sample + 128) * 4;
        expect(bytes, lessThan(100 * 1024 * 1024), reason: reason);
      }
    }
  });

  test('a small pan or a deeper zoom keeps the part, a longer pan gets the next one in time', () {
    const center = Offset(4000, 3000);
    final region = _plan(_onScreen(center, 1), 1)!;
    expect(_plan(_onScreen(center + const Offset(200, 0), 1), 1, current: region), same(region));
    expect(_plan(_onScreen(center, 3), 3, current: region), same(region));

    final moved = _onScreen(center + const Offset(500, 0), 1);
    expect(_covers(region.rect, moved), isTrue, reason: 'still covered when the next one is asked for');
    expect(_plan(moved, 1, current: region), isNot(region));
  });

  group('loader', () {
    final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    const photo = ForkHdrPhoto(7, _mp50Reduced, fullSize: _mp50, source: {'localId': '42', 'url': null});
    late List<Map> calls;
    late List<Completer<Object?>> answers;

    setUp(() {
      calls = [];
      answers = [];
      messenger.setMockMethodCallHandler(kForkHdrChannel, (call) {
        calls.add({'method': call.method, ...call.arguments as Map});
        return (answers..add(Completer())).last.future;
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(kForkHdrChannel, null));

    void show(ForkHdrDetailLoader loader, Offset center, double scale) => loader.show(_onScreen(center, scale), scale);

    test('decodes one part at a time, then goes to where the photo is by then', () async {
      final loader = ForkHdrDetailLoader(photo);
      show(loader, const Offset(1000, 3000), 1);
      show(loader, const Offset(3000, 3000), 1);
      show(loader, const Offset(6000, 3000), 1);
      await pumpEventQueue();
      expect(calls, hasLength(1));
      expect(calls.first, containsPair('localId', '42'));

      answers.first.complete(<String, Object?>{});
      await pumpEventQueue();
      expect(calls, hasLength(2), reason: 'the place in between is skipped');
      expect(calls.last['right'], greaterThan(6700));

      answers.last.complete(<String, Object?>{});
      await pumpEventQueue();
      expect(calls, hasLength(2));

      loader.clear();
      await pumpEventQueue();
      expect(calls.last, {'method': 'detailOff', 'id': 7});
    });

    test('nothing is loaded unzoomed, and an error is not tried again', () async {
      final loader = ForkHdrDetailLoader(photo);
      show(loader, const Offset(4080, 3060), 0.2);
      await pumpEventQueue();
      expect(calls, isEmpty);

      show(loader, const Offset(4080, 3060), 1);
      await pumpEventQueue();
      answers.first.complete({'error': 'broken'});
      await pumpEventQueue();
      show(loader, const Offset(1000, 3060), 1);
      await pumpEventQueue();
      expect(calls, hasLength(1));
    });
  });
}
