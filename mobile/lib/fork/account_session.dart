// Immich Fork: keeps the shared cookie store and the account list in step
// with the active account.
import 'dart:async';

import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/models/user.model.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/fork/account_registry.dart';
import 'package:immich_mobile/infrastructure/repositories/network.repository.dart';
import 'package:immich_mobile/providers/infrastructure/platform.provider.dart';
import 'package:immich_mobile/services/api.service.dart';
import 'package:logging/logging.dart';

final _log = Logger('ForkAccountSession');

/// After a switch, the native cookie store still holds the previous account's
/// login cookie for the same server. Replace it with this account's token
/// before any request goes out.
Future<void> forkRestoreAccountCookies() async {
  if (!AccountRegistry.isLoaded || !AccountRegistry.I.needsCookieRestore) {
    return;
  }
  try {
    await networkApi.clearCookies();
    final token = Store.tryGet(StoreKey.accessToken);
    final urls = ApiService.getServerUrls();
    if (token != null && token.isNotEmpty && urls.isNotEmpty) {
      await NetworkRepository.setHeaders(ApiService.getRequestHeaders(), urls, token: token);
    }
    await AccountRegistry.I.clearCookieRestore();
  } catch (error, stack) {
    _log.severe('Could not restore the account login cookie', error, stack);
  }
}

/// Remember who is logged in to the active account, for the switcher list.
Future<void> forkSaveAccountProfile(UserDto user, ApiService api) async {
  if (!AccountRegistry.isLoaded) {
    return;
  }
  try {
    await AccountRegistry.I.updateActiveProfile(
      userId: user.id,
      name: user.name,
      email: user.email,
      serverUrl: Store.tryGet(StoreKey.serverUrl),
    );
  } catch (error, stack) {
    _log.warning('Could not save the account profile', error, stack);
  }
  unawaited(_saveAvatar(user, api));
}

/// Keep a copy of the profile picture, so the switcher can show it while
/// another account is active.
Future<void> _saveAvatar(UserDto user, ApiService api) async {
  try {
    final file = await AccountRegistry.I.avatarFile(AccountRegistry.I.activeId);
    if (!user.hasProfileImage) {
      if (file.existsSync()) {
        file.deleteSync();
      }
      return;
    }
    final response = await api.usersApi.getProfileImageWithHttpInfo(user.id);
    if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
      await file.writeAsBytes(response.bodyBytes, flush: true);
    }
  } catch (error, stack) {
    _log.warning('Could not save the profile picture', error, stack);
  }
}
