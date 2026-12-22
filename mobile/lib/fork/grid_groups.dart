// Immich Fork: date groups on or off. Photos and albums each remember their
// own choice, saved with the account. The toggle sits on the first month row
// in Photos and in the three-dots menu of an album.
import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/extensions/datetime_extensions.dart';
import 'package:immich_mobile/fork/account_registry.dart';
import 'package:immich_mobile/fork/grid_source.dart';
import 'package:immich_mobile/providers/infrastructure/readonly_mode.provider.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';
import 'package:immich_mobile/providers/timeline/multiselect.provider.dart';

/// True while photos are grouped by date.
final forkGroupsProvider = NotifierProvider.family<ForkGroupsNotifier, bool, ForkGridKind>(ForkGroupsNotifier.new);

class ForkGroupsNotifier extends FamilyNotifier<bool, ForkGridKind> {
  @override
  bool build(ForkGridKind arg) {
    if (!AccountRegistry.isLoaded) {
      return true;
    }
    final account = AccountRegistry.I.active;
    return switch (arg) {
      ForkGridKind.photos => account.groupPhotos,
      ForkGridKind.album => account.groupAlbums,
      ForkGridKind.deviceAlbum => true,
    };
  }

  void toggle() {
    state = !state;
    if (AccountRegistry.isLoaded) {
      unawaited(
        AccountRegistry.I.setActiveGroups(
          photos: arg == ForkGridKind.photos ? state : null,
          albums: arg == ForkGridKind.album ? state : null,
        ),
      );
    }
  }
}

/// "Days" or "All" on the first month row. Shows only in Photos.
class ForkGroupsToggle extends ConsumerWidget {
  const ForkGroupsToggle({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isPhotos = ref.watch(timelineServiceProvider).forkGrid?.kind == ForkGridKind.photos;
    final isSelecting = ref.watch(multiSelectProvider.select((s) => s.isEnabled || s.forceEnable));
    if (!isPhotos || isSelecting || ref.watch(readonlyModeProvider)) {
      return const SizedBox.shrink();
    }
    final grouped = ref.watch(forkGroupsProvider(ForkGridKind.photos));
    final byMonth = ref.watch(appConfigProvider.select((c) => c.timeline.groupAssetsBy)) == GroupAssetsBy.month;
    final color = context.primaryColor;
    return Material(
      color: context.colorScheme.surfaceContainerHigh,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: ref.read(forkGroupsProvider(ForkGridKind.photos).notifier).toggle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              Icon(grouped ? Icons.calendar_view_day_outlined : Icons.grid_view_outlined, size: 18, color: color),
              Text(
                !grouped ? 'All' : (byMonth ? 'Months' : 'Days'),
                style: context.textTheme.labelLarge?.copyWith(fontSize: 14, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The one row that stays at the top of Photos while the date headers are off.
class ForkMonthToggleRow extends StatelessWidget {
  final DateTime date;
  final double height;

  const ForkMonthToggleRow({super.key, required this.date, required this.height});

  @override
  Widget build(BuildContext context) {
    final locale = resolvedDateTimeLocale();
    final format = date.year == DateTime.now().year ? DateFormat.MMMM(locale) : DateFormat.yMMMM(locale);
    return Padding(
      padding: const EdgeInsets.only(top: 8, left: 12, right: 12),
      child: SizedBox(
        height: height - 14, // so the month stays where the date headers have it
        child: Row(
          children: [
            Text(
              toBeginningOfSentenceCase(format.format(date)),
              style: context.textTheme.labelLarge?.copyWith(fontSize: 24),
            ),
            const Spacer(),
            const ForkGroupsToggle(),
          ],
        ),
      ),
    );
  }
}

/// "Group by date" in the three-dots menu of an album.
class ForkGroupsMenuItem extends ConsumerWidget {
  const ForkGroupsMenuItem({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final grouped = ref.watch(forkGroupsProvider(ForkGridKind.album));
    void toggle() {
      ref.read(forkGroupsProvider(ForkGridKind.album).notifier).toggle();
      MenuController.maybeOf(context)?.close();
    }

    return MenuItemButton(
      closeOnActivate: false,
      style: MenuItemButton.styleFrom(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      leadingIcon: const Icon(Icons.calendar_view_day_outlined, size: 20),
      trailingIcon: SizedBox(
        height: 24,
        child: FittedBox(
          child: Switch(value: grouped, onChanged: (_) => toggle()),
        ),
      ),
      onPressed: toggle,
      child: const Text('Group by date', style: TextStyle(fontSize: 15)),
    );
  }
}
