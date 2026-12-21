// Immich Fork: floating pill bottom bar. Photos, Albums and Library in the
// pill (the open one highlighted with its icon), Search as a round button.
// The pill is as wide as its tabs, and pill + Search are centered together.
import 'package:flutter/material.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';

class ForkPillNavBar extends StatelessWidget {
  final int activeIndex;
  final ValueChanged<int> onSelected;
  final bool readonly;

  const ForkPillNavBar({super.key, required this.activeIndex, required this.onSelected, required this.readonly});

  static const _height = 52.0;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final barColor = scheme.surfaceContainerHigh;
    const shadow = [BoxShadow(color: Color(0x66000000), blurRadius: 16, offset: Offset(0, 4))];

    Widget item(int index, String label, IconData selectedIcon) {
      final selected = index == activeIndex;
      final enabled = !readonly || index == 0;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => onSelected(index) : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          height: _height - 10,
          padding: EdgeInsets.symmetric(horizontal: selected ? 14 : 12),
          decoration: BoxDecoration(
            color: selected ? scheme.secondaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected) ...[
                Icon(selectedIcon, size: 20, color: scheme.onSecondaryContainer),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                maxLines: 1,
                softWrap: false,
                style: context.textTheme.labelLarge?.copyWith(
                  fontSize: 14,
                  color: selected
                      ? scheme.onSecondaryContainer
                      : scheme.onSurface.withValues(alpha: enabled ? 0.85 : 0.35),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final searchSelected = activeIndex == 1;
    final group = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          height: _height,
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: barColor,
            borderRadius: BorderRadius.circular(_height / 2),
            boxShadow: shadow,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              item(0, context.t.photos, Icons.photo_library),
              item(2, context.t.albums, Icons.photo_album_rounded),
              item(3, context.t.library$, Icons.space_dashboard_rounded),
            ],
          ),
        ),
        const SizedBox(width: 10),
        GestureDetector(
          onTap: readonly ? null : () => onSelected(1),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: _height,
            height: _height,
            decoration: BoxDecoration(
              color: searchSelected ? scheme.secondaryContainer : barColor,
              shape: BoxShape.circle,
              boxShadow: shadow,
            ),
            child: Icon(
              Icons.search_rounded,
              size: 20,
              semanticLabel: context.t.search,
              color: searchSelected
                  ? scheme.onSecondaryContainer
                  : scheme.onSurface.withValues(alpha: readonly ? 0.35 : 0.9),
            ),
          ),
        ),
      ],
    );

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        // Centered; shrinks to fit only on very narrow screens or big font sizes
        child: Center(
          heightFactor: 1,
          child: FittedBox(fit: BoxFit.scaleDown, child: group),
        ),
      ),
    );
  }
}
