// Immich Fork: several saved accounts, each with its own database file.
//
// Everything the app keeps for an account (login token, server URL, network
// settings, synced library, backup choices) lives in its SQLite database, so
// switching accounts means opening another database file and restarting.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class ForkAccount {
  final String id;
  final String dbName;
  String? userId;
  String? name;
  String? email;
  String? serverUrl;

  /// Ask for the phone's fingerprint or screen lock before showing this account.
  bool locked;

  /// Group by date in Photos and in albums.
  bool groupPhotos;
  bool groupAlbums;

  ForkAccount({
    required this.id,
    required this.dbName,
    this.userId,
    this.name,
    this.email,
    this.serverUrl,
    this.locked = false,
    this.groupPhotos = true,
    this.groupAlbums = true,
  });

  bool get isLoggedIn => email != null && email!.isNotEmpty;

  String get label => (name != null && name!.isNotEmpty) ? name! : (email ?? '');

  /// Server host for display, e.g. photos.example.com
  String get serverLabel {
    final url = serverUrl;
    if (url == null || url.isEmpty) {
      return '';
    }
    final host = Uri.tryParse(url)?.host ?? '';
    return host.isEmpty ? url : host;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'dbName': dbName,
    'userId': userId,
    'name': name,
    'email': email,
    'serverUrl': serverUrl,
    'locked': locked,
    'groupPhotos': groupPhotos,
    'groupAlbums': groupAlbums,
  };

  factory ForkAccount.fromJson(Map<String, dynamic> json) => ForkAccount(
    id: json['id'] as String,
    dbName: json['dbName'] as String,
    userId: json['userId'] as String?,
    name: json['name'] as String?,
    email: json['email'] as String?,
    serverUrl: json['serverUrl'] as String?,
    locked: json['locked'] == true,
    groupPhotos: json['groupPhotos'] != false,
    groupAlbums: json['groupAlbums'] != false,
  );
}

class AccountRegistry {
  static const _fileName = 'fork_accounts.json';
  static const _defaultDbName = 'immich';
  static const _channel = MethodChannel('immich.fork/restart');
  static final _log = Logger('AccountRegistry');

  static AccountRegistry? _instance;

  /// Loaded by [load] before the database opens.
  static AccountRegistry get I => _instance!;
  static bool get isLoaded => _instance != null;

  final File _file;
  final List<ForkAccount> accounts;
  String activeId;

  /// True right after a switch: the shared cookie store still holds the
  /// previous account's login and must be reset before any request.
  bool needsCookieRestore;

  /// True right after switching to a locked account that was just unlocked,
  /// so the app doesn't ask again when it restarts on it.
  bool skipLockOnce;

  AccountRegistry._(this._file, this.accounts, this.activeId, this.needsCookieRestore, {this.skipLockOnce = false});

