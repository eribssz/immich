import 'dart:async';

import 'package:flutter/material.dart';
import 'package:native_video_player/native_video_player.dart';

/// Immich Fork: playback speed for videos, a continuous slider from 0.10x to
/// 3x. The speed lives in the player itself, so each video starts at 1x.
const double kForkMinSpeed = 0.10;
const double kForkMaxSpeed = 3.0;

/// Whether the speed slider row is open. Shared by the chip and the row.
final forkSpeedOpen = ValueNotifier<bool>(false);

const List<Shadow> _shadows = [Shadow(color: Colors.black87, blurRadius: 6, offset: Offset(0, 1))];

String _label(double speed) {
  final s = speed.toStringAsFixed(2);
  return '${s.endsWith('.00') ? s.substring(0, s.length - 3) : s}x';
}

Widget _speedBuilder(NativeVideoPlayerController? controller, Widget Function(double speed) builder) {
  if (controller == null) {
    return builder(1);
  }
  return ValueListenableBuilder<double>(
    valueListenable: controller.onPlaybackSpeedChanged,
    builder: (_, speed, _) => builder(speed),
  );
}

/// The "1x" chip in the controls row. Tap to open or close the slider row.
class ForkSpeedChip extends StatelessWidget {
  final NativeVideoPlayerController? controller;
  final VoidCallback onInteract;

  const ForkSpeedChip({super.key, required this.controller, required this.onInteract});

  @override
  Widget build(BuildContext context) {
    return _speedBuilder(
      controller,
      (speed) => TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          minimumSize: const Size(0, 36),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: controller == null
            ? null
            : () {
                forkSpeedOpen.value = !forkSpeedOpen.value;
                onInteract();
              },
        icon: const Icon(Icons.speed_rounded, size: 20, shadows: _shadows),
        label: Text(
          _label(speed),
          style: const TextStyle(
            fontWeight: FontWeight.w500,
            fontFeatures: [FontFeature.tabularFigures()],
            shadows: _shadows,
          ),
        ),
      ),
    );
  }
}

/// The slider row, shown under the controls row while open.
class ForkSpeedSlider extends StatefulWidget {
  final NativeVideoPlayerController? controller;
  final VoidCallback onInteract;

  const ForkSpeedSlider({super.key, required this.controller, required this.onInteract});

  @override
  State<ForkSpeedSlider> createState() => _ForkSpeedSliderState();
}

class _ForkSpeedSliderState extends State<ForkSpeedSlider> {
  static void _close() => WidgetsBinding.instance.addPostFrameCallback((_) => forkSpeedOpen.value = false);

  @override
  void didUpdateWidget(ForkSpeedSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Another video: close the row.
    if (oldWidget.controller != null && oldWidget.controller != widget.controller) {
      _close();
    }
  }

  @override
  void dispose() {
    _close();
    super.dispose();
  }

  void _set(double speed) {
    final c = widget.controller;
    if (c == null) {
      return;
    }
    unawaited(c.setPlaybackSpeed(double.parse(speed.clamp(kForkMinSpeed, kForkMaxSpeed).toStringAsFixed(2))));
    widget.onInteract();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: forkSpeedOpen,
      builder: (context, open, _) => AnimatedSize(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: !open || widget.controller == null
            ? const SizedBox(width: double.infinity)
            : _speedBuilder(
                widget.controller,
                (speed) => Row(
                  children: [
                    const SizedBox(width: 12),
                    const Text(
                      '0.1x',
                      style: TextStyle(color: Colors.white70, fontSize: 12, shadows: _shadows),
                    ),
                    Expanded(
                      child: Slider(
                        value: speed.clamp(kForkMinSpeed, kForkMaxSpeed),
                        min: kForkMinSpeed,
                        max: kForkMaxSpeed,
                        thumbColor: Colors.white,
                        activeColor: Colors.white,
                        inactiveColor: Colors.white38,
                        onChanged: _set,
                      ),
                    ),
                    const Text(
                      '3x',
                      style: TextStyle(color: Colors.white70, fontSize: 12, shadows: _shadows),
                    ),
                    const SizedBox(width: 4),
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 36),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: speed == 1 ? null : () => _set(1),
                      child: const Text(
                        '1x',
                        style: TextStyle(fontWeight: FontWeight.w600, shadows: _shadows),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
