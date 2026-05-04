/// Carry Modbus RTU / ASCII frames over a `dart:io` TCP socket.
///
/// Some industrial gateways accept Modbus RTU framing directly on a
/// TCP port — i.e. the wire still uses `[addr][fc][data][CRC LE]`,
/// but the inter-frame silence is replaced by TCP segment boundaries.
/// This is **not** the same as Modbus TCP (which prefixes an MBAP
/// header) — the TCP adapter handles that case via `ModbusTransport`.
///
/// The byte transport here is byte-stream-level only: `send` writes
/// raw bytes, `incoming` re-publishes the OS read buffer. Higher
/// layers (`ModbusRtuClient` + frame-shape detection) handle frame
/// reassembly across segment boundaries.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'modbus_byte_transport.dart';

class TcpModbusByteTransport implements ModbusByteTransport {
  /// Hostname or IPv4/IPv6 literal.
  final String host;

  /// TCP port — typically 502 for Modbus RTU-over-TCP gateways.
  final int port;

  /// Optional dial timeout. `null` falls back to the OS default.
  final Duration? connectTimeout;

  Socket? _socket;
  // ignore: close_sinks
  final StreamController<Uint8List> _rxCtrl =
      StreamController<Uint8List>.broadcast();
  StreamSubscription<Uint8List>? _rxSub;
  bool _opened = false;
  bool _closed = false;

  TcpModbusByteTransport({
    required this.host,
    required this.port,
    this.connectTimeout,
  });

  bool get isOpen => _opened && !_closed;

  @override
  Future<void> open() async {
    if (_closed) {
      throw StateError('TcpModbusByteTransport already closed');
    }
    if (_opened) return;

    final fut = Socket.connect(host, port);
    final socket = await (connectTimeout == null
        ? fut
        : fut.timeout(connectTimeout!));
    socket.setOption(SocketOption.tcpNoDelay, true);
    _socket = socket;
    _rxSub = socket.listen(
      (chunk) {
        if (!_rxCtrl.isClosed) _rxCtrl.add(chunk);
      },
      onError: (Object e, StackTrace st) {
        if (!_rxCtrl.isClosed) _rxCtrl.addError(e, st);
      },
      onDone: () {
        if (!_closed) {
          _closed = true;
          if (!_rxCtrl.isClosed) _rxCtrl.close();
        }
      },
      cancelOnError: false,
    );
    _opened = true;
  }

  @override
  Future<void> send(List<int> bytes) async {
    final s = _socket;
    if (s == null || _closed) {
      throw StateError('TcpModbusByteTransport not open');
    }
    s.add(bytes);
    await s.flush();
  }

  @override
  Stream<Uint8List> get incoming => _rxCtrl.stream;

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _rxSub?.cancel();
    _rxSub = null;
    final s = _socket;
    _socket = null;
    if (s != null) {
      try {
        await s.close();
      } on Object {
        // Best-effort.
      }
      s.destroy();
    }
    if (!_rxCtrl.isClosed) {
      await _rxCtrl.close();
    }
  }
}
