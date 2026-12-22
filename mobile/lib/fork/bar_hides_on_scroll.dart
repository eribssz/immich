// Immich Fork: the floating bottom bar slides away when scrolling down and
// comes back when scrolling up, like Chrome's bar. The room it takes at the
// end of a page stays reserved, so the last photos never end up behind it.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

final forkBarHidden = ValueNotifier<bool>(false);

/// Put around the tab pages: follows their scrolling.
class ForkBarScrollListener extends StatefulWidget {
  final Widget child;

  const ForkBarScrollListener({super.key, required this.child});

  @override
  State<ForkBarScrollListener> createState() => _ForkBarScrollListenerState();
}

class _ForkBarScrollListenerState extends State<ForkBarScrollListener> {
  ScrollDirection _direction = ScrollDirection.idle;

  bool _onScroll(ScrollNotification notification) {
    final metrics = notification.metrics;
    if (metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is UserScrollNotification) {
      _direction = notification.direction;
    }
    // The direction comes before the first move, so it is checked on every move
    if (metrics.pixels <= metrics.minScrollExtent || _direction == ScrollDirection.forward) {
      forkBarHidden.value = false;
    } else if (_direction == ScrollDirection.reverse) {
      forkBarHidden.value = true;
    }
    return false;
  }

  /// A page that got too short to scroll could never bring the bar back.
  bool _onMetrics(ScrollMetricsNotification notification) {
    final metrics = notification.metrics;
    if (metrics.axis == Axis.vertical &&
        notification.depth == 0 &&
        metrics.maxScrollExtent <= metrics.minScrollExtent) {
      forkBarHidden.value = false;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollMetricsNotification>(
    onNotification: _onMetrics,
    child: NotificationListener<ScrollNotification>(onNotification: _onScroll, child: widget.child),
  );
}

/// Put around the bar itself.
class ForkSlidingBar extends StatefulWidget {
  final int activeIndex;
  final Widget child;

  const ForkSlidingBar({super.key, required this.activeIndex, required this.child});

  @override
  State<ForkSlidingBar> createState() => _ForkSlidingBarState();
}

class _ForkSlidingBarState extends State<ForkSlidingBar> {
  // The bar is made again after selecting photos: it always starts visible
  @override
  void initState() {
    super.initState();
    _showAfterFrame();
  }

  @override
  void didUpdateWidget(ForkSlidingBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeIndex != widget.activeIndex) {
      _showAfterFrame();
    }
  }

  void _showAfterFrame() => WidgetsBinding.instance.addPostFrameCallback((_) => forkBarHidden.value = false);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: forkBarHidden,
    builder: (context, hidden, child) => AnimatedSlide(
      // A bit more than its height, so the shadow goes too
      offset: Offset(0, hidden ? 1.3 : 0),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      child: child,
    ),
    child: widget.child,
  );
}
