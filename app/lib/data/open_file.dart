import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';

/// What happened when the owner asked to open a file.
enum OpenOutcome { opened, noFile, missing, denied, noApp, failed }

class OpenResult {
  const OpenResult(this.outcome, this.message);

  final OpenOutcome outcome;

  /// Plain words for the owner.
  final String message;

  bool get ok => outcome == OpenOutcome.opened;
}

/// Opens a paper's file in whatever app the system uses for it: the default
/// viewer on Windows (through the shell), the system "open with" on Android
/// (through a FileProvider, so no other app needs storage access).
class FileOpener {
  FileOpener._();

  /// Replaced by tests, so no real program starts.
  @visibleForTesting
  static Future<OpenResult> Function(String path)? launcherForTest;

  static Future<OpenResult> open(String? path) async {
    if (path == null || path.isEmpty) {
      return const OpenResult(
        OpenOutcome.noFile,
        'There is no file on this device to open for this copy. Sample papers '
        'have none, and a file picked on a phone is only kept as text, not as a file.',
      );
    }
    final file = File(path);
    try {
      if (!file.existsSync()) {
        return OpenResult(
          OpenOutcome.missing,
          'The file is no longer at $path. It may have been moved, renamed or '
          'deleted. If you moved it, add it again from the new place.',
        );
      }
      // Reading one byte tells "not allowed" apart from "no program for it".
      final raf = file.openSync();
      raf.closeSync();
    } on FileSystemException catch (e) {
      return _denied(path, e);
    }
    try {
      return await (launcherForTest ?? _launch)(path);
    } on FileSystemException catch (e) {
      return _denied(path, e);
    } catch (e) {
      return OpenResult(OpenOutcome.failed, 'Could not open the file: $e');
    }
  }

  static OpenResult _denied(String path, FileSystemException e) {
    final code = e.osError?.errorCode;
    // 5 and 32 are Windows "access denied" and "in use"; 13 and 1 are the
    // Linux/Android permission errors; 2/3 mean the file vanished meanwhile.
    if (code == 2 || code == 3) {
      return OpenResult(OpenOutcome.missing, 'The file is no longer at $path.');
    }
    if (code == 32) {
      return const OpenResult(
        OpenOutcome.denied,
        'Another program is using this file right now. Close it there and try again.',
      );
    }
    final android = defaultTargetPlatform == TargetPlatform.android;
    return OpenResult(
      OpenOutcome.denied,
      android
          ? 'Docuveil is not allowed to read this file. In Settings, allow '
              '"All files access" for Docuveil, then try again.'
          : 'Windows did not allow reading this file. Check that you can open it '
              'in File Explorer, and that it is not in a protected folder.',
    );
  }

  static Future<OpenResult> _launch(String path) async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      final r = await OpenFilex.open(path);
      return switch (r.type) {
        ResultType.done => const OpenResult(OpenOutcome.opened, 'Opened.'),
        ResultType.noAppToOpen => const OpenResult(
          OpenOutcome.noApp,
          'No app on this phone can open this kind of file. Install a viewer (for PDFs, for example) and try again.',
        ),
        ResultType.fileNotFound => OpenResult(
          OpenOutcome.missing,
          'The file is no longer at $path.',
        ),
        ResultType.permissionDenied => const OpenResult(
          OpenOutcome.denied,
          'Docuveil is not allowed to open this file. Allow "All files access" for Docuveil in Settings and try again.',
        ),
        ResultType.error => OpenResult(
          OpenOutcome.failed,
          'Could not open the file${r.message.isEmpty ? '.' : ': ${r.message}'}',
        ),
      };
    }
    // Windows, macOS, Linux: hand the file to the system's default program.
    final ok = await launchUrl(Uri.file(path), mode: LaunchMode.externalApplication);
    return ok
        ? const OpenResult(OpenOutcome.opened, 'Opened.')
        : const OpenResult(
            OpenOutcome.noApp,
            'No program is set to open this kind of file. Choose one with right-click, Open with, in File Explorer.',
          );
  }
}
