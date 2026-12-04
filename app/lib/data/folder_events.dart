import 'dart:io';

import 'package:path/path.dart' as p;

/// One watch per folder, shared by everything that listens to it (the
/// watcher, automatic checks, the decoy guard). Watching the same folder
/// twice gets the same handle from the system on Android (inotify), which
/// the Dart runtime does not expect; sharing also avoids double events.
/// A folder's watch stays open once started, so listeners can come and go.
class FolderEvents {
  FolderEvents._();

  static final Map<String, Stream<FileSystemEvent>> _streams = {};

  static Stream<FileSystemEvent> of(Directory dir, {bool recursive = false}) {
    final key = '${p.normalize(dir.absolute.path).toLowerCase()}|$recursive';
    final known = _streams[key];
    if (known != null) return known;
    final s = dir.watch(recursive: recursive).asBroadcastStream();
    // Keeps the watch open, and forgets it if the folder goes away, so a
    // later call watches it afresh.
    s.listen(null, onDone: () => _streams.remove(key), onError: (_) => _streams.remove(key), cancelOnError: true);
    return _streams[key] = s;
  }
}
