// Immich Fork: the fold-out account list under the profile card, and the
// saved-account shortcuts on the login screen.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:immich_mobile/extensions/build_context_extensions.dart';
import 'package:immich_mobile/extensions/theme_extensions.dart';
import 'package:immich_mobile/fork/account_registry.dart';

class _AccountAvatar extends StatelessWidget {
  final ForkAccount account;
  const _AccountAvatar({required this.account});

  @override
  Widget build(BuildContext context) {
    final letter = account.label.isEmpty ? '?' : account.label.characters.first.toUpperCase();
    final fallback = CircleAvatar(
      radius: 17,
      backgroundColor: context.colorScheme.secondaryContainer,
      child: Text(
        letter,
        style: TextStyle(color: context.colorScheme.onSecondaryContainer, fontWeight: FontWeight.w600),
      ),
    );
    return FutureBuilder<File>(
      future: AccountRegistry.I.avatarFile(account.id),
      builder: (context, snapshot) {
        final file = snapshot.data;
        if (file == null || !file.existsSync()) {
          return fallback;
        }
        return CircleAvatar(
          radius: 17,
          backgroundColor: context.colorScheme.secondaryContainer,
          backgroundImage: FileImage(file),
          onBackgroundImageError: (_, _) {},
        );
      },
    );
  }
}

class _AccountTile extends StatelessWidget {
  final ForkAccount account;
  final VoidCallback onTap;
  const _AccountTile({required this.account, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      minLeadingWidth: 50,
      leading: Padding(
        padding: const EdgeInsets.only(left: 5),
        child: _AccountAvatar(account: account),
      ),
      title: Text(account.label, style: context.textTheme.titleSmall),
      subtitle: Text(
        account.serverLabel,
        style: context.textTheme.bodySmall?.copyWith(color: context.colorScheme.onSurfaceSecondary),
      ),
      onTap: onTap,
    );
  }
}

Future<void> _switchWithProgress(BuildContext context, Future<void> Function() action) async {
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const Center(child: CircularProgressIndicator()),
  ).ignore();
  await action();
}

/// Wraps today's profile card: a small arrow folds out the other saved
/// accounts and "Add account" under it.
class ForkAccountFold extends StatefulWidget {
  final Widget child;
  const ForkAccountFold({super.key, required this.child});

  @override
  State<ForkAccountFold> createState() => _ForkAccountFoldState();
}

class _ForkAccountFoldState extends State<ForkAccountFold> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final others = AccountRegistry.isLoaded ? AccountRegistry.I.others : const <ForkAccount>[];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: () => setState(() => _open = !_open),
          child: Row(
            children: [
              Expanded(child: widget.child),
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Icon(
                  _open ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                  color: context.primaryColor,
                ),
              ),
            ],
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          child: !_open
              ? const SizedBox(width: double.infinity)
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final account in others)
                      _AccountTile(
                        account: account,
                        onTap: () => _switchWithProgress(context, () => AccountRegistry.I.switchTo(account.id)),
                      ),
                    ListTile(
                      dense: true,
                      minLeadingWidth: 50,
                      leading: Padding(
                        padding: const EdgeInsets.only(left: 10),
                        child: Icon(Icons.add_rounded, color: context.primaryColor),
                      ),
                      title: Text(
                        'Add account',
                        style: context.textTheme.titleSmall?.copyWith(color: context.primaryColor),
                      ),
                      onTap: () => _switchWithProgress(context, AccountRegistry.I.addAccount),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// On the login screen: go back to an account that is already logged in.
class ForkSavedAccountsOnLogin extends StatelessWidget {
  const ForkSavedAccountsOnLogin({super.key});

  @override
  Widget build(BuildContext context) {
    final others = AccountRegistry.isLoaded ? AccountRegistry.I.others : const <ForkAccount>[];
    if (others.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Saved accounts',
            textAlign: TextAlign.center,
            style: context.textTheme.labelMedium?.copyWith(color: context.colorScheme.onSurfaceSecondary),
          ),
          for (final account in others)
            _AccountTile(
              account: account,
              onTap: () => _switchWithProgress(context, () => AccountRegistry.I.switchTo(account.id)),
            ),
        ],
      ),
    );
  }
}
