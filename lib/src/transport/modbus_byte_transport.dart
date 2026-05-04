/// Lower-level byte transport for Modbus RTU / ASCII serial-line use.
///
/// RTU and ASCII both share the same wire requirement: reliable
/// half-duplex byte exchange with the slave device. The adapter does
/// not care whether bytes flow over libserialport, a TCP encapsulation
/// (Modbus over TCP RTU/ASCII), or an in-memory paired link for tests.
///
/// Bridging from `package:mcp_io_serial`'s `SerialTransport` is a thin
/// wrapper — see `serialBridge` in `lib/serial.dart` (separate import
/// to keep this package web-safe + dependency-light).
library;

import 'dart:async';
import 'dart:typed_data';

abstract class ModbusByteTransport {
  Future<void> open();
  Future<void> send(List<int> bytes);
  Stream<Uint8List> get incoming;
  Future<void> close();
}

/// In-memory paired transport for tests.
///
/// Use [InMemoryModbusByteTransport.paired] to build two endpoints,
/// then [pairWith] to join them. `send` on one delivers to the other's
/// `incoming`. `inject` lets a single-side test simulate slave bytes.
class InMemoryModbusByteTransport implements ModbusByteTransport {
  final StreamController<Uint8List> _rxCtrl =
      StreamController<Uint8List>.broadcast();

  /// Bytes the local side has sent, in order.
  final List<Uint8List> sent = [];

  InMemoryModbusByteTransport? _peer;
  bool _opened = false;
  bool _closed = false;

  InMemoryModbusByteTransport();

  void pairWith(InMemoryModbusByteTransport other) {
    _peer = other;
    other._peer = this;
  }

  @override
  Future<void> open() async {
    if (_closed) throw StateError('InMemoryModbusByteTransport closed');
    _opened = true;
  }

  @override
  Future<void> send(List<int> bytes) async {
    if (_closed) throw StateError('InMemoryModbusByteTransport closed');
    final chunk = Uint8List.fromList(bytes);
    sent.add(chunk);
    final peer = _peer;
    if (peer != null && !peer._closed) {
      peer._rxCtrl.add(chunk);
    }
  }

  @override
  Stream<Uint8List> get incoming => _rxCtrl.stream;

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (!_rxCtrl.isClosed) await _rxCtrl.close();
  }

  /// Test helper — push bytes onto this side's `incoming` (no peer).
  void inject(List<int> bytes) {
    if (_rxCtrl.isClosed) return;
    _rxCtrl.add(Uint8List.fromList(bytes));
  }

  bool get isOpen => _opened && !_closed;
}
