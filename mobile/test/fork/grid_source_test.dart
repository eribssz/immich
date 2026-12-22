import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/album/album.model.dart';
import 'package:immich_mobile/domain/models/album/local_album.model.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/fork/grid_rows.dart';
import 'package:immich_mobile/fork/grid_source.dart';
import 'package:immich_mobile/infrastructure/repositories/timeline.repository.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../medium/repository_context.dart';

// The shapes come from their own query, so they must match Immich's photo by photo
void main() {
  late MediumRepositoryContext ctx;
  late TimelineRepository timeline;

  setUpAll(() async => await initializeDateFormatting());

  setUp(() {
    ctx = MediumRepositoryContext();
    timeline = TimelineRepository(ctx.db);
  });

  tearDown(() async => await ctx.dispose());

  Future<void> expectSame(TimelineQuery query, List<double> ratios, int count) async {
    final buckets = await query.bucketSource().first;
    final assets = await query.assetSource(0, 1000);
    expect(assets, hasLength(count));
    expect(buckets.fold<int>(0, (sum, b) => sum + b.assetCount), count);
    expect(ratios, hasLength(count));
    for (int i = 0; i < count; i++) {
      expect(ratios[i], closeTo(forkRatio(assets[i].width, assets[i].height), 0.0011), reason: 'photo $i');
    }
  }

  // Every photo has its own shape, and the dates are out of order
  DateTime at(int i) => DateTime.utc(2024, 1 + (i * 5) % 12, 1 + (i * 11) % 28, (i * 7) % 24, i);

  test('Photos', () async {
    final user = await ctx.newUser();
    final partner = await ctx.newUser();
    final stranger = await ctx.newUser();
    for (int i = 0; i < 40; i++) {
      await ctx.newRemoteAsset(
        ownerId: i.isEven ? user.id : partner.id,
        createdAt: at(i),
        localDateTime: at(i),
        width: 1000 + i * 20,
        height: 1000,
        checksum: 'r$i',
      );
    }
    // None of these belong in the grid
    await ctx.newRemoteAsset(ownerId: stranger.id, createdAt: at(1), width: 5000, height: 1000);
    await ctx.newRemoteAsset(ownerId: user.id, createdAt: at(2), width: 5000, height: 1000, visibility: .archive);
    await ctx.newRemoteAsset(ownerId: user.id, createdAt: at(3), width: 5000, height: 1000, deletedAt: at(4));

    final camera = await ctx.newLocalAlbum(backupSelection: BackupSelection.selected);
    final excluded = await ctx.newLocalAlbum(backupSelection: BackupSelection.excluded);
    final other = await ctx.newLocalAlbum(backupSelection: BackupSelection.none);
    for (int i = 0; i < 12; i++) {
      final asset = await ctx.newLocalAsset(
        checksum: i < 3 ? 'r$i' : 'l$i',
        createdAt: at(i + 50),
        width: 1000,
        height: 1100 + i * 50,
      );
      await ctx.newLocalAlbumAsset(albumId: i == 11 ? other.id : camera.id, assetId: asset.id);
      if (i == 10) {
        await ctx.newLocalAlbumAsset(albumId: excluded.id, assetId: asset.id);
      }
    }

    final users = [user.id, partner.id];
    for (final groupBy in [GroupAssetsBy.day, GroupAssetsBy.month]) {
      await expectSame(timeline.main(users, groupBy), await forkMainRatios(ctx.db, users), 47);
    }
  });

  test('an album, both ways round', () async {
    final user = await ctx.newUser();
    for (final order in AlbumAssetOrder.values) {
      final album = await ctx.newRemoteAlbum(ownerId: user.id, order: order);
      for (int i = 0; i < 30; i++) {
        final asset = await ctx.newRemoteAsset(
          ownerId: user.id,
          createdAt: at(i),
          // Some photos were taken in another time zone
          localDateTime: at(i).add(Duration(hours: (i % 5) * 6 - 12)),
          width: 1000 + i * 20,
          height: 1000,
        );
        await ctx.newRemoteAlbumAsset(albumId: album.id, assetId: asset.id);
      }
      for (final groupBy in [GroupAssetsBy.day, GroupAssetsBy.month]) {
        await expectSame(timeline.remoteAlbum(album.id, groupBy), await forkAlbumRatios(ctx.db, album.id, groupBy), 30);
      }
    }
  });

  test('an album on the phone', () async {
    final album = await ctx.newLocalAlbum();
    for (int i = 0; i < 20; i++) {
      final asset = await ctx.newLocalAsset(createdAt: at(i), width: 1000 + i * 30, height: 1000);
      await ctx.newLocalAlbumAsset(albumId: album.id, assetId: asset.id);
    }
    await expectSame(
      timeline.localAlbum(album.id, GroupAssetsBy.day),
      await forkDeviceAlbumRatios(ctx.db, album.id),
      20,
    );
  });
}
