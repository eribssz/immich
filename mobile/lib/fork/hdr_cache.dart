// Immich Fork: keeps the photo being looked at and its neighbors decoded in HDR, so a
// swipe shows the next photo in HDR right away.
import 'dart:async';

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/presentation/widgets/images/local_image_provider.dart';
import 'package:immich_mobile/presentation/widgets/images/remote_image_provider.dart';
import 'package:immich_mobile/utils/image_url_builder.dart';
import 'package:logging/logging.dart';
import 'package:openapi/api.dart';

const kForkHdrChannel = MethodChannel('immich.fork/hdr');

final _log = Logger('ForkHdr');

/// A photo as decoded by ForkHdr.kt, which holds the pixels under [id].
class ForkHdrPhoto {
  final int id;

  /// Null when the photo can't be shown in HDR.
  final Size? size;

  const ForkHdrPhoto(this.id, this.size);
}

class _Entry {
  final int id;
  late final Future<ForkHdrPhoto> future;
  ForkHdrPhoto? photo;

  _Entry(this.id);
}

class ForkHdrCache {
  static int _nextId = 0;

  final _entries = <ImageProvider, _Entry>{};

  /// The decoded photo, if it's ready.
  ForkHdrPhoto? peek(ImageProvider provider) => _entries[provider]?.photo;

  /// The photo being prepared, if any.
  Future<ForkHdrPhoto>? pending(ImageProvider provider) => _entries[provider]?.future;

  /// Decodes a photo, or returns the one already decoded.
  Future<ForkHdrPhoto> load(ImageProvider provider) {
    final existing = _entries[provider];
    if (existing != null) {
      return existing.future;
    }
    final entry = _entries[provider] = _Entry(_nextId++);
    return entry.future = _load(provider, entry);
  }

  Future<ForkHdrPhoto> _load(ImageProvider provider, _Entry entry) async {
    final (String? localId, String? url) = switch (provider) {
      LocalFullImageProvider p => (p.id, null),
      RemoteFullImageProvider p => (null, _remoteUrl(p)),
      _ => (null, null),
    };
    if (localId == null && url == null) {
      return entry.photo = ForkHdrPhoto(entry.id, null);
    }

    Map<String, Object?>? result;
    try {
      result = await kForkHdrChannel.invokeMapMethod<String, Object?>('load', {
        'id': entry.id,
        'localId': localId,
        'url': url,
      });
    } on PlatformException catch (e) {
      result = {'error': e.message};
    }
    if (result?['error'] case final error?) {
      _log.warning('Could not load the HDR version: $error');
    }

    final width = result?['width'] as int?;
    final height = result?['height'] as int?;
    final size = width == null || height == null ? null : Size(width.toDouble(), height.toDouble());
    return entry.photo = ForkHdrPhoto(entry.id, size);
  }

  /// The same file the viewer ends up showing, so "Load original image" decides here too.
  static String _remoteUrl(RemoteFullImageProvider p) => SettingsRepository.instance.appConfig.image.loadOriginal
      ? getOriginalUrlForRemoteId(p.assetId, edited: p.edited)
      : getThumbnailUrlForRemoteId(p.assetId, type: AssetMediaSize.preview, thumbhash: p.thumbhash, edited: p.edited);

  /// Keeps [current] and prepares [neighbors]; everything else is let go.
  void keep(ImageProvider current, Iterable<ImageProvider> neighbors) {
    final wanted = {current, ...neighbors};
    for (final provider in _entries.keys.toList()) {
      if (!wanted.contains(provider)) {
        _release(provider);
      }
    }
    for (final provider in neighbors) {
      unawaited(load(provider));
    }
  }

  void clear() => _entries.keys.toList().forEach(_release);

  void _release(ImageProvider provider) {
    final entry = _entries.remove(provider);
    if (entry != null) {
      unawaited(kForkHdrChannel.invokeMethod('release', {'id': entry.id}));
    }
  }
}
