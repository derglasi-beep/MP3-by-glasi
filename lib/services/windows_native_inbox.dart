import 'dart:async';
import 'dart:io';

/// The native launcher publishes complete requests before any Flutter
/// window exists. This inbox is local to the same installed executable.
class WindowsNativeInbox {
  final Directory directory;
  final _requests = StreamController<List<String>>();
  Timer? _timer;
  bool _reading = false;
  bool _closed = false;
  Stream<List<String>> get files => _requests.stream;

  WindowsNativeInbox(this.directory,
      {Duration pollInterval = const Duration(milliseconds: 250)}) {
    _timer = Timer.periodic(pollInterval, (_) => unawaited(_poll()));
    unawaited(_poll());
  }

  Future<void> _poll() async {
    if (_reading || _closed) return;
    _reading = true;
    try {
      final ready = await directory.list().where((entry) =>
          entry is File && entry.path.endsWith('.ready')).cast<File>().toList();
      ready.sort((a, b) => a.path.compareTo(b.path));
      for (final file in ready) {
        if (_closed) return;
        try {
          final arguments = await file.readAsLines();
          // Delete before dispatch to avoid duplicates on subsequent polls.
          await file.delete();
          if (!_closed && arguments.isNotEmpty) _requests.add(arguments);
        } on FileSystemException {
          // A transient filesystem error can be retried on the next poll.
        }
      }
    } on FileSystemException {
      // The inbox directory may be temporarily inaccessible.
    } finally {
      _reading = false;
    }
  }

  void close() {
    _closed = true;
    _timer?.cancel();
    unawaited(_requests.close());
  }
}
