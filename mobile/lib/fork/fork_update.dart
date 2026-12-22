// Immich Fork: update check against the fork's own GitHub releases, the
// Download row in the version panel, and the green dot on the avatar.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/models/server_info/server_info.model.dart';
import 'package:immich_mobile/providers/server_info.provider.dart';
import 'package:logging/logging.dart';
import 'package:url_launcher/url_launcher.dart';

/// Release tag this build came from, e.g. fork-v4.1.0. Set by the build workflow.
const kForkTag = String.fromEnvironment('FORK_TAG');

/// App Version text: the fork build (e.g. "Fork 4.0.1-r6"), or Immich's own
/// text in a build without a fork tag.
String forkVersionText(String fallback) => kForkTag.isEmpty ? fallback : 'Fork ${kForkTag.replaceFirst('fork-v', '')}';
const kForkRepo = 'eribssz/immich';
const _green = Color(0xFF3DBE6B);

class ForkRelease {
  final String tag;
  final String apkUrl;
  const ForkRelease(this.tag, this.apkUrl);

  /// fork-v4.1.0-r2 -> Fork 4.1.0-r2
  String get label => 'Fork ${tag.replaceFirst('fork-v', '')}';
}

/// The newest fork release when it differs from this build, otherwise null.
DateTime? _lastCheck;

final forkUpdateProvider = FutureProvider<ForkRelease?>((ref) async {
  if (kForkTag.isEmpty) {
    return null;
  }
  _lastCheck = DateTime.now();
  try {
    final response = await http
        .get(
          Uri.parse('https://api.github.com/repos/$kForkRepo/releases/latest'),
          headers: const {'Accept': 'application/vnd.github+json'},
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      return null;
    }
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final tag = json['tag_name'] as String?;
    if (tag == null || tag == kForkTag || !tag.startsWith('fork-v')) {
      return null;
    }
    final assets = (json['assets'] as List? ?? const []).cast<Map<String, dynamic>>();
    final apk = assets.where((a) => (a['name'] as String? ?? '').endsWith('.apk')).firstOrNull;
    final url = apk?['browser_download_url'] as String? ?? json['html_url'] as String?;
    return url == null ? null : ForkRelease(tag, url);
  } catch (error, stack) {
    Logger('ForkUpdate').warning('Update check failed', error, stack);
    return null;
  }
});

/// Download row at the bottom of the version box.
class ForkUpdateRow extends ConsumerWidget {
  const ForkUpdateRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final release = ref.watch(forkUpdateProvider).valueOrNull;
    if (release == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: _green.withAlpha(40),
          border: Border.all(color: _green.withAlpha(120), width: 0.75),
          borderRadius: const BorderRadius.all(Radius.circular(8)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Update available: ${release.label}',
                style: context.textTheme.labelLarge?.copyWith(color: _green),
              ),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _green,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              onPressed: () => launchUrl(Uri.parse(release.apkUrl), mode: LaunchMode.externalApplication),
              child: const Text('Download'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Green dot on the avatar while an app or server update is waiting.
/// Also checks again when the app comes back to the front, at most once an hour.
class ForkUpdateDot extends ConsumerStatefulWidget {
  final Widget child;
  const ForkUpdateDot({super.key, required this.child});

  @override
  ConsumerState<ForkUpdateDot> createState() => _ForkUpdateDotState();
}

class _ForkUpdateDotState extends ConsumerState<ForkUpdateDot> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _recheck);
  }

  void _recheck() {
    final last = _lastCheck;
    if (last == null || DateTime.now().difference(last) >= const Duration(hours: 1)) {
      ref.invalidate(forkUpdateProvider);
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.child;
    final appUpdate = ref.watch(forkUpdateProvider).valueOrNull != null;
    final serverUpdate = ref.watch(serverInfoProvider.select((s) => s.versionStatus == VersionStatus.serverOutOfDate));
    if (!appUpdate && !serverUpdate) {
      return child;
    }
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        Positioned(
          top: -1,
          right: -1,
          child: Container(
            width: 11,
            height: 11,
            decoration: BoxDecoration(
              color: _green,
              shape: BoxShape.circle,
              border: Border.all(color: context.colorScheme.surface, width: 2),
            ),
          ),
        ),
      ],
    );
  }
}
