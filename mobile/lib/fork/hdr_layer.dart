// Immich Fork (HDR test): once a photo has stopped in the viewer, draws its HDR version on top of
// the normal one with a native Android view (ForkHdr.kt), and follows zoom and pan.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:immich_mobile/presentation/widgets/images/local_image_provider.dart';
import 'package:immich_mobile/presentation/widgets/images/remote_image_provider.dart';
import 'package:immich_mobile/utils/image_url_builder.dart';
import 'package:immich_mobile/widgets/photo_view/photo_view.dart';

const _channelName = 'immich.fork/hdr';
const _channel = MethodChannel(_channelName);

/// How much brighter than normal white the screen can go right now. 1 = no HDR.
final _screenBoost = ValueNotifier<double?>(null);

/// Whether the phone can show a native view without slowing down everything Flutter draws.
bool? _fastLayer;

class ForkHdrLayer extends StatefulWidget {
  /// The provider the viewer shows, which tells where the photo comes from.
  final ImageProvider provider;
  final PhotoViewControllerBase controller;
  final Size viewportSize;

  /// Whether this is the photo being looked at.
  final bool active;

  const ForkHdrLayer({
    super.key,
    required this.provider,
    required this.controller,
    required this.viewportSize,
    required this.active,
  });

  @override
  State<ForkHdrLayer> createState() => _ForkHdrLayerState();
}

class _ForkHdrLayerState extends State<ForkHdrLayer> {
  static const _settleDelay = Duration(milliseconds: 250);
  static int _nextId = 0;

  StreamSubscription? _controllerSub;
  ValueNotifier<bool>? _scrolling;
  Animation<double>? _routeAnimation;
  Timer? _timer;

