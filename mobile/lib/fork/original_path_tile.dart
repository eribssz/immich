// Immich Fork: the asset's full original file path on the server, under the
// file name in the info sheet. Tap to copy.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/extensions/theme_extensions.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/sheet_tile.widget.dart';
import 'package:immich_mobile/providers/api.provider.dart';

final _originalPathProvider = FutureProvider.autoDispose.family<String?, String>((ref, remoteId) async {
  try {
    final dto = await ref.read(apiServiceProvider).assetsApi.getAssetInfo(remoteId);
    final path = dto?.originalPath;
    return (path == null || path.isEmpty) ? null : path;
  } catch (_) {
    return null;
  }
});

class ForkOriginalPathTile extends ConsumerWidget {
  final BaseAsset asset;
  const ForkOriginalPathTile({super.key, required this.asset});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final remoteId = asset.remoteId;
    if (remoteId == null) {
      return const SizedBox.shrink();
    }
    final path = ref.watch(_originalPathProvider(remoteId)).valueOrNull;
    if (path == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: SheetTile(
        title: 'Original file',
        titleStyle: context.textTheme.labelLarge,
        leading: Icon(Icons.folder_outlined, size: 24, color: context.textTheme.labelLarge?.color),
        subtitle: path,
        subtitleStyle: context.textTheme.bodyMedium?.copyWith(color: context.colorScheme.onSurfaceSecondary),
        onTap: () async {
          await Clipboard.setData(ClipboardData(text: path));
          if (context.mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('Path copied'), duration: Duration(seconds: 2)));
          }
        },
      ),
    );
  }
}
