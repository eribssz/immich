// Immich Fork: turns the HDR version of photos on or off, in Settings > Asset Viewer > Photos.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/providers/infrastructure/settings.provider.dart';
import 'package:immich_ui/immich_ui.dart';

class ForkHdrSetting extends HookConsumerWidget {
  const ForkHdrSetting({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hdr = useState(ref.watch(appConfigProvider).image.hdr);
    useValueChanged<bool, void>(hdr.value, (_, _) {
      unawaited(ref.read(settingsProvider).write(.imageHdr, hdr.value));
    });

    return SettingsSwitchListTile(
      valueNotifier: hdr,
      title: 'HDR photos',
      subtitle:
          'Shows Ultra HDR photos in HDR, drawn on top of the normal photo (Android 14 or newer). '
          'Photos above 12 MP are reduced until you zoom in, then the part on screen gets full detail (JPEG only). '
          'Disable to see only the normal photo, without HDR.',
    );
  }
}
