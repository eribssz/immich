import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/providers/asset_viewer/video_player_provider.dart';
import 'package:immich_mobile/providers/cast.provider.dart';
import 'package:native_video_player/native_video_player.dart';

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
  void onLongStart(LongPressStartDetails details);
  void onLongEnd(LongPressEndDetails details);
  void onLongCancel();
}

/// Holding anywhere on a playing video plays it at this speed until released.
const double _kForkHoldSpeed = 2.0;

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
  NativeVideoPlayerController? _holdController;
  double _speedBeforeHold = 1;

  @override
  void dispose() {
    _hideTimer?.cancel();
    final controller = _holdController;
    _holdController = null;
    if (controller != null) {
      unawaited(controller.setPlaybackSpeed(_speedBeforeHold));
    }
    super.dispose();
  }

  @override
  void onDown(TapDownDetails details) => _down = details.globalPosition;

  @override
  void onLongStart(LongPressStartDetails details) {
    if (ref.read(castProvider).isCasting) {
      return;
    }
    final provider = videoPlayerProvider(widget.assetId);
    final controller = ref.read(provider.notifier).forkController;
    if (controller == null || ref.read(provider).status != VideoPlaybackStatus.playing) {
      return;
    }
    _speedBeforeHold = controller.onPlaybackSpeedChanged.value;
    unawaited(controller.setPlaybackSpeed(_kForkHoldSpeed));
    setState(() => _holdController = controller);
  }

  @override
  void onLongEnd(LongPressEndDetails details) => _endHold();

  @override
  void onLongCancel() => _endHold();

  void _endHold() {
    final controller = _holdController;
    if (controller == null) {
      return;
    }
    unawaited(controller.setPlaybackSpeed(_speedBeforeHold));
    if (mounted) {
      setState(() => _holdController = null);
    }
  }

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
        Positioned(
          top: MediaQuery.paddingOf(context).top + 72,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: Center(
              child: AnimatedOpacity(
                opacity: _holdController != null ? 1 : 0,
                duration: const Duration(milliseconds: 150),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(20)),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '2x',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                      ),
                      SizedBox(width: 4),
                      Icon(Icons.fast_forward_rounded, color: Colors.white, size: 18),
                    ],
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
