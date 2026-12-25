// Immich Fork (HDR test): keeps the photo being looked at and its neighbors decoded in HDR, so a
// swipe shows the next photo in HDR right away.
import 'dart:async';

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:immich_mobile/presentation/widgets/images/local_image_provider.dart';
import 'package:immich_mobile/presentation/widgets/images/remote_image_provider.dart';
import 'package:immich_mobile/utils/image_url_builder.dart';

const kForkHdrChannel = MethodChannel('immich.fork/hdr');

/// A photo as decoded by ForkHdr.kt, which holds the pixels under [id].
class ForkHdrPhoto {
  final int id;

  /// Null when the photo can't be shown in HDR.
  final Size? size;
  final String status;

  const ForkHdrPhoto(this.id, this.size, this.status);
}

class _Entry {
  final int id;
  final bool unmeteredOnly;
  late final Future<ForkHdrPhoto> future;
  ForkHdrPhoto? photo;

  _Entry(this.id, this.unmeteredOnly);
}

class ForkHdrCache {
  static int _nextId = 0;

  final _entries = <ImageProvider, _Entry>{};

  /// The decoded photo, if it's ready.
  ForkHdrPhoto? peek(ImageProvider provider) => _entries[provider]?.photo;

  /// The photo being prepared, if any.
  Future<ForkHdrPhoto>? pending(ImageProvider provider) => _entries[provider]?.future;

  /// Decodes a photo, or returns the one already decoded. With [unmeteredOnly], a photo that has to
  /// be downloaded is skipped on mobile data.
  Future<ForkHdrPhoto> load(ImageProvider provider, {bool unmeteredOnly = false}) {
    final existing = _entries[provider];
    if (existing != null) {
      return existing.future;
    }
    final entry = _entries[provider] = _Entry(_nextId++, unmeteredOnly);
    return entry.future = _load(provider, entry);
  }

  Future<ForkHdrPhoto> _load(ImageProvider provider, _Entry entry) async {
    final (String? localId, String? url, String from) = switch (provider) {
      LocalFullImageProvider p => (p.id, null, 'phone file'),
      RemoteFullImageProvider p => (null, getOriginalUrlForRemoteId(p.assetId, edited: p.edited), 'server original'),
      _ => (null, null, ''),
    };
    if (localId == null && url == null) {
      return entry.photo = ForkHdrPhoto(entry.id, null, 'unsupported source');
    }

    Map<String, Object?>? result;
    String? error;
    try {
      result = await kForkHdrChannel.invokeMapMethod<String, Object?>('load', {
        'id': entry.id,
        'localId': localId,
        'url': url,
        'unmeteredOnly': entry.unmeteredOnly,
      });
    } on PlatformException catch (e) {
      error = 'failed: ${e.message}';
    }

    final width = result?['width'] as int?;
    final height = result?['height'] as int?;
    if (width == null || height == null) {
      final photo = ForkHdrPhoto(entry.id, null, '${error ?? result?['reason']} ($from)');
      // Only a neighbor that was skipped: opening it still has to load it.
      if (result?['reason'] == 'metered' && _entries[provider] == entry) {
        _entries.remove(provider);
      }
      return entry.photo = photo;
    }
    return entry.photo = ForkHdrPhoto(
      entry.id,
      Size(width.toDouble(), height.toDouble()),
      result?['hdrScreen'] == true ? 'on ($from)' : 'photo has HDR, but this screen reports none ($from)',
    );
  }

  /// Keeps [current] and prepares [neighbors]; everything else is let go.
  void keep(ImageProvider current, Iterable<ImageProvider> neighbors) {
    final wanted = {current, ...neighbors};
    for (final provider in _entries.keys.toList()) {
      if (!wanted.contains(provider)) {
        _release(provider);
      }
    }
    for (final provider in neighbors) {
      unawaited(load(provider, unmeteredOnly: true));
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
