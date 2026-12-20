import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'database.dart';
import 'entry.dart';
import 'entry_payload_keys.dart';
import 'group.dart';
import 'error.dart';
import 'keepass_api.dart';

/// Native FFI implementation of [KeePassApi].
///
/// All database handles live inside a dedicated worker isolate so expensive
/// open/KDF work cannot block the Flutter UI isolate.
class KeePassNativeApi implements KeePassApi {
  final StreamController<int> _progressController =
      StreamController<int>.broadcast();
  Future<SendPort>? _workerPortFuture;

  /// Replies the UI isolate is still waiting on. Failed en masse when the
  /// worker exits so no caller hangs on a port nothing will ever answer.
  final Set<Completer<Object?>> _pendingReplies = <Completer<Object?>>{};
  bool _disposed = false;

  @override
  Stream<int> get progress => _progressController.stream;

  @override
  Future<void> init() async {
    await _workerPort();
  }

  @override
  Future<int> createDatabase() async {
    _reportProgress(-1);
    try {
      return await _invoke('createDatabase') as int;
    } finally {
      _reportProgress(100);
    }
  }

  @override
  Future<int> openDatabase(
    List<int> dbBytes, {
    required String password,
  }) async {
    final tempFile = await _writeTempFile(dbBytes);
    try {
      return await _openFromWorker(
        'openFromPath',
        <String, Object?>{
          'filePath': tempFile.path,
          'password': password,
        },
      );
    } finally {
      try {
        await tempFile.parent.delete(recursive: true);
      } catch (_) {}
    }
  }

