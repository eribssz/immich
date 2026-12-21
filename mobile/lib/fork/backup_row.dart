// Immich Fork: "Backup" row in the profile panel, replacing the cloud button
// that used to sit in the top bar.
import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/routing/router.dart';

class ForkBackupButton extends StatelessWidget {
  const ForkBackupButton({super.key});

  @override
  Widget build(BuildContext context) {
    final labelStyle = context.themeData.textTheme.labelLarge;
    final color = labelStyle?.color?.withAlpha(250);
    return ListTile(
      dense: true,
      visualDensity: VisualDensity.standard,
      contentPadding: const EdgeInsets.only(left: 30, right: 30),
      minLeadingWidth: 40,
      leading: Icon(Icons.backup_outlined, color: color, size: 20),
      title: Text(context.t.backup_controller_page_backup, style: labelStyle?.copyWith(color: color)),
      onTap: () {
        Navigator.of(context).pop();
        unawaited(context.pushRoute(const BackupRoute()));
      },
    );
  }
}
