// Immich Fork: lock an account behind the phone's fingerprint or screen lock.
//
// A locked account asks when switching to it, when the app opens on it, and
// when coming back to the app after [kForkLockAfter] away. While it's locked
// a cover hides the app, and the recent apps screen shows no preview
// (Android 13 and newer). If the phone has no screen lock at all, the lock
// can't be turned on, and an existing lock lets you in, so nobody gets
// locked out.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:immich_mobile/fork/account_registry.dart';
import 'package:local_auth/error_codes.dart' as auth_error;
import 'package:local_auth/local_auth.dart';
import 'package:logging/logging.dart';

const kForkLockAfter = Duration(minutes: 1);

final _log = Logger('ForkAccountLock');
final _localAuth = LocalAuthentication();

enum ForkAuthResult { ok, noScreenLock, failed }

/// Fingerprint, face or the phone's PIN/pattern/password.
Future<ForkAuthResult> forkAuthenticate(String reason) async {
  try {
    if (!await _localAuth.isDeviceSupported()) {
      return ForkAuthResult.noScreenLock;
    }
    final ok = await _localAuth.authenticate(
      localizedReason: reason,
      options: const AuthenticationOptions(stickyAuth: true),
    );
    return ok ? ForkAuthResult.ok : ForkAuthResult.failed;
  } on PlatformException catch (e) {
    _log.warning('Authentication error: ${e.code}');
    if (e.code == auth_error.notAvailable || e.code == auth_error.passcodeNotSet || e.code == auth_error.notEnrolled) {
      return ForkAuthResult.noScreenLock;
    }
    return ForkAuthResult.failed;
  } catch (e) {
    _log.warning('Authentication error: $e');
    return ForkAuthResult.failed;
  }
}

/// Switch to [account], asking first if it is locked. Returns false when the
/// person cancelled.
Future<bool> forkUnlockBeforeSwitch(ForkAccount account) async {
  if (!account.locked) {
    return true;
  }
  final result = await forkAuthenticate('Unlock ${account.label}');
  return result != ForkAuthResult.failed;
}

/// Turn the active account's lock on or off; both ask first.
/// Returns an error text to show, or null.
Future<String?> forkSetActiveLock(bool locked) async {
  final result = await forkAuthenticate(locked ? 'Lock this account' : 'Unlock this account');
  if (result == ForkAuthResult.failed) {
    return null;
  }
  if (locked && result == ForkAuthResult.noScreenLock) {
    return 'Set a screen lock on the phone first';
  }
  await AccountRegistry.I.setActiveLocked(locked);
  await AccountRegistry.setRecentsHidden(locked);
  return null;
}

/// Covers the whole app while the active account is locked.
class ForkLockGate extends StatefulWidget {
  final Widget child;
  const ForkLockGate({super.key, required this.child});

  @override
  State<ForkLockGate> createState() => _ForkLockGateState();
}

class _ForkLockGateState extends State<ForkLockGate> with WidgetsBindingObserver {
  bool _locked = false;
  bool _covered = false;
  bool _prompting = false;
  DateTime? _awaySince;

  ForkAccount? get _account => AccountRegistry.isLoaded ? AccountRegistry.I.active : null;
  bool get _isLockedAccount => _account?.locked ?? false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_isLockedAccount) {
      unawaited(AccountRegistry.setRecentsHidden(true));
      if (AccountRegistry.I.skipLockOnce) {
        unawaited(AccountRegistry.I.consumeSkipLock());
      } else {
        _locked = true;
        WidgetsBinding.instance.addPostFrameCallback((_) => _unlock());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_isLockedAccount || _prompting) {
      return;
    }
    switch (state) {
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        _awaySince ??= DateTime.now();
        if (!_covered) {
          setState(() => _covered = true);
        }
      case AppLifecycleState.resumed:
        final since = _awaySince;
        _awaySince = null;
        if (!_locked && since != null && DateTime.now().difference(since) >= kForkLockAfter) {
          setState(() {
            _locked = true;
            _covered = false;
          });
          unawaited(_unlock());
        } else if (_covered) {
          setState(() => _covered = false);
        }
      default:
    }
  }

  Future<void> _unlock() async {
    if (_prompting || !mounted) {
      return;
    }
    _prompting = true;
    final result = await forkAuthenticate('Unlock ${_account?.label ?? 'account'}');
    _prompting = false;
    if (!mounted) {
      return;
    }
    setState(() {
      // No screen lock on the phone any more: let the person in.
      _locked = result == ForkAuthResult.failed;
      _covered = false;
      _awaySince = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final showCover = _locked || _covered;
    return Stack(
      children: [
        widget.child,
        if (showCover)
          Positioned.fill(
            child: _locked ? _LockScreen(account: _account, onUnlock: _unlock) : const _Cover(),
          ),
      ],
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover();

  @override
  Widget build(BuildContext context) => ColoredBox(color: Theme.of(context).colorScheme.surface);
}

class _LockScreen extends StatelessWidget {
  final ForkAccount? account;
  final VoidCallback onUnlock;

  const _LockScreen({required this.account, required this.onUnlock});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final others = AccountRegistry.isLoaded
        ? AccountRegistry.I.others.where((a) => !a.locked).toList()
        : const <ForkAccount>[];
    return Material(
      color: scheme.surface,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SvgPicture.asset('assets/immich-logo.svg', height: 48),
                const SizedBox(height: 24),
                Icon(Icons.lock_rounded, size: 32, color: scheme.primary),
                const SizedBox(height: 12),
                Text(account?.label ?? '', style: text.titleMedium, textAlign: TextAlign.center),
                if ((account?.serverLabel ?? '').isNotEmpty)
                  Text(
                    account!.serverLabel,
                    style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                    textAlign: TextAlign.center,
                  ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: onUnlock,
                  icon: const Icon(Icons.fingerprint_rounded),
                  label: const Text('Unlock'),
                ),
                for (final other in others) ...[
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () => AccountRegistry.I.switchTo(other.id),
                    child: Text('Switch to ${other.label}'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
