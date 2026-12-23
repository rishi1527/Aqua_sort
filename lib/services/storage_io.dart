import 'dart:async';
import 'dart:io';

import 'storage_stub.dart';
export 'storage_stub.dart';

class IoStorageAdapter implements StorageAdapter {
  IoStorageAdapter({
    this.fileName = 'aquasort_savedata.json',
    this.baseDirectory,
  });

  final String fileName;
  final Directory? baseDirectory;
  File? _cachedFile;
  Future<void> _pendingIo = Future<void>.value();
  int _tmpSequence = 0;

  Future<T> _enqueueIo<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _pendingIo = _pendingIo.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  File _getSaveFile() {
    if (_cachedFile != null) return _cachedFile!;

    // 0. Explicit directory override (used for isolated file persistence tests)
    final explicitDir = baseDirectory;
    if (explicitDir != null) {
      if (!explicitDir.existsSync()) {
        explicitDir.createSync(recursive: true);
      }
      _cachedFile = File(
        '${explicitDir.path}${Platform.pathSeparator}$fileName',
      );
      return _cachedFile!;
    }

    // 1. Android sandboxed application storage
    try {
      if (Platform.isAndroid) {
        final baseDir = Directory.systemTemp.parent;
        final filesDir = Directory(
          '${baseDir.path}${Platform.pathSeparator}files',
        );
        if (!filesDir.existsSync()) {
          filesDir.createSync(recursive: true);
        }
        _cachedFile = File(
          '${filesDir.path}${Platform.pathSeparator}$fileName',
        );
        return _cachedFile!;
      }
    } catch (_) {
      // Fallback to desktop / unit-test current directory
    }

    // 2. Desktop & unit tests: current working directory
    try {
      final appSupportDir = Directory.current;
      _cachedFile = File(
        '${appSupportDir.path}${Platform.pathSeparator}$fileName',
      );
    } catch (_) {
      _cachedFile = File(fileName);
    }
    return _cachedFile!;
  }

  File get file => _getSaveFile();

  @override
  Future<String?> load() {
    return _enqueueIo(() async {
      try {
        final file = _getSaveFile();
        if (await file.exists()) {
          return await file.readAsString();
        }
      } catch (_) {
        // Fallback silently if disk access is restricted
      }
      return null;
    });
  }

  @override
  Future<void> save(String data) {
    return _enqueueIo(() async {
      try {
        final file = _getSaveFile();
        if (!await file.parent.exists()) {
          await file.parent.create(recursive: true);
        }
        final tmpFile = File('${file.path}.${++_tmpSequence}.tmp');
        try {
          await tmpFile.writeAsString(data, flush: true);
          await tmpFile.rename(file.path);
        } catch (_) {
          if (await tmpFile.exists()) {
            try {
              await tmpFile.delete();
            } catch (_) {}
          }
          await file.writeAsString(data, flush: true);
        }
      } catch (_) {
        // Fallback silently
      }
    });
  }
}

StorageAdapter getStorageAdapter({
  String fileName = 'aquasort_savedata.json',
}) => IoStorageAdapter(fileName: fileName);
