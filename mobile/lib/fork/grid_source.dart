// Immich Fork: photo shapes for the grid, and which grids get the fork's layout.
//
// The grid needs the shape of every photo before it can place the rows. They
// are read in one light query, in the same order as the timeline's own query.
// If that query ever fails, the grid falls back to squares.
import 'package:drift/drift.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/db/main/database.dart';
import 'package:immich_mobile/domain/models/album/album.model.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/domain/services/timeline.service.dart';
import 'package:immich_mobile/fork/grid_groups.dart';
import 'package:immich_mobile/fork/grid_rows.dart';
import 'package:immich_mobile/fork/grid_segment.dart';
import 'package:immich_mobile/fork/grid_zoom.dart';
import 'package:immich_mobile/presentation/widgets/timeline/segment.model.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:logging/logging.dart';
import 'package:stream_transform/stream_transform.dart';

enum ForkGridKind { photos, album, deviceAlbum }

typedef ForkRatioSource = Future<List<double>> Function();
typedef ForkGrid = ({ForkGridKind kind, ForkRatioSource ratios});

final _grids = Expando<ForkGrid>();
final _log = Logger('ForkGrid');

extension ForkTimelineGrid on TimelineService {
  ForkGrid? get forkGrid => _grids[this];

  /// Gives this timeline the fork's layout.
  void useForkGrid(ForkGridKind kind, ForkRatioSource ratios) => _grids[this] = (kind: kind, ratios: ratios);
}

/// The fork's layout, or null where Immich's own grid is used.
Stream<List<Segment>>? forkSegments(
  Ref ref,
  TimelineService service, {
  required double width,
  required double spacing,
  required int columnCount,
  required GroupAssetsBy? groupBy,
}) {
  final grid = service.forkGrid;
  if (grid == null || groupBy == null || groupBy == GroupAssetsBy.none) {
    return null;
  }
  final grouped = ref.watch(forkGroupsProvider(grid.kind));
  final level = ref.watch(appConfigProvider.select((config) => config.timeline.tilesPerRow));
  final rowTarget = forkRowTarget(level, width);
  final whole = rowTarget != null;
  if (grouped && !whole) {
    return null;
  }

  // Read alongside the first list of days, so the grid doesn't open later
  Future<List<double>?>? early = whole ? _readRatios(grid) : null;

  Future<List<Segment>> build(List<Bucket> buckets) async {
    List<double>? ratios;
    if (whole) {
      final total = buckets.fold<int>(0, (sum, bucket) => sum + bucket.assetCount);
      final first = early;
      early = null;
      ratios = await (first ?? _readRatios(grid));
      if (ratios != null && ratios.length != total && first != null) {
        ratios = await _readRatios(grid);
      }
      if (ratios != null && ratios.length != total) {
        // The library changed in between; the next update brings the right shapes
        final known = ratios;
        ratios = List.generate(total, (i) => i < known.length ? known[i] : 1.0, growable: false);
      }
    }
    return forkBuildSegments(
      buckets,
      ratios: ratios,
      width: width,
      spacing: spacing,
      columnCount: columnCount,
      rowTarget: rowTarget,
      groupBy: groupBy,
      grouped: grouped,
      withToggleRow: grid.kind == ForkGridKind.photos,
    );
  }

  return service.watchBuckets().asyncMapSample(build);
}

Future<List<double>?> _readRatios(ForkGrid grid) async {
  try {
    return await grid.ratios();
  } catch (error, stack) {
    _log.severe('Could not read the photo shapes, showing squares', error, stack);
    return null;
  }
}

