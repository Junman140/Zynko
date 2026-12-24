// The hub engine, reached through its C interface (zynko-hub-ffi).
//
// Everything crosses as JSON, plus small RGBA pictures for the monitors.
// Memory for strings going in comes from the engine's own allocator, so
// the app needs nothing beyond dart:ffi.

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

typedef _AllocC = Pointer<Uint8> Function(IntPtr);
typedef _Alloc = Pointer<Uint8> Function(int);
typedef _FreeC = Void Function(Pointer<Uint8>, IntPtr);
typedef _Free = void Function(Pointer<Uint8>, int);
typedef _FreeStrC = Void Function(Pointer<Uint8>);
typedef _FreeStr = void Function(Pointer<Uint8>);
typedef _StartC = Pointer<Void> Function(Pointer<Uint8>, IntPtr);
typedef _Start = Pointer<Void> Function(Pointer<Uint8>, int);
typedef _NoArgStrC = Pointer<Uint8> Function();
typedef _HStrC = Pointer<Uint8> Function(Pointer<Void>);
typedef _HVoidC = Void Function(Pointer<Void>);
typedef _HVoid = void Function(Pointer<Void>);
typedef _CmdC = Int32 Function(Pointer<Void>, Pointer<Uint8>, IntPtr);
typedef _Cmd = int Function(Pointer<Void>, Pointer<Uint8>, int);
typedef _PicC = Uint64 Function(
    Pointer<Void>, Int64, Pointer<Uint8>, IntPtr, Pointer<Uint32>, Pointer<Uint32>);
typedef _Pic = int Function(
    Pointer<Void>, int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Uint32>);

/// Size of the pictures the engine keeps for each monitor.
const thumbWidth = 384;
const thumbHeight = 216;

/// One picture from the engine, RGBA.
class Picture {
  Picture(this.width, this.height, this.rgba, this.serial);
  final int width;
  final int height;
  final Uint8List rgba;
  final int serial;
}

class HubEngine {
  HubEngine._(this._lib, this._handle) {
    _alloc = _lib.lookupFunction<_AllocC, _Alloc>('zynko_alloc');
    _free = _lib.lookupFunction<_FreeC, _Free>('zynko_free');
    _freeStr = _lib.lookupFunction<_FreeStrC, _FreeStr>('zynko_free_string');
    _stop = _lib.lookupFunction<_HVoidC, _HVoid>('zynko_hub_stop');
    _cmd = _lib.lookupFunction<_CmdC, _Cmd>('zynko_hub_command');
    _state = _lib.lookupFunction<_HStrC, _HStrC>('zynko_hub_state');
    _event = _lib.lookupFunction<_HStrC, _HStrC>('zynko_hub_next_event');
    _lastError = _lib.lookupFunction<_HStrC, _HStrC>('zynko_hub_last_error');
    _pic = _lib.lookupFunction<_PicC, _Pic>('zynko_hub_picture');
    _picBuf = _alloc(_picCap);
    _picW = _alloc(4).cast<Uint32>();
    _picH = _alloc(4).cast<Uint32>();
  }

  final DynamicLibrary _lib;
  Pointer<Void> _handle;
  late final _Alloc _alloc;
  late final _Free _free;
  late final _FreeStr _freeStr;
  late final _HVoid _stop;
  late final _Cmd _cmd;
  late final Pointer<Uint8> Function(Pointer<Void>) _state;
  late final Pointer<Uint8> Function(Pointer<Void>) _event;
  late final Pointer<Uint8> Function(Pointer<Void>) _lastError;
  late final _Pic _pic;
  static const _picCap = thumbWidth * thumbHeight * 4;
  late final Pointer<Uint8> _picBuf;
  late final Pointer<Uint32> _picW;
  late final Pointer<Uint32> _picH;

