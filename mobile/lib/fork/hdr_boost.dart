// Immich Fork: shows how bright the HDR photo on screen is, next to the time and in the details.
import 'package:flutter/material.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/extensions/theme_extensions.dart';
import 'package:immich_mobile/presentation/widgets/asset_viewer/sheet_tile.widget.dart';

/// How much brighter than normal white the screen can go right now. 1 = no HDR.
final forkHdrScreenBoost = ValueNotifier<double?>(null);

/// The viewer page that is showing its photo in HDR, or null.
final forkHdrShownBy = ValueNotifier<Object?>(null);

class _HdrBoostBuilder extends StatelessWidget {
  /// The boost is like "5.0×", or null when the photo is in HDR but the boost isn't known yet.
  final Widget Function(BuildContext context, bool isHdr, String? boost) builder;

  const _HdrBoostBuilder({required this.builder});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([forkHdrShownBy, forkHdrScreenBoost]),
      builder: (context, _) {
        final boost = forkHdrScreenBoost.value;
        return builder(context, forkHdrShownBy.value != null, boost == null ? null : '${boost.toStringAsFixed(1)}×');
      },
    );
  }
}

/// The time in the top bar, followed by the boost: "09:40  •  HDR 5.0×".
class ForkHdrTimeText extends StatelessWidget {
  final String time;
  final TextStyle? style;

  const ForkHdrTimeText(this.time, {super.key, this.style});

  @override
  Widget build(BuildContext context) {
    return _HdrBoostBuilder(
      builder: (context, isHdr, boost) => Text(
        isHdr
            ? [
                time,
                ['HDR', ?boost].join(' '),
              ].join('  •  ')
            : time,
        style: style,
      ),
    );
  }
}

/// The HDR row in the details. Not there for a photo without HDR.
class ForkHdrTile extends StatelessWidget {
  const ForkHdrTile({super.key});

  @override
  Widget build(BuildContext context) {
    return _HdrBoostBuilder(
      builder: (context, isHdr, boost) {
        if (!isHdr) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(top: 16),
          child: SheetTile(
            title: 'HDR',
            titleStyle: context.textTheme.labelLarge,
            leading: Icon(Icons.hdr_on_outlined, size: 24, color: context.textTheme.labelLarge?.color),
            subtitle: boost == null ? null : 'Up to $boost brighter than normal white',
            subtitleStyle: context.textTheme.bodyMedium?.copyWith(color: context.colorScheme.onSurfaceSecondary),
          ),
        );
      },
    );
  }
}
