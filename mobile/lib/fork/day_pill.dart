// Immich Fork: a pill at the top center with the day on screen, shown while
// scrolling with a finger. No day known (grouping by month) = no pill.
// Dragging the scroll handle doesn't show it: the handle has its own label.
import 'dart:async';
import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/timeline.model.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/extensions/datetime_extensions.dart';
import 'package:immich_mobile/fork/grid_source.dart';
import 'package:immich_mobile/presentation/widgets/timeline/segment.model.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_mobile/providers/infrastructure/timeline.provider.dart';

const kForkDayPillStays = Duration(milliseconds: 800);

String forkDayLabel(DateTime day) {
  final locale = resolvedDateTimeLocale();
  final format = day.year == DateTime.now().year ? DateFormat.MMMEd(locale) : DateFormat.yMMMEd(locale);
  return toBeginningOfSentenceCase(format.format(day));
}

class ForkDayPill extends ConsumerStatefulWidget {
  final List<Segment> segments;

  /// Key of the photo list, to know where it starts and what covers its top.
  final GlobalKey listKey;
  final Widget child;

  const ForkDayPill({super.key, required this.segments, required this.listKey, required this.child});

  @override
  ConsumerState<ForkDayPill> createState() => _ForkDayPillState();
}

class _ForkDayPillState extends ConsumerState<ForkDayPill> {
  DateTime? _day;
  bool _visible = false;

  /// Height of the status bar and of the title bar while that one shows.
  double _covered = 0;
  Timer? _hideTimer;

  @override
  void dispose() {
    _hideTimer?.cancel();
    super.dispose();
  }

  bool get _knowsDays {
    final groupBy =
        ref.read(timelineArgsProvider).groupBy ??
        ref.read(appConfigProvider.select((config) => config.timeline.groupAssetsBy));
    return ref.read(timelineServiceProvider).forkGrid != null &&
        (groupBy == GroupAssetsBy.day || groupBy == GroupAssetsBy.auto);
  }

  ({DateTime day, double covered})? _dayOnTop(ScrollPosition position) {
    final list = widget.listKey.currentContext?.findRenderObject();
    if (list is! RenderSliver || widget.segments.isEmpty) {
      return null;
    }
    final covered = math.max(list.constraints.overlap, context.padding.top);
    final offset = position.pixels + covered - list.constraints.precedingScrollExtent;
    // Still above the photos, on the memories or the album cover
    if (offset < 0) {
      return null;
    }
    final bucket = widget.segments.findByOffset(offset)?.bucket;
    return bucket is TimeBucket ? (day: bucket.date, covered: covered) : null;
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is ScrollUpdateNotification) {
      final position = PrimaryScrollController.of(context).position;
      // Jumps, like dragging the scroll handle, never count as scrolling
      if (!position.isScrollingNotifier.value || !_knowsDays) {
        return false;
      }
      final top = _dayOnTop(position);
      if (top == null) {
        _hide();
        return false;
      }
      if (!_visible || top.day != _day || top.covered != _covered) {
        setState(() {
          _day = top.day;
          _covered = top.covered;
          _visible = true;
        });
      }
      _hideTimer?.cancel();
      _hideTimer = Timer(kForkDayPillStays, _hide);
    }
    return false;
  }

  void _hide() {
    _hideTimer?.cancel();
    if (mounted && _visible) {
      setState(() => _visible = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final day = _day;
    return Stack(
      children: [
        NotificationListener<ScrollNotification>(onNotification: _onScroll, child: widget.child),
        if (day != null)
          Positioned(
            top: _covered + 10,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _visible ? 1 : 0,
                duration: Duration(milliseconds: _visible ? 120 : 300),
                child: Center(
                  child: Material(
                    color: context.colorScheme.surfaceContainerHigh,
                    elevation: 4,
                    shape: const StadiumBorder(),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                      child: Text(forkDayLabel(day), style: context.textTheme.labelLarge?.copyWith(fontSize: 16)),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