  /// Set once the photo has been put on screen, which never happens during a swipe.
  bool _shown = false;
  int? _id;
  Size? _photoSize;
  String? _status;

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'ratio') {
        _screenBoost.value = call.arguments as double?;
      }
    });
    _listenToController();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scrolling = Scrollable.maybeOf(context, axis: Axis.horizontal)?.position.isScrollingNotifier;
    if (scrolling != _scrolling) {
      _scrolling?.removeListener(_onScrolling);
      _scrolling = scrolling?..addListener(_onScrolling);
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
      _release();
    }
    _update();
  }

  @override
  void dispose() {
    _scrolling?.removeListener(_onScrolling);
    _routeAnimation?.removeStatusListener(_onRouteStatus);
    unawaited(_controllerSub?.cancel());
    _release();
    super.dispose();
  }

  void _listenToController() {
    unawaited(_controllerSub?.cancel());
    _controllerSub = widget.controller.outputStateStream.listen((_) {
      if (mounted && _photoSize != null) {
        setState(() {});
      }
    });
  }

  bool get _routeOpen => _routeAnimation == null || _routeAnimation!.isCompleted;

  void _onRouteStatus(AnimationStatus _) {
    if (mounted) {
      setState(_update);
    }
  }

  void _onScrolling() {
    if (mounted) {
      setState(_update);
    }
  }

  void _update() {
    final scrolling = _scrolling?.value == true;
    if (!widget.active) {
      _timer?.cancel();
      // Adding or removing the native view costs a frame or more, so wait for the swipe to end.
      if (!scrolling || !_shown) {
        _release();
      }
      return;
    }
    if (_id != null) {
      _shown = _shown || (_photoSize != null && !scrolling);
      return;
    }
    _timer?.cancel();
    if (!scrolling && _routeOpen) {
      _timer = Timer(_settleDelay, _load);
    }
  }

  void _release() {
    _timer?.cancel();
    final id = _id;
    if (id != null) {
      unawaited(_channel.invokeMethod('release', {'id': id}));
    }
    _id = null;
    _photoSize = null;
    _shown = false;
    _status = null;
  }

  Future<void> _load() async {
    final (String? localId, String? url, String from) = switch (widget.provider) {
      LocalFullImageProvider p => (p.id, null, 'phone file'),
      RemoteFullImageProvider p => (null, getOriginalUrlForRemoteId(p.assetId, edited: p.edited), 'server original'),
      _ => (null, null, ''),
    };
    if (localId == null && url == null) {
      return;
    }

    final id = _id = _nextId++;
    setState(() => _status = 'loading $from');
    Map<String, Object?>? photo;
    String? error;
    try {
      _fastLayer ??= await HybridAndroidViewController.checkIfSupported();
      if (!mounted || _id != id) {
        return;
      }
      photo = await _channel.invokeMapMethod<String, Object?>('load', {'id': id, 'localId': localId, 'url': url});
    } on PlatformException catch (e) {
      error = 'failed: ${e.message}';
    }
    if (!mounted || _id != id) {
      return;
    }
    setState(() {
      final width = photo?['width'] as int?;
      final height = photo?['height'] as int?;
      if (width == null || height == null) {
        _status = '${error ?? photo?['reason']} ($from)';
        return;
      }
      _photoSize = Size(width.toDouble(), height.toDouble());
      _status = photo?['hdrScreen'] == true
          ? 'on ($from, ${_fastLayer == true ? 'fast' : 'slow'} layer)'
          : 'photo has HDR, but this screen reports none ($from)';
      _update();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active && !_shown) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      child: Stack(
        children: [
          ?_buildPhoto(),
          if (_status != null)
            Positioned(
              left: 12,
              top: MediaQuery.paddingOf(context).top + kToolbarHeight + 8,
              child: _StatusLabel(status: _status!, showBoost: _photoSize != null),
            ),
        ],
      ),
    );
  }

  Widget? _buildPhoto() {
    final photoSize = _photoSize;
    final scale = widget.controller.scale;
    final initialScale = widget.controller.scaleBoundaries?.initialScale;
    if (!_shown || photoSize == null || scale == null || initialScale == null || !_routeOpen) {
      return null;
    }
    // The photo shrinks while it's dragged down to close the viewer: leave that to the normal one.
    final zoom = scale / initialScale;
    if (zoom < 0.99) {
      return null;
    }

    final viewport = widget.viewportSize;
    final fitted = applyBoxFit(BoxFit.contain, photoSize, viewport).destination;
    // Same transform as PhotoView: scaled around the middle, then moved.
    return Positioned.fromRect(
      rect: Alignment.center.inscribe(fitted, Offset.zero & viewport),
      child: Transform.translate(
        offset: widget.controller.position,
        child: Transform.scale(
          scale: zoom,
          child: _HdrPhoto(key: ValueKey(_id), id: _id!),
        ),
      ),
    );
  }
}

class _HdrPhoto extends StatelessWidget {
  final int id;

  const _HdrPhoto({super.key, required this.id});

  @override
  Widget build(BuildContext context) {
    return PlatformViewLink(
      viewType: _channelName,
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
                viewType: _channelName,
                layoutDirection: TextDirection.ltr,
                creationParams: id,
                creationParamsCodec: const StandardMessageCodec(),
              )
            : PlatformViewsService.initExpensiveAndroidView(
                id: params.id,
                viewType: _channelName,
                layoutDirection: TextDirection.ltr,
                creationParams: id,
                creationParamsCodec: const StandardMessageCodec(),
              );
        controller.addOnPlatformViewCreatedListener(params.onPlatformViewCreated);
        unawaited(controller.create());
        return controller;
      },
    );
  }
}

class _StatusLabel extends StatelessWidget {
  final String status;
  final bool showBoost;

  const _StatusLabel({required this.status, required this.showBoost});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: ValueListenableBuilder(
          valueListenable: _screenBoost,
          builder: (context, boost, _) => Text(
            'HDR test: $status${showBoost && boost != null ? ', boost ${boost.toStringAsFixed(1)}x' : ''}',
            style: const TextStyle(color: Colors.white, fontSize: 11, decoration: TextDecoration.none),
          ),
        ),
      ),
    );
  }
}
