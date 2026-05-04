/// Half-duplex Modbus RTU request / response client.
///
/// RTU has no transaction identifier — each master request is followed
/// immediately by exactly one slave response, and the slave address in
/// the response should match the request. This client serialises calls
/// (one in flight at a time) and uses a frame-aware byte accumulator
/// to detect frame boundaries via the natural CRC structure.
///
/// The slave is expected to either:
///   1. respond with `[addr, fc, data..., CRClo, CRChi]`, or
///   2. respond with `[addr, fc | 0x80, exception, CRClo, CRChi]`.
///
/// The accumulator tries to parse the buffer as a complete RTU frame
/// after every chunk; once the CRC validates and the payload is
/// "expected length"-shaped, the frame is delivered to the caller.
///
/// "Expected length" is derived from the request function code:
///   - For function codes that return a fixed-length response (e.g. 5,
///     6, 15, 16) the length is known up-front.
///   - For variable-length responses (e.g. 1/2/3/4, where the byte
///     count is the byte right after the function code), we read the
///     byte count and wait for `byteCount + 5` bytes total.
///
/// Inter-frame silence (3.5 char times) is **not** enforced — the CRC +
/// length-shape check is sufficient for our paired in-memory testing
/// and most real serial drivers buffer to frame boundaries.
library;

import 'dart:async';
import 'dart:typed_data';

import 'codec/rtu_codec.dart';
import 'transport/modbus_byte_transport.dart';

class ModbusRtuTimeout implements Exception {
  final String message;
  const ModbusRtuTimeout(this.message);
  @override
  String toString() => 'ModbusRtuTimeout: $message';
}

class ModbusRtuClient {
  final ModbusByteTransport _transport;

  /// Default per-request response timeout.
  final Duration responseTimeout;

  StreamSubscription<Uint8List>? _rxSub;
  Uint8List _buf = Uint8List(0);

  /// Currently in-flight request, if any.
  _PendingRequest? _pending;

  /// Serialises overlapping calls — only one request can be on the
  /// wire at a time.
  final _gate = _AsyncMutex();

  bool _opened = false;
  bool _closed = false;

  ModbusRtuClient({
    required ModbusByteTransport transport,
    this.responseTimeout = const Duration(seconds: 1),
  }) : _transport = transport;

  Future<void> open() async {
    if (_closed) throw StateError('ModbusRtuClient closed');
    if (_opened) return;
    await _transport.open();
    _rxSub = _transport.incoming.listen(_onBytes, onError: _onError);
    _opened = true;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _rxSub?.cancel();
    _rxSub = null;
    await _transport.close();
    final p = _pending;
    if (p != null && !p.completer.isCompleted) {
      p.completer.completeError(StateError('client closed'));
    }
    _pending = null;
  }

  /// Issue an RTU request and await the matching response. The
  /// returned [ModbusRtuFrame] always has the supplied [slaveAddress]
  /// (mismatched responses are dropped — they belong to a stale
  /// request).
  Future<ModbusRtuFrame> request({
    required int slaveAddress,
    required int functionCode,
    List<int> data = const [],
    Duration? timeout,
  }) async {
    if (!_opened || _closed) {
      throw StateError('ModbusRtuClient not open');
    }
    return _gate.run(() async {
      final frame = ModbusRtuCodec.encode(
        slaveAddress: slaveAddress,
        functionCode: functionCode,
        data: data,
      );
      final completer = Completer<ModbusRtuFrame>();
      _pending = _PendingRequest(
        slaveAddress: slaveAddress,
        functionCode: functionCode,
        completer: completer,
      );
      // Drop any leftover bytes from a prior aborted exchange.
      _buf = Uint8List(0);
      await _transport.send(frame);
      try {
        return await completer.future.timeout(
          timeout ?? responseTimeout,
          onTimeout: () => throw const ModbusRtuTimeout('response timeout'),
        );
      } finally {
        _pending = null;
      }
    });
  }

  // === Internal ===

  void _onBytes(Uint8List chunk) {
    if (_buf.isEmpty) {
      _buf = Uint8List.fromList(chunk);
    } else {
      final next = Uint8List(_buf.length + chunk.length);
      next.setAll(0, _buf);
      next.setAll(_buf.length, chunk);
      _buf = next;
    }
    _drain();
  }

  void _drain() {
    final p = _pending;
    if (p == null) return;
    final expected = _expectedFrameLength(p.functionCode, _buf);
    if (expected == null || _buf.length < expected) return;

    final frameBytes = _buf.sublist(0, expected);
    _buf = Uint8List.fromList(_buf.sublist(expected));
    try {
      final frame = ModbusRtuCodec.decode(frameBytes);
      if (frame.slaveAddress != p.slaveAddress) {
        // Stale response from a different slave — drop, keep waiting.
        return;
      }
      if (!p.completer.isCompleted) p.completer.complete(frame);
    } on ModbusRtuFrameError catch (e, st) {
      if (!p.completer.isCompleted) p.completer.completeError(e, st);
    }
  }

  void _onError(Object e, StackTrace st) {
    final p = _pending;
    if (p != null && !p.completer.isCompleted) {
      p.completer.completeError(e, st);
    }
  }

  /// Determine how many bytes a complete response frame should be,
  /// given the *request* function code and the bytes we've buffered
  /// so far. Returns `null` when we don't yet have enough header
  /// bytes to decide.
  int? _expectedFrameLength(int requestFc, Uint8List buf) {
    if (buf.length < 2) return null;
    final respFc = buf[1];
    // Exception response — always 5 bytes (addr + fc|0x80 + ec + CRC2).
    if ((respFc & 0x80) != 0) return 5;

    // Variable-length: 1, 2, 3, 4 — byte 2 is the byte count.
    if (requestFc >= 1 && requestFc <= 4) {
      if (buf.length < 3) return null;
      final byteCount = buf[2];
      return 3 + byteCount + 2;
    }
    // Fixed-length echos: 5, 6, 15, 16, 23 (response preamble) → 8 bytes.
    if (requestFc == 5 ||
        requestFc == 6 ||
        requestFc == 15 ||
        requestFc == 16 ||
        requestFc == 23) {
      return 8;
    }
    // Unknown function code — best effort: wait for at least 5 bytes
    // and try to decode.
    if (buf.length >= 5) return buf.length;
    return null;
  }
}

class _PendingRequest {
  final int slaveAddress;
  final int functionCode;
  final Completer<ModbusRtuFrame> completer;

  _PendingRequest({
    required this.slaveAddress,
    required this.functionCode,
    required this.completer,
  });
}

class _AsyncMutex {
  Future<void> _last = Future.value();

  Future<T> run<T>(Future<T> Function() body) async {
    final prev = _last;
    final completer = Completer<void>();
    _last = completer.future;
    try {
      await prev;
      return await body();
    } finally {
      completer.complete();
    }
  }
}
