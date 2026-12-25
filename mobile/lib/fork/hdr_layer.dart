// Immich Fork: draws a photo's HDR version on top of the normal one in the viewer, with a
// native Android view (ForkHdr.kt), and follows zoom and pan.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:immich_mobile/fork/hdr_boost.dart';
import 'package:immich_mobile/fork/hdr_cache.dart';
import 'package:immich_mobile/widgets/photo_view/photo_view.dart';

const _viewType = 'immich.fork/hdr';

/// Whether the phone can show a native view without slowing down everything Flutter draws.
bool? _fastLayer;

/// Shared by the pages of the viewer, and emptied when it closes.
final _cache = ForkHdrCache();
int _openLayers = 0;

class ForkHdrLayer extends StatefulWidget {
  /// The provider the viewer shows, which tells where the photo comes from.
  final ImageProvider provider;

  /// The photos before and after this one, asked for once this photo has stopped.
  final Iterable<ImageProvider> Function() neighbors;
  final PhotoViewControllerBase? controller;
  final Size viewportSize;

  /// Whether this is the photo being looked at.
  final bool active;

  /// Whether something else, like a motion photo's video, is shown in its place.
  final bool hidden;

  const ForkHdrLayer({
    super.key,
    required this.provider,
    required this.neighbors,
    required this.controller,
    required this.viewportSize,
    required this.active,
    required this.hidden,
  });

  @override
  State<ForkHdrLayer> createState() => _ForkHdrLayerState();
}

class _ForkHdrLayerState extends State<ForkHdrLayer> {
  static const _settleDelay = Duration(milliseconds: 250);

  StreamSubscription? _controllerSub;
  ValueNotifier<bool>? _scrolling;
  Animation<double>? _routeAnimation;
  Timer? _timer;

  ForkHdrPhoto? _photo;

  /// Set once the photo may be on screen. It then stays there until the page is gone.
  bool _shown = false;

  /// A photo that comes in after its page fades in instead of popping up.
  bool _fade = true;

  @override
  void initState() {
    super.initState();
    _openLayers++;
    kForkHdrChannel.setMethodCallHandler((call) async {
      if (call.method == 'ratio') {
        forkHdrScreenBoost.value = call.arguments as double?;
      }
    });
    _listenToController();
    _useCached();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scrolling = Scrollable.maybeOf(context, axis: Axis.horizontal)?.position.isScrollingNotifier;
    if (scrolling != _scrolling) {
      _scrolling?.removeListener(_onChanged);
      _scrolling = scrolling?..addListener(_onChanged);
    }
    final animation = ModalRoute.of(context)?.animation;
    if (animation != _routeAnimation) {
      _routeAnimation?.removeStatusListener(_onRouteStatus);
      _routeAnimation = animation?..addStatusListener(_onRouteStatus);
    }
    _update();
  }

