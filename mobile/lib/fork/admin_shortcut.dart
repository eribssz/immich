// Immich Fork: "Administration" row in the profile panel, for admins only.
// Opens the web admin pages of the server address in use (local or remote).
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/providers/user.provider.dart';
import 'package:url_launcher/url_launcher.dart';

class ForkAdminButton extends ConsumerWidget {
  const ForkAdminButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isAdmin = ref.watch(currentUserProvider.select((u) => u?.isAdmin ?? false));
    // The address the app is using right now (follows automatic URL switching)
    final serverUrl = Store.tryGet(StoreKey.serverEndpoint) ?? Store.tryGet(StoreKey.serverUrl);
    if (!isAdmin || serverUrl == null || serverUrl.isEmpty) {
      return const SizedBox.shrink();
    }
    final labelStyle = context.themeData.textTheme.labelLarge;
    final color = labelStyle?.color?.withAlpha(250);
    return ListTile(
      dense: true,
      visualDensity: VisualDensity.standard,
      contentPadding: const EdgeInsets.only(left: 30, right: 30),
      minLeadingWidth: 40,
      leading: Icon(Icons.admin_panel_settings_outlined, color: color, size: 20),
      title: Text('Administration', style: labelStyle?.copyWith(color: color)),
      onTap: () => launchUrl(Uri.parse('${Uri.parse(serverUrl).origin}/admin'), mode: LaunchMode.externalApplication),
    );
  }
}