/// Same photos and order as `mergedAsset` in merged_asset.drift. The shapes
/// come back as one text, so the work stays off the app's main thread.
Future<List<double>> forkMainRatios(Drift db, List<String> userIds) async {
  if (userIds.isEmpty) {
    return const [];
  }
  final users = List.filled(userIds.length, '?').join(',');
  const ratio = 'CASE WHEN width > 0 AND height > 0 THEN width * 1000 / height ELSE 0 END';
  final row = await db
      .customSelect(
        '''
SELECT group_concat(ratio) AS ratios FROM (
  SELECT $ratio AS ratio FROM (
    SELECT rae.width, rae.height, rae.group_date, rae.created_at
    FROM remote_asset_entity rae
    LEFT JOIN stack_entity se ON rae.stack_id = se.id
    WHERE rae.deleted_at IS NULL
      AND rae.visibility = 0
      AND rae.owner_id IN ($users)
      AND rae.group_date IS NOT NULL
      AND (rae.stack_id IS NULL OR rae.id = se.primary_asset_id)
    UNION ALL
    SELECT lae.width, lae.height, lae.group_date, lae.created_at
    FROM local_asset_entity lae
    WHERE NOT EXISTS (
        SELECT 1 FROM remote_asset_entity rae WHERE rae.checksum = lae.checksum AND rae.owner_id IN ($users)
      )
      AND EXISTS (
        SELECT 1 FROM local_album_asset_entity laa
        INNER JOIN local_album_entity la ON laa.album_id = la.id
        WHERE laa.asset_id = lae.id AND la.backup_selection = 0
      )
      AND NOT EXISTS (
        SELECT 1 FROM local_album_asset_entity laa
        INNER JOIN local_album_entity la ON laa.album_id = la.id
        WHERE laa.asset_id = lae.id AND la.backup_selection = 2
      )
      AND lae.group_date IS NOT NULL
  )
  ORDER BY group_date DESC, created_at DESC
)
''',
        variables: [for (int i = 0; i < 2; i++) ...userIds.map(Variable.withString)],
      )
      .getSingle();
  return forkParseRatios(row.readNullable<String>('ratios') ?? '');
}

/// "1333,750,0" -> 1.333, 0.75, 1 (0 = size not known)
List<double> forkParseRatios(String text) {
  final ratios = <double>[];
  int value = 0;
  for (int i = 0; i <= text.length; i++) {
    final char = i < text.length ? text.codeUnitAt(i) : 0x2c;
    if (char != 0x2c) {
      value = value * 10 + (char - 0x30);
    } else if (text.isNotEmpty) {
      ratios.add(forkRatio(value, 1000));
      value = 0;
    }
  }
  return ratios;
}

/// Same photos and order as Immich's album timeline.
Future<List<double>> forkAlbumRatios(Drift db, String albumId, GroupAssetsBy groupBy) async {
  final asset = db.remoteAssetEntity;
  final inAlbum = db.remoteAlbumAssetEntity;
  final album = await (db.remoteAlbumEntity.select()..where((row) => row.id.equals(albumId))).getSingleOrNull();
  if (album == null) {
    return const [];
  }
  final mode = album.order == AlbumAssetOrder.asc ? OrderingMode.asc : OrderingMode.desc;
  final localCreatedAt = asset.createdAt.modify(const DateTimeModifier.localTime());
  final day = groupBy == GroupAssetsBy.month
      ? coalesce([asset.localDateTime.strftime('%Y-%m'), localCreatedAt.strftime('%Y-%m')])
      : coalesce([asset.localDateTime.date, localCreatedAt.date]);
  final query = asset.selectOnly().join([innerJoin(inAlbum, inAlbum.assetId.equalsExp(asset.id), useColumns: false)])
    ..addColumns([asset.width, asset.height])
    ..where(asset.deletedAt.isNull() & inAlbum.albumId.equals(albumId))
    ..orderBy([OrderingTerm(expression: day, mode: mode), OrderingTerm(expression: asset.createdAt, mode: mode)]);
  return query.map((row) => forkRatio(row.read(asset.width), row.read(asset.height))).get();
}

/// Same photos and order as Immich's timeline of an album on the phone.
Future<List<double>> forkDeviceAlbumRatios(Drift db, String albumId) {
  final asset = db.localAssetEntity;
  final inAlbum = db.localAlbumAssetEntity;
  final query = asset.selectOnly().join([innerJoin(inAlbum, inAlbum.assetId.equalsExp(asset.id), useColumns: false)])
    ..addColumns([asset.width, asset.height])
    ..where(inAlbum.albumId.equals(albumId))
    ..orderBy([OrderingTerm.desc(asset.createdAt)]);
  return query.map((row) => forkRatio(row.read(asset.width), row.read(asset.height))).get();
}