  @override
  Future<int> openDatabaseWithKeyFile(
    List<int> dbBytes, {
    required String password,
    required List<int> keyFileBytes,
  }) async {
    final tempDbFile = await _writeTempFile(dbBytes);
    final tempKeyFile = await _writeTempFile(keyFileBytes, suffix: '.key');
    try {
      return await _openFromWorker(
        'openFromPathWithKeyFile',
        <String, Object?>{
          'filePath': tempDbFile.path,
          'password': password,
          'keyFilePath': tempKeyFile.path,
        },
      );
    } finally {
      try {
        await tempDbFile.parent.delete(recursive: true);
      } catch (_) {}
      try {
        await tempKeyFile.parent.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// Not supported natively: the FFI crate only exposes hardware YubiKey
  /// slots and stored local-challenge secrets, neither of which can consume
  /// a pre-computed response. Always throws [UnsupportedError]; use
  /// [openFromPathWithYubiKey] or [openFromPathWithLocalChallenge] instead.
  @override
  Future<int> openDatabaseWithChallengeResponse(
    List<int> dbBytes, {
    required String password,
    required String challengeResponseHex,
  }) async {
    throw UnsupportedError(
      'KeePassNativeApi cannot unlock with a pre-computed challenge-response: '
      'the native core only supports hardware YubiKey slots '
      '(openFromPathWithYubiKey) and stored local-challenge secrets '
      '(openFromPathWithLocalChallenge).',
    );
  }

  @override
  Future<void> closeDatabase(int handle) async {
    await _invoke('closeDatabase', <String, Object?>{'handle': handle});
  }

  @override
  Future<List<Map<String, dynamic>>> listGroups(
    int handle,
    String groupUuid,
  ) async {
    final result = await _invoke(
      'listGroups',
      <String, Object?>{
        'handle': handle,
        'groupUuid': groupUuid,
      },
    );
    return _castListOfMaps(result);
  }

  @override
  Future<List<Map<String, dynamic>>> listEntries(
    int handle,
    String groupUuid,
  ) async {
    final result = await _invoke(
      'listEntries',
      <String, Object?>{
        'handle': handle,
        'groupUuid': groupUuid,
      },
    );
    return _castListOfMaps(result);
  }

  @override
  Future<Map<String, dynamic>> readEntryFields(
    int handle,
    String entryUuid,
  ) async {
    final result = await _invoke(
      'readEntryFields',
      <String, Object?>{
        'handle': handle,
        'entryUuid': entryUuid,
      },
    );
    return _normalizeEntryFieldsPayload(_castMap(result));
  }

  @override
  Future<String?> readEntryField(
    int handle,
    String entryUuid,
    String fieldName,
  ) async {
    final result = await _invoke(
      'readEntryField',
      <String, Object?>{
        'handle': handle,
        'entryUuid': entryUuid,
        'fieldName': fieldName,
      },
    );
    return result as String?;
  }

  @override
  Future<String> createEntry(int handle, String groupUuid) async {
    final result = await _invoke(
      'createEntry',
      <String, Object?>{
        'handle': handle,
        'groupUuid': groupUuid,
      },
    );
    return result as String;
  }

  @override
  Future<void> setEntryField(
    int handle,
    String entryUuid,
    String field,
    String value, {
    bool isProtected = false,
  }) async {
    await _invoke(
      'setEntryField',
      <String, Object?>{
        'handle': handle,
        'entryUuid': entryUuid,
        'field': field,
        'value': value,
        'isProtected': isProtected,
      },
    );
  }

  @override
  Future<void> deleteEntry(int handle, String entryUuid) async {
    await _invoke(
      'deleteEntry',
      <String, Object?>{
        'handle': handle,
        'entryUuid': entryUuid,
      },
    );
  }

  @override
  Future<void> moveEntry(
    int handle,
    String entryUuid,
    String targetGroupUuid,
  ) async {
    await _invoke(
      'moveEntry',
      <String, Object?>{
        'handle': handle,
        'entryUuid': entryUuid,
        'targetGroupUuid': targetGroupUuid,
      },
    );
  }

  @override
  Future<String> createGroup(int handle, String parentUuid, String name) async {
    final result = await _invoke(
      'createGroup',
      <String, Object?>{
        'handle': handle,
        'parentUuid': parentUuid,
        'name': name,
      },
    );
    return result as String;
  }

  @override
  Future<void> renameGroup(int handle, String groupUuid, String name) async {
    await _invoke(
      'renameGroup',
      <String, Object?>{
        'handle': handle,
        'groupUuid': groupUuid,
        'name': name,
      },
    );
  }

  @override
  Future<void> deleteGroup(int handle, String groupUuid) async {
    await _invoke(
      'deleteGroup',
      <String, Object?>{
        'handle': handle,
        'groupUuid': groupUuid,
      },
    );
  }

  @override
  Future<void> moveGroup(
    int handle,
    String groupUuid,
    String targetParentUuid,
  ) async {
    await _invoke(
      'moveGroup',
      <String, Object?>{
        'handle': handle,
        'groupUuid': groupUuid,
        'targetParentUuid': targetParentUuid,
      },
    );
  }

  @override
  Future<void> deleteEntryPermanently(int handle, String entryUuid) async {
    await _invoke('deleteEntryPermanently', <String, Object?>{
      'handle': handle,
      'entryUuid': entryUuid,
    });
  }

  @override
  Future<void> deleteGroupPermanently(int handle, String groupUuid) async {
    await _invoke('deleteGroupPermanently', <String, Object?>{
      'handle': handle,
      'groupUuid': groupUuid,
    });
  }

  @override
  Future<Map<String, dynamic>> recycleBinInfo(int handle) async {
    final result = await _invoke(
      'recycleBinInfo',
      <String, Object?>{'handle': handle},
    );
    return _castMap(result);
  }

  @override
  Future<void> emptyRecycleBin(int handle) async {
    await _invoke('emptyRecycleBin', <String, Object?>{'handle': handle});
  }

  @override
  Future<void> restoreEntry(int handle, String entryUuid) async {
    await _invoke('restoreEntry', <String, Object?>{
      'handle': handle,
      'entryUuid': entryUuid,
    });
  }

  @override
  Future<void> restoreGroup(int handle, String groupUuid) async {
    await _invoke('restoreGroup', <String, Object?>{
      'handle': handle,
      'groupUuid': groupUuid,
    });
  }

  @override
  Future<void> applyEntryChanges(
    int handle,
    String entryUuid,
    List<Map<String, Object?>> changes,
  ) async {
    await _invoke('applyEntryChanges', <String, Object?>{
      'handle': handle,
      'entryUuid': entryUuid,
      'changes': changes,
    });
  }

  @override
  Future<List<Map<String, dynamic>>> entryHistory(
    int handle,
    String entryUuid,
  ) async {
    final result = await _invoke('entryHistory', <String, Object?>{
      'handle': handle,
      'entryUuid': entryUuid,
    });
    return _castListOfMaps(result);
  }

  @override
  Future<void> restoreEntryVersion(
    int handle,
    String entryUuid,
    int index,
  ) async {
    await _invoke('restoreEntryVersion', <String, Object?>{
      'handle': handle,
      'entryUuid': entryUuid,
      'index': index,
    });
  }

  @override
  Future<Uint8List?> readAttachment(
    int handle,
    String entryUuid,
    String name,
  ) async {
    final result = await _invoke('readAttachment', <String, Object?>{
      'handle': handle,
      'entryUuid': entryUuid,
      'name': name,
    });
    return result as Uint8List?;
  }

  @override
  Future<void> setAttachment(
    int handle,
    String entryUuid,
    String name,
    List<int> bytes,
  ) async {
    await _invoke('setAttachment', <String, Object?>{
      'handle': handle,
      'entryUuid': entryUuid,
      'name': name,
      'bytes': Uint8List.fromList(bytes),
    });
  }

  @override
  Future<void> removeAttachment(
    int handle,
    String entryUuid,
    String name,
  ) async {
    await _invoke('removeAttachment', <String, Object?>{
      'handle': handle,
      'entryUuid': entryUuid,
      'name': name,
    });
  }

  @override
  Future<List<int>> saveDatabase(
    int handle, {
    required String password,
    List<int>? keyFileBytes,
    String? yubiKeySlot,
    int yubiKeySerial = 0,
    String? localChallengeHex,
  }) async {
    final result = await _invoke(
      'saveDatabase',
      <String, Object?>{
        'handle': handle,
        'password': password,
        if (keyFileBytes != null) 'keyFileBytes': keyFileBytes,
        if (yubiKeySlot != null) 'yubiKeySlot': yubiKeySlot,
        'yubiKeySerial': yubiKeySerial,
        if (localChallengeHex != null) 'localChallengeHex': localChallengeHex,
      },
    );
    return _castBytes(result);
  }

  @override
  Future<String> kdbxVersion(int handle) async {
    final result = await _invoke(
      'kdbxVersion',
      <String, Object?>{'handle': handle},
    );
    return result! as String;
  }

  @override
  Future<void> upgradeToKdbx4(int handle) async {
    await _invoke('upgradeToKdbx4', <String, Object?>{'handle': handle});
  }

  @override
  Future<Map<String, dynamic>?> getTotpCode(int handle, String entryUuid) {
    return _invoke(
      'getTotpCode',
      <String, Object?>{
        'handle': handle,
        'entryUuid': entryUuid,
      },
    ).then(
      (result) =>
          result == null ? null : Map<String, dynamic>.from((result as Map)),
    );
  }

  @override
  Future<Map<String, dynamic>> mergeDatabases(int handleA, int handleB) async {
    final result = await _invoke(
      'mergeDatabases',
      <String, Object?>{
        'handleA': handleA,
        'handleB': handleB,
      },
    );
    return _castMap(result);
  }

  Future<int> openFromPath(
    String filePath, {
    required String password,
  }) async {
    return _openFromWorker(
      'openFromPath',
      <String, Object?>{
        'filePath': filePath,
        'password': password,
      },
    );
  }

  Future<int> openFromPathWithKeyFile(
    String filePath, {
    required String password,
    required String keyFilePath,
  }) async {
    return _openFromWorker(
      'openFromPathWithKeyFile',
      <String, Object?>{
        'filePath': filePath,
        'password': password,
        'keyFilePath': keyFilePath,
      },
    );
  }

  Future<int> openFromPathWithKeyFileAndYubiKey(
    String filePath, {
    required String password,
    required String keyFilePath,
    required String slot,
    int serial = 0,
  }) async {
    return _openFromWorker(
      'openFromPathWithKeyFileAndYubiKey',
      <String, Object?>{
        'filePath': filePath,
        'password': password,
        'keyFilePath': keyFilePath,
        'slot': slot,
        'serial': serial,
      },
    );
  }

  Future<int> openFromPathWithKeyFileAndLocalChallenge(
    String filePath, {
    required String password,
    required String keyFilePath,
    required String hexSecret,
  }) async {
    return _openFromWorker(
      'openFromPathWithKeyFileAndLocalChallenge',
      <String, Object?>{
        'filePath': filePath,
        'password': password,
        'keyFilePath': keyFilePath,
        'hexSecret': hexSecret,
      },
    );
  }

  Future<int> openFromPathWithLocalChallenge(
    String filePath, {
    required String password,
    required String hexSecret,
  }) async {
    return _openFromWorker(
      'openFromPathWithLocalChallenge',
      <String, Object?>{
        'filePath': filePath,
        'password': password,
        'hexSecret': hexSecret,
      },
    );
  }

  Future<int> openFromPathWithYubiKey(
    String filePath, {
    required String password,
    required String slot,
    int serial = 0,
  }) async {
    return _openFromWorker(
      'openFromPathWithYubiKey',
      <String, Object?>{
        'filePath': filePath,
        'password': password,
        'slot': slot,
        'serial': serial,
      },
    );
  }

  Future<List<Map<String, dynamic>>> listYubiKeys() async {
    final result = await _invoke('listYubiKeys');
    return _castListOfMaps(result);
  }

  /// Shuts the worker isolate down. The instance is unusable afterwards:
  /// every further call throws [StateError]. Create a new [KeePassNativeApi]
  /// to continue.
  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    final workerPortFuture = _workerPortFuture;
    _workerPortFuture = null;
    if (workerPortFuture != null) {
      try {
        await _send(await workerPortFuture, 'shutdown');
      } catch (_) {
        // The worker is gone (or never came up), which is all we wanted.
      }
    }
    await _progressController.close();
  }

  void _reportProgress(int value) {
    if (!_progressController.isClosed) {
      _progressController.add(value);
    }
  }

  Future<File> _writeTempFile(
    List<int> bytes, {
    String suffix = '.kdbx',
  }) async {
    final tempDir = Directory.systemTemp.createTempSync('manykee_');
    final tempFile = File('${tempDir.path}/data$suffix');
    await tempFile.writeAsBytes(bytes, flush: true);
    return tempFile;
  }

  Future<int> _openFromWorker(
    String method,
    Map<String, Object?> args,
  ) async {
    _reportProgress(-1);
    try {
      final result = await _invoke(method, args);
      return result as int;
    } finally {
      _reportProgress(100);
    }
  }

  Future<dynamic> _invoke(
    String method, [
    Map<String, Object?> args = const <String, Object?>{},
  ]) async {
    if (_disposed) {
      throw StateError(
        'KeePassNativeApi.$method called after dispose(); '
        'create a new KeePassNativeApi instead.',
      );
    }
    return _send(await _workerPort(), method, args);
  }

  /// Sends one request to [workerPort] and waits for its reply. The reply
  /// is tracked in [_pendingReplies] so a worker exit can fail it instead
  /// of leaving the caller awaiting forever.
  Future<dynamic> _send(
    SendPort workerPort,
    String method, [
    Map<String, Object?> args = const <String, Object?>{},
  ]) async {
    final replyPort = ReceivePort();
    final reply = Completer<Object?>();
    _pendingReplies.add(reply);
    replyPort.first.then(
      (message) {
        if (!reply.isCompleted) reply.complete(message);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!reply.isCompleted) reply.completeError(error, stackTrace);
      },
    );

    try {
      workerPort.send(<String, Object?>{
        'method': method,
        'args': args,
        'replyPort': replyPort.sendPort,
      });
      final response = Map<String, Object?>.from(await reply.future as Map);
      final ok = response['ok'] == true;
      if (!ok) {
        throw KeePassError.fromCode(
          'NATIVE_WORKER',
          response['error'] as String? ?? 'Unknown native worker error',
        );
      }
      return response['result'];
    } finally {
      _pendingReplies.remove(reply);
      replyPort.close();
    }
  }

  Future<SendPort> _workerPort() {
    final existing = _workerPortFuture;
    if (existing != null) {
      return existing;
    }

    late final Future<SendPort> spawned;
    spawned = _spawnWorker(
      onExit: (error) {
        // Only forget the worker that actually exited: dispose() or a
        // respawn may already have replaced it.
        if (identical(_workerPortFuture, spawned)) {
          _workerPortFuture = null;
        }
        _failPendingReplies(error);
      },
    );
    _workerPortFuture = spawned;
    return spawned;
  }

  void _failPendingReplies(Object error) {
    final pending = List<Completer<Object?>>.of(_pendingReplies);
    _pendingReplies.clear();
    for (final reply in pending) {
      if (!reply.isCompleted) {
        reply.completeError(error);
      }
    }
  }

  /// Spawns the worker and resolves to its command port. [onExit] runs once
  /// when the isolate terminates for any reason (shutdown, uncaught error,
  /// crash) with the error pending callers should receive.
  Future<SendPort> _spawnWorker({
    required void Function(KeePassError error) onExit,
  }) async {
    final readyPort = ReceivePort();
    final exitPort = ReceivePort();
    final errorPort = ReceivePort();
    void closePorts() {
      readyPort.close();
      exitPort.close();
      errorPort.close();
    }

    try {
      await Isolate.spawn<SendPort>(
        _nativeWorkerMain,
        readyPort.sendPort,
        onExit: exitPort.sendPort,
        onError: errorPort.sendPort,
        debugName: 'KeePassNativeApi worker',
      );
    } catch (error) {
      closePorts();
      // Forget this worker so the next call retries the spawn instead of
      // re-awaiting the same failed future.
      onExit(KeePassError.fromCode(
        'NATIVE_WORKER',
        'Failed to spawn native worker isolate: $error',
      ));
      rethrow;
    }

    final ready = Completer<SendPort>();
    Object? uncaughtError;
    // Uncaught errors arrive as a two-element [error, stackTrace] list of
    // strings, shortly before the exit notification.
    errorPort.listen((message) {
      if (message is List && message.isNotEmpty) {
        uncaughtError = message.first;
      }
    });
    readyPort.listen((message) {
      if (message is SendPort && !ready.isCompleted) {
        ready.complete(message);
      }
    });
    exitPort.listen((_) {
      closePorts();
      final error = KeePassError.fromCode(
        'NATIVE_WORKER',
        uncaughtError == null
            ? 'Native worker isolate exited before replying'
            : 'Native worker isolate exited with uncaught error: '
                '$uncaughtError',
      );
      if (!ready.isCompleted) {
        ready.completeError(error);
      }
      onExit(error);
    });
    return ready.future;
  }
}

Future<void> _nativeWorkerMain(SendPort readyPort) async {
  final receivePort = ReceivePort();
  readyPort.send(receivePort.sendPort);

  final databases = <int, Database>{};
  var nextHandle = 1;

  try {
    await for (final rawMessage in receivePort) {
      // A message without a reply port cannot be answered, so it is dropped
      // rather than allowed to take the worker (and every other caller's
      // pending reply) down with it.
      if (rawMessage is! Map) {
        continue;
      }
      final replyPort = rawMessage['replyPort'];
      if (replyPort is! SendPort) {
        continue;
      }

      var shutdownRequested = false;
      try {
        final message = Map<String, Object?>.from(rawMessage);
        final method = message['method'];
        if (method is! String) {
          throw ArgumentError.value(
            method,
            'method',
            'Native worker request is missing a method name',
          );
        }
        final args = Map<String, Object?>.from(
          (message['args'] as Map?) ?? const <String, Object?>{},
        );

        final result = switch (method) {
          'createDatabase' => _workerCreateDatabase(databases, nextHandle++),
          'openFromPath' => _workerOpenFromPath(databases, nextHandle++, args),
          'openFromPathWithKeyFile' =>
            _workerOpenFromPathWithKeyFile(databases, nextHandle++, args),
          'openFromPathWithKeyFileAndYubiKey' =>
            _workerOpenFromPathWithKeyFileAndYubiKey(
                databases, nextHandle++, args),
          'openFromPathWithKeyFileAndLocalChallenge' =>
            _workerOpenFromPathWithKeyFileAndLocalChallenge(
                databases, nextHandle++, args),
          'openFromPathWithLocalChallenge' =>
            _workerOpenFromPathWithLocalChallenge(
                databases, nextHandle++, args),
          'openFromPathWithYubiKey' =>
            _workerOpenFromPathWithYubiKey(databases, nextHandle++, args),
          'closeDatabase' => _workerCloseDatabase(databases, args),
          'listGroups' => _workerListGroups(databases, args),
          'listEntries' => _workerListEntries(databases, args),
          'readEntryFields' => _workerReadEntryFields(databases, args),
          'readEntryField' => _workerReadEntryField(databases, args),
          'getTotpCode' => _workerGetTotpCode(databases, args),
          'createEntry' => _workerCreateEntry(databases, args),
          'setEntryField' => _workerSetEntryField(databases, args),
          'deleteEntry' => _workerDeleteEntry(databases, args),
          'moveEntry' => _workerMoveEntry(databases, args),
          'createGroup' => _workerCreateGroup(databases, args),
          'renameGroup' => _workerRenameGroup(databases, args),
          'deleteGroup' => _workerDeleteGroup(databases, args),
          'moveGroup' => _workerMoveGroup(databases, args),
          'deleteEntryPermanently' =>
            _none(_workerEntry(databases, args).delete(permanent: true)),
          'deleteGroupPermanently' =>
            _none(_workerGroup(databases, args).delete(permanent: true)),
          'recycleBinInfo' =>
            _workerGetDatabase(databases, args['handle']! as int).recycleBin(),
          'emptyRecycleBin' => _none(
              _workerGetDatabase(databases, args['handle']! as int)
                  .emptyRecycleBin(),
            ),
          'restoreEntry' => _none(_workerEntry(databases, args).restore()),
          'restoreGroup' => _none(_workerGroup(databases, args).restore()),
          'applyEntryChanges' => _none(
              _workerEntry(databases, args).applyChanges(
                (args['changes']! as List)
                    .map((change) => Map<String, Object?>.from(change as Map))
                    .toList(),
              ),
            ),
          'entryHistory' => _workerEntry(databases, args).history(),
          'restoreEntryVersion' => _none(
              _workerEntry(databases, args)
                  .restoreVersion(args['index']! as int),
            ),
          'readAttachment' => _workerEntry(databases, args)
              .readAttachment(args['name']! as String),
          'setAttachment' => _none(
              _workerEntry(databases, args).setAttachment(
                args['name']! as String,
                args['bytes']! as Uint8List,
              ),
            ),
          'removeAttachment' => _none(
              _workerEntry(databases, args)
                  .removeAttachment(args['name']! as String),
            ),
          'saveDatabase' => _workerSaveDatabase(databases, args),
          'mergeDatabases' => _workerMergeDatabases(databases, args),
          'kdbxVersion' =>
            _workerGetDatabase(databases, args['handle']! as int).kdbxVersion,
          'upgradeToKdbx4' => _none(
              _workerGetDatabase(databases, args['handle']! as int)
                  .upgradeToKdbx4(),
            ),
          'listYubiKeys' => Database.listYubiKeys(),
          'shutdown' => null,
          _ => throw StateError('Unknown native worker method: $method'),
        };

        replyPort.send(<String, Object?>{'ok': true, 'result': result});
        shutdownRequested = method == 'shutdown';
      } on KeePassError catch (error) {
        replyPort.send(<String, Object?>{'ok': false, 'error': error.message});
      } catch (error) {
        replyPort
            .send(<String, Object?>{'ok': false, 'error': error.toString()});
      }

      if (shutdownRequested) {
        receivePort.close();
        break;
      }
    }
  } finally {
    for (final database in databases.values) {
      database.close();
    }
  }
}

int _workerCreateDatabase(Map<int, Database> databases, int handle) {
  databases[handle] = Database.create();
  return handle;
}

int _workerOpenFromPath(
  Map<int, Database> databases,
  int handle,
  Map<String, Object?> args,
) {
  final database = Database.open(
    args['filePath']! as String,
    password: args['password']! as String,
  );
  databases[handle] = database;
  return handle;
}

int _workerOpenFromPathWithKeyFile(
  Map<int, Database> databases,
  int handle,
  Map<String, Object?> args,
) {
  final database = Database.openWithKeyFile(
    args['filePath']! as String,
    password: args['password']! as String,
    keyFilePath: args['keyFilePath']! as String,
  );
  databases[handle] = database;
  return handle;
}

int _workerOpenFromPathWithKeyFileAndYubiKey(
  Map<int, Database> databases,
  int handle,
  Map<String, Object?> args,
) {
  final database = Database.openWithKeyFileAndYubiKey(
    args['filePath']! as String,
    password: args['password']! as String,
    keyFilePath: args['keyFilePath']! as String,
    slot: args['slot']! as String,
    serial: args['serial'] as int? ?? 0,
  );
  databases[handle] = database;
  return handle;
}

int _workerOpenFromPathWithKeyFileAndLocalChallenge(
  Map<int, Database> databases,
  int handle,
  Map<String, Object?> args,
) {
  final database = Database.openWithKeyFileAndLocalChallenge(
    args['filePath']! as String,
    password: args['password']! as String,
    keyFilePath: args['keyFilePath']! as String,
    hexSecret: args['hexSecret']! as String,
  );
  databases[handle] = database;
  return handle;
}

int _workerOpenFromPathWithLocalChallenge(
  Map<int, Database> databases,
  int handle,
  Map<String, Object?> args,
) {
  final database = Database.openWithLocalChallenge(
    args['filePath']! as String,
    password: args['password']! as String,
    hexSecret: args['hexSecret']! as String,
  );
  databases[handle] = database;
  return handle;
}

int _workerOpenFromPathWithYubiKey(
  Map<int, Database> databases,
  int handle,
  Map<String, Object?> args,
) {
  final database = Database.openWithYubiKey(
    args['filePath']! as String,
    password: args['password']! as String,
    slot: args['slot']! as String,
    serial: args['serial'] as int? ?? 0,
  );
  databases[handle] = database;
  return handle;
}

Object? _workerCloseDatabase(
  Map<int, Database> databases,
  Map<String, Object?> args,
) {
  final handle = args['handle']! as int;
  final database = databases.remove(handle);
  if (database == null) {
    throw StateError('Invalid database handle: $handle');
  }
  database.close();
  return null;
}

List<Map<String, dynamic>> _workerListGroups(
  Map<int, Database> databases,
  Map<String, Object?> args,
) {
  final database = _workerGetDatabase(databases, args['handle']! as int);
  final groupUuid = args['groupUuid']! as String;
  final children = groupUuid.isEmpty
      ? database.rootGroup.groups
      : Group(database, groupUuid).groups;
  return children
      .map(
        (group) => <String, dynamic>{
          'uuid': group.uuid,
          'name': group.name,
        },
      )
      .toList();
}

List<Map<String, dynamic>> _workerListEntries(
  Map<int, Database> databases,
  Map<String, Object?> args,
) {
  final database = _workerGetDatabase(databases, args['handle']! as int);
  final groupUuid = args['groupUuid']! as String;
  final entries = groupUuid.isEmpty
      ? database.rootGroup.entries
      : Group(database, groupUuid).entries;
  return entries.map((entry) => entry.readInfo()).toList();
}

Map<String, dynamic> _workerReadEntryFields(
  Map<int, Database> databases,
  Map<String, Object?> args,
) {
  final database = _workerGetDatabase(databases, args['handle']! as int);
  final entry = Entry(database, args['entryUuid']! as String);
  return entry.readFields();
}

String? _workerReadEntryField(
  Map<int, Database> databases,
  Map<String, Object?> args,
) {
  final database = _workerGetDatabase(databases, args['handle']! as int);
  final entry = Entry(database, args['entryUuid']! as String);
  return entry.getField(args['fieldName']! as String);
}

Map<String, dynamic>? _workerGetTotpCode(
  Map<int, Database> databases,
  Map<String, Object?> args,
) {
  final database = _workerGetDatabase(databases, args['handle']! as int);
  final entry = Entry(database, args['entryUuid']! as String);
  return entry.getTotpCode();
}

String _workerCreateEntry(
  Map<int, Database> databases,
  Map<String, Object?> args,
) {
  final database = _workerGetDatabase(databases, args['handle']! as int);
  final groupUuid = args['groupUuid']! as String;
  if (groupUuid.isEmpty) {
    return database.rootGroup.createEntry().uuid;
  }
  return Group(database, groupUuid).createEntry().uuid;
}

Object? _workerSetEntryField(
  Map<int, Database> databases,
  Map<String, Object?> args,
) {
  final database = _workerGetDatabase(databases, args['handle']! as int);
  final entry = Entry(database, args['entryUuid']! as String);
  entry.setField(
    args['field']! as String,
    args['value']! as String,
    protected: args['isProtected'] == true,
  );
  return null;
}

Object? _workerDeleteEntry(
  Map<int, Database> databases,
  Map<String, Object?> args,
) {
  final database = _workerGetDatabase(databases, args['handle']! as int);
  final entry = Entry(database, args['entryUuid']! as String);
  entry.delete();
  return null;
}

Object? _workerMoveEntry(
  Map<int, Database> databases,
  Map<String, Object?> args,
) {
  final database = _workerGetDatabase(databases, args['handle']! as int);
  final entry = Entry(database, args['entryUuid']! as String);
  entry.move(args['targetGroupUuid']! as String);
  return null;
}

String _workerCreateGroup(
  Map<int, Database> databases,
  Map<String, Object?> args,
) {
  final database = _workerGetDatabase(databases, args['handle']! as int);
  final parentUuid = args['parentUuid']! as String;
  if (parentUuid.isEmpty) {
    return database.rootGroup.createGroup(args['name']! as String).uuid;
  }
  return Group(database, parentUuid).createGroup(args['name']! as String).uuid;
}

Object? _workerRenameGroup(
  Map<int, Database> databases,
  Map<String, Object?> args,
) {
  final database = _workerGetDatabase(databases, args['handle']! as int);
  final group = Group(database, args['groupUuid']! as String);
  group.name = args['name']! as String;
  return null;
}

Object? _workerDeleteGroup(
  Map<int, Database> databases,
  Map<String, Object?> args,
) {
  final database = _workerGetDatabase(databases, args['handle']! as int);
  final group = Group(database, args['groupUuid']! as String);
  group.delete();
  return null;
}

Object? _workerMoveGroup(
  Map<int, Database> databases,
  Map<String, Object?> args,
) {
  final database = _workerGetDatabase(databases, args['handle']! as int);
  final group = Group(database, args['groupUuid']! as String);
  group.move(args['targetParentUuid']! as String);
  return null;
}

List<int> _workerSaveDatabase(
  Map<int, Database> databases,
  Map<String, Object?> args,
) {
  final database = _workerGetDatabase(databases, args['handle']! as int);
  final keyFileBytes = (args['keyFileBytes'] as List<dynamic>?)
      ?.map((value) => value as int)
      .toList();
  return database.saveBytes(
    password: args['password']! as String,
    keyFileBytes: keyFileBytes,
    yubiKeySlot: args['yubiKeySlot'] as String?,
    yubiKeySerial: args['yubiKeySerial'] as int? ?? 0,
    localChallengeHex: args['localChallengeHex'] as String?,
  );
}

Map<String, dynamic> _workerMergeDatabases(
  Map<int, Database> databases,
  Map<String, Object?> args,
) {
  final databaseA = _workerGetDatabase(databases, args['handleA']! as int);
  final databaseB = _workerGetDatabase(databases, args['handleB']! as int);
  return databaseA.merge(databaseB).toJson();
}

/// A null result for calls made for their effect.
Object? _none(void _) => null;

Group _workerGroup(Map<int, Database> databases, Map<String, Object?> args) {
  final database = _workerGetDatabase(databases, args['handle']! as int);
  return Group(database, args['groupUuid']! as String);
}

Entry _workerEntry(Map<int, Database> databases, Map<String, Object?> args) {
  final database = _workerGetDatabase(databases, args['handle']! as int);
  return Entry(database, args['entryUuid']! as String);
}

Database _workerGetDatabase(Map<int, Database> databases, int handle) {
  final database = databases[handle];
  if (database == null) {
    throw StateError('Invalid database handle: $handle');
  }
  return database;
}

List<Map<String, dynamic>> _castListOfMaps(dynamic value) {
  final list = (value as List).cast<Map>();
  return list
      .map((item) => Map<String, dynamic>.from(item.cast<String, dynamic>()))
      .toList();
}

Map<String, dynamic> _castMap(dynamic value) {
  return Map<String, dynamic>.from((value as Map).cast<String, dynamic>());
}

Map<String, dynamic> _normalizeEntryFieldsPayload(
    Map<String, dynamic> payload) {
  final fields = (payload['fields'] as Map?)?.cast<String, dynamic>();
  if (fields == null) {
    return payload;
  }

  return <String, dynamic>{
    for (final MapEntry(:key, :value) in fields.entries)
      if (!EntryPayloadKeys.isMetadata(key)) key: value,
    EntryPayloadKeys.customData: _safeCustomData(payload['custom_data']),
    EntryPayloadKeys.protected:
        (payload['protected'] as Map?)?.cast<String, dynamic>() ??
            <String, dynamic>{},
    EntryPayloadKeys.tags: _normalizeTags(payload['tags']),
    EntryPayloadKeys.expires: payload['expires'] as String?,
    EntryPayloadKeys.attachments:
        ((payload['attachments'] as List?) ?? const <dynamic>[])
            .map((item) => Map<String, dynamic>.from(item as Map))
            .toList(growable: false),
  };
}

Map<String, dynamic> _safeCustomData(dynamic raw) {
  final customData = Map<String, dynamic>.from(
    (raw as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{},
  );
  customData.remove('otp');
  return customData;
}

List<String> _normalizeTags(dynamic raw) {
  final values = raw is List ? raw : <dynamic>[if (raw != null) raw];
  return values
      .expand((value) => value.toString().split(RegExp(r'[,;]')))
      .map((tag) => tag.trim())
      .where((tag) => tag.isNotEmpty)
      .toList(growable: false);
}

List<int> _castBytes(dynamic value) {
  return (value as List<dynamic>).map((item) => item as int).toList();
}