  static Future<AccountRegistry> load() async {
    if (_instance != null) {
      return _instance!;
    }
    final dir = await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, _fileName));
    AccountRegistry? registry;
    try {
      if (await file.exists()) {
        final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        final accounts = (json['accounts'] as List)
            .map((e) => ForkAccount.fromJson(e as Map<String, dynamic>))
            .toList();
        final activeId = json['activeId'] as String;
        if (accounts.any((a) => a.id == activeId)) {
          registry = AccountRegistry._(
            file,
            accounts,
            activeId,
            json['needsCookieRestore'] == true,
            skipLockOnce: json['skipLockOnce'] == true,
          );
        }
      }
    } catch (error, stack) {
      _log.severe('Could not read the saved accounts, starting with the default one', error, stack);
    }
    registry ??= AccountRegistry._(file, [ForkAccount(id: 'a0', dbName: _defaultDbName)], 'a0', false);
    return _instance = registry;
  }

  ForkAccount get active => accounts.firstWhere((a) => a.id == activeId);

  String get activeDbName => active.dbName;

  /// Saved accounts other than the active one that can be switched to.
  List<ForkAccount> get others => accounts.where((a) => a.id != activeId && a.isLoggedIn).toList();

  Future<void> _save() async {
    final json = {
      'activeId': activeId,
      'needsCookieRestore': needsCookieRestore,
      'skipLockOnce': skipLockOnce,
      'accounts': accounts.map((a) => a.toJson()).toList(),
    };
    await _file.writeAsString(jsonEncode(json), flush: true);
  }

  /// Called after a successful login or session resume.
  Future<void> updateActiveProfile({String? userId, String? name, String? email, String? serverUrl}) async {
    final a = active;
    if (a.userId == userId && a.name == name && a.email == email && a.serverUrl == serverUrl) {
      return;
    }
    a
      ..userId = userId
      ..name = name
      ..email = email
      ..serverUrl = serverUrl;
    await _save();
  }

  Future<void> clearCookieRestore() async {
    if (!needsCookieRestore) {
      return;
    }
    needsCookieRestore = false;
    await _save();
  }

  /// Turn the lock of the active account on or off.
  Future<void> setActiveLocked(bool locked) async {
    active.locked = locked;
    await _save();
  }

  /// Remember if Photos or albums are grouped by date; null leaves one as it is.
  Future<void> setActiveGroups({bool? photos, bool? albums}) async {
    active
      ..groupPhotos = photos ?? active.groupPhotos
      ..groupAlbums = albums ?? active.groupAlbums;
    await _save();
  }

  /// Read and clear [skipLockOnce].
  Future<bool> consumeSkipLock() async {
    if (!skipLockOnce) {
      return false;
    }
    skipLockOnce = false;
    await _save();
    return true;
  }

  /// Switch to a saved account and restart the app on it.
  Future<void> switchTo(String id, {bool unlocked = false}) async {
    if (id == activeId || !accounts.any((a) => a.id == id)) {
      return;
    }
    _removeEmptyAccounts();
    activeId = id;
    needsCookieRestore = true;
    skipLockOnce = unlocked;
    await _save();
    await restartApp();
  }

  /// Make a new empty account and restart on its login screen.
  Future<void> addAccount() async {
    _removeEmptyAccounts();
    final id = 'a${DateTime.now().millisecondsSinceEpoch}';
    accounts.add(ForkAccount(id: id, dbName: 'immich_$id'));
    activeId = id;
    needsCookieRestore = true;
    await _save();
    await restartApp();
  }

  /// After signing out: forget this account and go to another saved one.
  /// Returns false when there is no other account (stay on the login screen).
  Future<bool> afterSignOut() async {
    final current = active;
    final next = others.firstOrNull;
    if (next == null) {
      current
        ..userId = null
        ..name = null
        ..email = null
        ..serverUrl = null;
      await _save();
      return false;
    }
    accounts.remove(current);
    (await avatarFile(current.id)).delete().ignore();
    activeId = next.id;
    needsCookieRestore = true;
    await _save();
    await _deleteDatabase(current.dbName);
    await restartApp();
    return true;
  }

  /// Drop accounts that were added but never logged in (not the active one).
  void _removeEmptyAccounts() {
    final empty = accounts.where((a) => !a.isLoggedIn && a.id != activeId && a.dbName != _defaultDbName).toList();
    for (final a in empty) {
      accounts.remove(a);
      _deleteDatabase(a.dbName).ignore();
    }
    // An empty active account is left behind when switching away from it.
    if (!active.isLoggedIn && active.dbName != _defaultDbName && accounts.length > 1) {
      final a = active;
      accounts.remove(a);
      activeId = accounts.first.id;
      _deleteDatabase(a.dbName).ignore();
    }
  }

  Future<void> _deleteDatabase(String dbName) async {
    if (dbName == _defaultDbName || dbName == activeDbName) {
      return;
    }
    try {
      final dir = await getApplicationDocumentsDirectory();
      for (final suffix in const ['.sqlite', '.sqlite-wal', '.sqlite-shm']) {
        final f = File(p.join(dir.path, '$dbName$suffix'));
        if (await f.exists()) {
          await f.delete();
        }
      }
    } catch (error, stack) {
      _log.warning('Could not delete the database of a removed account', error, stack);
    }
  }

  /// Saved copy of an account's profile picture.
  Future<File> avatarFile(String accountId) async {
    final dir = await getApplicationDocumentsDirectory();
    return File(p.join(dir.path, 'fork_avatar_$accountId.img'));
  }

  static Future<void> restartApp() => _channel.invokeMethod<void>('restart');

  static Future<void> setRecentsHidden(bool hidden) =>
      _channel.invokeMethod<void>('setRecentsHidden', hidden).catchError((Object _) {});
}
