import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';

/// A bounded, redacted diagnostic event that can be included in support data.
final class ZynkoDiagnosticEvent {
  const ZynkoDiagnosticEvent({
    required this.timestamp,
    required this.level,
    required this.event,
    required this.correlationId,
    required this.fields,
  });

  final DateTime timestamp;
  final Level level;
  final String event;
  final String correlationId;
  final Map<String, Object?> fields;

  Map<String, Object?> toJson() => {
    'timestamp': timestamp.toUtc().toIso8601String(),
    'level': level.name,
    'event': event,
    'correlationId': correlationId,
    'fields': fields,
  };
}

/// Stores recent structured events in memory for diagnostics and support export.
class DiagnosticsService {
  DiagnosticsService({
    this.capacity = 500,
    this.maxLogBytes = 2 * 1024 * 1024,
    this.rotatedLogCount = 2,
  }) : assert(capacity > 0),
       assert(maxLogBytes > 0),
       assert(rotatedLogCount >= 0);

  final int capacity;
  final int maxLogBytes;
  final int rotatedLogCount;
  final Queue<ZynkoDiagnosticEvent> _events = Queue<ZynkoDiagnosticEvent>();
  int _correlationSequence = 0;
  File? _logFile;
  Future<void> _writeQueue = Future<void>.value();
  int _persistenceFailureCount = 0;
  String? _lastPersistenceErrorType;

  int get persistenceFailureCount => _persistenceFailureCount;
  String? get lastPersistenceErrorType => _lastPersistenceErrorType;

  /// Enables bounded JSONL logs under the app support directory. Applications
  /// call this during startup after Flutter bindings are initialized. Tests
  /// can provide a temporary directory.
  Future<void> initializePersistentLogs({Directory? supportDirectory}) async {
    try {
      final root = supportDirectory ?? await getApplicationSupportDirectory();
      final logDirectory = Directory(
        '${root.path}${Platform.pathSeparator}zynko${Platform.pathSeparator}logs',
      );
      await logDirectory.create(recursive: true);
      _logFile = File(
        '${logDirectory.path}${Platform.pathSeparator}diagnostics.jsonl',
      );
    } catch (error) {
      _persistenceFailureCount++;
      _lastPersistenceErrorType = error.runtimeType.toString();
      record(
        level: Level.WARNING,
        event: 'diagnostics.persistence_unavailable',
        fields: {'errorType': error.runtimeType.toString()},
      );
    }
  }

  /// Waits until all records queued before this call have been written.
  Future<void> flush() => _writeQueue;

  List<ZynkoDiagnosticEvent> get events =>
      List<ZynkoDiagnosticEvent>.unmodifiable(_events);

  String newCorrelationId() {
    _correlationSequence++;
    return '${DateTime.now().toUtc().microsecondsSinceEpoch}-$_correlationSequence';
  }

  ZynkoDiagnosticEvent record({
    required Level level,
    required String event,
    String? correlationId,
    Map<String, Object?> fields = const {},
    Object? error,
  }) {
    final safeFields = _redactMap(fields);
    if (error != null) safeFields['errorType'] = error.runtimeType.toString();
    final entry = ZynkoDiagnosticEvent(
      timestamp: DateTime.now().toUtc(),
      level: level,
      event: event,
      correlationId: correlationId ?? newCorrelationId(),
      fields: Map<String, Object?>.unmodifiable(safeFields),
    );
    _events.addLast(entry);
    while (_events.length > capacity) {
      _events.removeFirst();
    }
    _queuePersistentWrite(entry);
    return entry;
  }

  void _queuePersistentWrite(ZynkoDiagnosticEvent entry) {
    final file = _logFile;
    if (file == null) return;
    final line = '${jsonEncode(entry.toJson())}\n';
    final lineBytes = utf8.encode(line).length;
    _writeQueue = _writeQueue.then((_) async {
      try {
        await _rotateIfNeeded(file, lineBytes);
        await file.writeAsString(line, mode: FileMode.append, flush: true);
      } catch (error) {
        _persistenceFailureCount++;
        _lastPersistenceErrorType = error.runtimeType.toString();
      }
    });
  }

  Future<void> _rotateIfNeeded(File file, int nextLineBytes) async {
    if (!await file.exists() ||
        await file.length() + nextLineBytes <= maxLogBytes) {
      return;
    }
    if (rotatedLogCount == 0) {
      await file.delete();
      await file.create();
      return;
    }
    for (var index = rotatedLogCount; index >= 1; index--) {
      final source = File('${file.path}.$index');
      if (!await source.exists()) continue;
      if (index == rotatedLogCount) {
        await source.delete();
      } else {
        await source.rename('${file.path}.${index + 1}');
      }
    }
    await file.rename('${file.path}.1');
    await file.create();
  }

  String exportJsonLines() =>
      _events.map((entry) => jsonEncode(entry.toJson())).join('\n');

  /// Builds a versioned support bundle with recursively redacted context.
  String exportSupportBundle({
    required String product,
    required String appVersion,
    required String platform,
    int? protocolVersion,
    Map<String, Object?> deviceInfo = const {},
    Map<String, Object?> configuration = const {},
    DateTime? exportedAt,
  }) => jsonEncode({
    'schemaVersion': 1,
    'exportedAt': (exportedAt ?? DateTime.now()).toUtc().toIso8601String(),
    'product': product,
    'appVersion': appVersion,
    'platform': platform,
    if (protocolVersion != null) 'protocolVersion': protocolVersion,
    'deviceInfo': _redactMap(deviceInfo),
    'configuration': _redactMap(configuration),
    'diagnostics': [for (final event in _events) event.toJson()],
  });

  Map<String, Object?> _redactMap(Map<String, Object?> values) => {
    for (final entry in values.entries)
      entry.key: _isSensitiveKey(entry.key)
          ? '[REDACTED]'
          : _redactValue(entry.value),
  };

  Object? _redactValue(Object? value) => switch (value) {
    Map<Object?, Object?> map => _redactMap({
      for (final entry in map.entries)
        if (entry.key is String) entry.key! as String: entry.value,
    }),
    Iterable<Object?> values =>
      values.map(_redactValue).toList(growable: false),
    _ => value,
  };

  bool _isSensitiveKey(String key) => RegExp(
    r'(token|pin|fingerprint|secret|password|authorization|credential|private.?key|pairing.?code|ssid|serial.?number)',
    caseSensitive: false,
  ).hasMatch(key);
}

/// Sends redacted structured records to both the in-memory diagnostics buffer
/// and the Dart `logging` package used by host applications.
class ZynkoLogger {
  ZynkoLogger({required this.diagnostics, required String name, Logger? logger})
    : _logger = logger ?? Logger(name);

  final DiagnosticsService diagnostics;
  final Logger _logger;

  void log(
    Level level,
    String event, {
    String? correlationId,
    Map<String, Object?> fields = const {},
    Object? error,
    StackTrace? stackTrace,
  }) {
    final entry = diagnostics.record(
      level: level,
      event: event,
      correlationId: correlationId,
      fields: fields,
      error: error,
    );
    _logger.log(level, jsonEncode(entry.toJson()), null, stackTrace);
  }
}
