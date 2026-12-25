import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/fork/hdr_cache.dart';
import 'package:immich_mobile/presentation/widgets/images/local_image_provider.dart';

LocalFullImageProvider photo(String id) =>
    LocalFullImageProvider(id: id, assetType: AssetType.image, size: const Size(400, 800), isAnimated: false);

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late List<String> loaded;
  late Map<int, String> held;
  late bool metered;

  setUp(() {
    loaded = [];
    held = {};
    metered = false;
    messenger.setMockMethodCallHandler(kForkHdrChannel, (call) async {
      final args = call.arguments as Map;
      if (call.method == 'release') {
        held.remove(args['id']);
        return null;
      }
      if (metered && args['unmeteredOnly'] == true) {
        return {'reason': 'metered'};
      }
      loaded.add(args['localId'] as String);
      held[args['id'] as int] = args['localId'] as String;
      return {'width': 3000, 'height': 4000, 'hdrScreen': true};
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(kForkHdrChannel, null));

  test('the next photo is ready before the swipe, and only the neighbors are held', () async {
    final cache = ForkHdrCache();
    await cache.load(photo('5'));
    cache.keep(photo('5'), [photo('6'), photo('4')]);
    await pumpEventQueue();
    expect(cache.peek(photo('6'))?.size, const Size(3000, 4000));
    expect(cache.peek(photo('4'))?.size, const Size(3000, 4000));

    await cache.load(photo('6'));
    cache.keep(photo('6'), [photo('7'), photo('5')]);
    await pumpEventQueue();
    expect(loaded, ['5', '6', '4', '7'], reason: 'nothing is decoded twice');
    expect(held.values.toSet(), {'5', '6', '7'});

    cache.clear();
    await pumpEventQueue();
    expect(held, isEmpty);
  });

  test('a neighbor skipped on mobile data still loads when opened', () async {
    metered = true;
    final cache = ForkHdrCache();
    cache.keep(photo('1'), [photo('2')]);
    await pumpEventQueue();
    expect(cache.peek(photo('2')), isNull);
    expect((await cache.load(photo('2'))).size, isNotNull);
  });
}