  @override
  void didUpdateWidget(ForkHdrLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _listenToController();
    }
    if (oldWidget.provider != widget.provider) {
      _photo = null;
      _shown = false;
      _useCached();
    }
    _update();
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.addPostFrameCallback((_) => _publish());
    _scrolling?.removeListener(_onChanged);
    _routeAnimation?.removeStatusListener(_onRouteStatus);
    unawaited(_controllerSub?.cancel());
    // A swipe always has a page up, so this is the viewer closing.
    if (--_openLayers == 0) {
      _cache.clear();
    }
    super.dispose();
  }

  void _listenToController() {
    unawaited(_controllerSub?.cancel());
    _controllerSub = widget.controller?.outputStateStream.listen((_) {
      if (mounted && _shown) {
        setState(() {});
      }
    });
  }

  bool get _routeOpen => _routeAnimation == null || _routeAnimation!.isCompleted;

  void _onRouteStatus(AnimationStatus _) => _onChanged();

  void _onChanged() {
    if (mounted) {
      setState(_update);
    }
  }

  /// A neighbor prepared ahead of time can be shown from the first frame of the swipe.
  void _useCached() {
    _photo = _cache.peek(widget.provider);
    _fade = _photo == null || _fastLayer != true;
    if (_photo == null && _cache.pending(widget.provider) != null) {
      unawaited(_load());
    }
  }

  void _update() {
    final scrolling = _scrolling?.value == true;
    // On the slow layer, adding the view in the middle of a swipe makes the swipe stick.
    _shown = _shown || (_photo?.size != null && (_fastLayer == true || !scrolling));

    _timer?.cancel();
    if (widget.active && !scrolling && _routeOpen) {
      _timer = Timer(_settleDelay, _onSettled);
    }
    // Other widgets listen to this, and can't be told in the middle of a build.
    WidgetsBinding.instance.addPostFrameCallback((_) => _publish());
  }

  /// Tells the top bar and the details whether the photo being looked at is in HDR.
  void _publish() {
    if (mounted && widget.active && !widget.hidden && _shown) {
      forkHdrShownBy.value = this;
    } else if (forkHdrShownBy.value == this) {
      forkHdrShownBy.value = null;
    }
  }

  Future<void> _onSettled() async {
    if (_photo == null) {
      await _load();
    }
    // Only once this photo is done, so that it never waits for its neighbors.
    if (mounted && widget.active && _scrolling?.value != true) {
      _cache.keep(widget.provider, widget.neighbors());
    }
  }

  Future<void> _load() async {
    final provider = widget.provider;
    if (_fastLayer == null) {
      try {
        _fastLayer = await HybridAndroidViewController.checkIfSupported();
      } on PlatformException {
        _fastLayer = false;
      }
    }
    if (!mounted || widget.provider != provider) {
      return;
    }
    final photo = await _cache.load(provider);
    if (!mounted || widget.provider != provider) {
      return;
    }
    setState(() {
      _photo = photo;
      _update();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.hidden) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(child: Stack(children: [?_buildPhoto()]));
  }

  Widget? _buildPhoto() {
    final photo = _photo;
    final size = photo?.size;
    if (!_shown || photo == null || size == null || !_routeOpen) {
      return null;
    }
    // Both are null until the normal photo has its first frame, which starts unzoomed.
    final scale = widget.controller?.scale;
    final initialScale = widget.controller?.scaleBoundaries?.initialScale;
    final zoom = scale == null || initialScale == null ? 1.0 : scale / initialScale;
    // The photo shrinks while it's dragged down to close the viewer: leave that to the normal one.
    if (zoom < 0.99) {
      return null;
    }

    final viewport = widget.viewportSize;
    final fitted = applyBoxFit(BoxFit.contain, size, viewport).destination;
    // Same transform as PhotoView: scaled around the middle, then moved.
    return Positioned.fromRect(
      rect: Alignment.center.inscribe(fitted, Offset.zero & viewport),
      child: Transform.translate(
        offset: widget.controller?.position ?? Offset.zero,
        child: Transform.scale(
          scale: zoom,
          child: _HdrPhoto(key: ValueKey(photo.id), id: photo.id, fade: _fade),
        ),
      ),
    );
  }
}

class _HdrPhoto extends StatelessWidget {
  final int id;
  final bool fade;

  const _HdrPhoto({super.key, required this.id, required this.fade});

  @override
  Widget build(BuildContext context) {
    return PlatformViewLink(
      viewType: _viewType,
      surfaceFactory: (context, controller) => AndroidViewSurface(
        controller: controller as AndroidViewController,
        gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
        hitTestBehavior: PlatformViewHitTestBehavior.transparent,
      ),
      // Both kinds put the view in the app's real window; others go through an SDR texture, which
      // loses the HDR. "Expensive" makes all of Flutter draw a slower way while the view is up.
      onCreatePlatformView: (params) {
        final AndroidViewController controller = _fastLayer == true
            ? PlatformViewsService.initHybridAndroidView(
                id: params.id,
                viewType: _viewType,
                layoutDirection: TextDirection.ltr,
                creationParams: {'id': id, 'fade': fade},
                creationParamsCodec: const StandardMessageCodec(),
              )
            : PlatformViewsService.initExpensiveAndroidView(
                id: params.id,
                viewType: _viewType,
                layoutDirection: TextDirection.ltr,
                creationParams: {'id': id, 'fade': fade},
                creationParamsCodec: const StandardMessageCodec(),
              );
        controller.addOnPlatformViewCreatedListener(params.onPlatformViewCreated);
        unawaited(controller.create());
        return controller;
      },
    );
  }
}
