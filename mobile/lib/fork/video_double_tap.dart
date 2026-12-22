import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/providers/asset_viewer/video_player_provider.dart';
import 'package:immich_mobile/providers/cast.provider.dart';

/// Immich Fork: double tap on a video seeks 10 s back (left half) or forward
/// (right half). When the video is zoomed in, or while casting, double tap
/// keeps its original zoom behaviour.
const _kForkSeekStep = Duration(seconds: 10);

/// Hook used by PhotoViewGestureDetector. Null when the detector is not inside
/// a [ForkVideoDoubleTap].
ForkDoubleTapHook? forkDoubleTapHook(BuildContext context) =>
    context.findAncestorStateOfType<_ForkVideoDoubleTapState>();

abstract class ForkDoubleTapHook {
  void onDown(TapDownDetails details);
  void run(VoidCallback original);
}

class ForkVideoDoubleTap extends ConsumerStatefulWidget {
  final String assetId;
  final bool Function() isZoomed;
  final Widget child;

  const ForkVideoDoubleTap({super.key, required this.assetId, required this.isZoomed, required this.child});

  @override
  ConsumerState<ForkVideoDoubleTap> createState() => _ForkVideoDoubleTapState();
}

class _ForkVideoDoubleTapState extends ConsumerState<ForkVideoDoubleTap> implements ForkDoubleTapHook {
  Offset? _down;
  int _side = 0;
  int _seconds = 0;
  bool _visible = false;
  Timer? _hideTimer;

  @override
  void dispose() {
    _hideTimer?.cancel();
    super.dispose();
  }

  @override
  void onDown(TapDownDetails details) => _down = details.globalPosition;

  @override
  void run(VoidCallback original) {
    final down = _down;
    final box = context.findRenderObject() as RenderBox?;
    if (down == null || box == null || widget.isZoomed() || ref.read(castProvider).isCasting) {
      original();
      return;
    }

    final provider = videoPlayerProvider(widget.assetId);
    final state = ref.read(provider);
    if (state.duration == Duration.zero) {
      return;
    }

    final side = box.globalToLocal(down).dx < box.size.width / 2 ? -1 : 1;
    var target = state.position + _kForkSeekStep * side;
    if (target < Duration.zero) {
      target = Duration.zero;
    } else if (target > state.duration) {
      target = state.duration;
    }
    ref.read(provider.notifier).seekTo(target);

    setState(() {
      _seconds = (_visible && _side == side) ? _seconds + _kForkSeekStep.inSeconds : _kForkSeekStep.inSeconds;
      _side = side;
      _visible = true;
    });
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted) {
        setState(() => _visible = false);
      }
    });
  }

  Widget _bubble(int side) {
    return Expanded(
      child: Center(
        child: AnimatedOpacity(
          opacity: _visible && _side == side ? 1 : 0,
          duration: const Duration(milliseconds: 150),
          child: Container(
            width: 88,
            height: 88,
            decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(side < 0 ? Icons.fast_rewind_rounded : Icons.fast_forward_rounded, color: Colors.white, size: 32),
                Text(
                  '$_seconds s',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w500),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        IgnorePointer(child: Row(children: [_bubble(-1), _bubble(1)])),
      ],
    );
  }
}
