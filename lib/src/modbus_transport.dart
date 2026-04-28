/// Modbus TCP transport abstraction — request/response pair handling.
///
/// Production: [TcpModbusTransport] over dart:io `Socket`.
/// Tests: [InMemoryModbusTransport] with caller-provided PDU handler.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

abstract class ModbusTransport {
  /// Send a complete ADU (MBAP + PDU) and await the matching response frame.
  /// Throws on protocol errors.
  Future<Uint8List> request(Uint8List frame);

  /// Close the transport.
  Future<void> close();
}

/// Production transport based on dart:io Socket.
class TcpModbusTransport implements ModbusTransport {
  final String host;
  final int port;
  final Duration timeout;

  Socket? _socket;
  final Completer<void> _ready = Completer<void>();
  final List<int> _buffer = [];
  final List<_Pending> _pending = [];

  TcpModbusTransport({
    required this.host,
    required this.port,
    this.timeout = const Duration(seconds: 3),
  });

  Future<void> _ensureConnected() async {
    if (_socket != null) return;
    _socket = await Socket.connect(host, port, timeout: timeout);
    _socket!.listen(
      _onData,
      onError: (e) {
        for (final p in _pending) {
          if (!p.completer.isCompleted) p.completer.completeError(e);
        }
        _pending.clear();
      },
      onDone: () {
        for (final p in _pending) {
          if (!p.completer.isCompleted) {
            p.completer.completeError(StateError('socket closed'));
          }
        }
        _pending.clear();
      },
    );
    _ready.complete();
  }

  void _onData(List<int> data) {
    _buffer.addAll(data);
    while (_buffer.length >= 7) {
      // Extract the leading frame using MBAP length to determine total size.
      final declaredLen = (_buffer[4] << 8) | _buffer[5];
      final frameLen = 7 + (declaredLen - 1);
      if (_buffer.length < frameLen) break;
      final frame = Uint8List.fromList(_buffer.sublist(0, frameLen));
      _buffer.removeRange(0, frameLen);
      // Match to pending by transaction id.
      final txId = (frame[0] << 8) | frame[1];
      final idx = _pending.indexWhere((p) => p.transactionId == txId);
      if (idx >= 0) {
        final pending = _pending.removeAt(idx);
        if (!pending.completer.isCompleted) {
          pending.completer.complete(frame);
        }
      }
      // Unmatched frames are dropped (caller times out).
    }
  }

  @override
  Future<Uint8List> request(Uint8List frame) async {
    await _ensureConnected();
    final txId = (frame[0] << 8) | frame[1];
    final pending = _Pending(txId);
    _pending.add(pending);
    _socket!.add(frame);
    try {
      return await pending.completer.future.timeout(timeout);
    } finally {
      _pending.remove(pending);
    }
  }

  @override
  Future<void> close() async {
    await _socket?.close();
    _socket?.destroy();
    _socket = null;
  }
}

class _Pending {
  final int transactionId;
  final Completer<Uint8List> completer = Completer<Uint8List>();
  _Pending(this.transactionId);
}

/// Test / prototype transport. The caller registers a handler that maps
/// request PDUs (plus unitId) to response PDUs (exception PDUs allowed).
/// The transport automatically mirrors the MBAP header (transactionId, unitId).
class InMemoryModbusTransport implements ModbusTransport {
  Future<Uint8List> Function({
    required int transactionId,
    required int unitId,
    required Uint8List pdu,
  }) handler;

  bool isClosed = false;
  int requestCount = 0;

  InMemoryModbusTransport(this.handler);

  @override
  Future<Uint8List> request(Uint8List frame) async {
    if (isClosed) {
      throw StateError('transport closed');
    }
    requestCount++;
    // Parse incoming MBAP.
    final txId = (frame[0] << 8) | frame[1];
    final unitId = frame[6];
    final pdu = Uint8List.fromList(frame.sublist(7));
    final respPdu = await handler(
      transactionId: txId, unitId: unitId, pdu: pdu,
    );
    // Mirror MBAP header in response.
    final header = Uint8List(7);
    header[0] = (txId >> 8) & 0xFF;
    header[1] = txId & 0xFF;
    // protocolId = 0 (header[2]..[3] stays zero).
    final length = 1 + respPdu.length;
    header[4] = (length >> 8) & 0xFF;
    header[5] = length & 0xFF;
    header[6] = unitId;
    return Uint8List.fromList([...header, ...respPdu]);
  }

  @override
  Future<void> close() async {
    isClosed = true;
  }
}