  /// Where the engine library may be: next to the app, or in the repo's
  /// Rust build folder while developing. ZYNKO_HUB_LIB overrides both.
  static List<String> _candidates() {
    final name = Platform.isWindows
        ? 'zynko_hub_ffi.dll'
        : Platform.isMacOS
            ? 'libzynko_hub_ffi.dylib'
            : 'libzynko_hub_ffi.so';
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final sep = Platform.pathSeparator;
    final list = <String>[];
    final env = Platform.environment['ZYNKO_HUB_LIB'];
    if (env != null && env.isNotEmpty) list.add(env);
    list.add('$exeDir$sep$name');
    list.add('$exeDir${sep}lib$sep$name');
    // Walk up from the app to find core/target/release in the repo.
    var dir = Directory(exeDir);
    for (var i = 0; i < 8; i++) {
      list.add('${dir.path}${sep}core${sep}target${sep}release$sep$name');
      dir = dir.parent;
    }
    list.add(name);
    return list;
  }

  /// Start the engine. Throws [HubStartError] with a plain-words reason.
  static HubEngine start(Map<String, Object?> settings) {
    DynamicLibrary? lib;
    for (final path in _candidates()) {
      if (path.contains(Platform.pathSeparator) && !File(path).existsSync()) {
        continue;
      }
      try {
        lib = DynamicLibrary.open(path);
        break;
      } catch (_) {}
    }
    if (lib == null) {
      throw HubStartError(
          "The hub engine library wasn't found next to the app. Build it with: cargo build --release -p zynko-hub-ffi");
    }
    final alloc = lib.lookupFunction<_AllocC, _Alloc>('zynko_alloc');
    final free = lib.lookupFunction<_FreeC, _Free>('zynko_free');
    final start = lib.lookupFunction<_StartC, _Start>('zynko_hub_start');
    final bytes = utf8.encode(jsonEncode(settings));
    final buf = alloc(bytes.length);
    buf.asTypedList(bytes.length).setAll(0, bytes);
    final handle = start(buf, bytes.length);
    free(buf, bytes.length);
    if (handle == nullptr) {
      final why = lib.lookupFunction<_NoArgStrC, _NoArgStrC>('zynko_start_error')();
      final freeStr = lib.lookupFunction<_FreeStrC, _FreeStr>('zynko_free_string');
      throw HubStartError(_take(why, freeStr) ?? "The hub couldn't start.");
    }
    return HubEngine._(lib, handle);
  }

  static String? _take(Pointer<Uint8> p, _FreeStr freeStr) {
    if (p == nullptr) return null;
    var n = 0;
    while (p[n] != 0) {
      n++;
    }
    final s = utf8.decode(p.asTypedList(n), allowMalformed: true);
    freeStr(p);
    return s;
  }

  bool get running => _handle != nullptr;

  /// Send one command, such as `{"do": "cut"}`. Returns an error, or null.
  String? command(Map<String, Object?> c) {
    if (!running) return 'The hub is stopped.';
    final bytes = utf8.encode(jsonEncode(c));
    final buf = _alloc(bytes.length);
    buf.asTypedList(bytes.length).setAll(0, bytes);
    final ok = _cmd(_handle, buf, bytes.length);
    _free(buf, bytes.length);
    return ok == 1 ? null : (_take(_lastError(_handle), _freeStr) ?? 'Not understood.');
  }

  Map<String, dynamic>? state() {
    if (!running) return null;
    final s = _take(_state(_handle), _freeStr);
    return s == null ? null : jsonDecode(s) as Map<String, dynamic>;
  }

  /// Events since the last call, oldest first.
  List<Map<String, dynamic>> events() {
    final out = <Map<String, dynamic>>[];
    while (running) {
      final s = _take(_event(_handle), _freeStr);
      if (s == null) break;
      out.add(jsonDecode(s) as Map<String, dynamic>);
    }
    return out;
  }

  /// The newest picture of Program (input null) or one input, or null if
  /// there is none yet or it hasn't changed since [after].
  Picture? picture(int? input, {int after = 0}) {
    if (!running) return null;
    final serial = _pic(_handle, input ?? -1, _picBuf, _picCap, _picW, _picH);
    if (serial == 0 || serial == after) return null;
    final w = _picW.value, h = _picH.value;
    final rgba = Uint8List.fromList(_picBuf.asTypedList(w * h * 4));
    return Picture(w, h, rgba, serial);
  }

  void stop() {
    if (!running) return;
    _stop(_handle);
    _handle = nullptr;
    _free(_picBuf, _picCap);
    _free(_picW.cast(), 4);
    _free(_picH.cast(), 4);
  }
}

class HubStartError implements Exception {
  HubStartError(this.message);
  final String message;
  @override
  String toString() => message;
}
