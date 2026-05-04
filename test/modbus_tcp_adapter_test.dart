import 'dart:typed_data';

import 'package:mcp_bundle/mcp_bundle.dart';
import 'package:mcp_io/mcp_io.dart';
import 'package:mcp_io_modbus/mcp_io_modbus.dart';
import 'package:test/test.dart';

/// Simulated server state for the fake transport.
class _FakeSlave {
  final Map<int, int> holding = {};
  final Map<int, int> input = {};
  final Map<int, bool> coils = {};
  final Map<int, bool> discretes = {};

  /// Maps a request PDU to a response PDU (executing register/coil state).
  Uint8List handle(Uint8List pdu) {
    final fc = pdu[0];
    switch (fc) {
      case ModbusFunction.readHoldingRegisters:
      case ModbusFunction.readInputRegisters: {
        final start = (pdu[1] << 8) | pdu[2];
        final qty = (pdu[3] << 8) | pdu[4];
        final map = fc == ModbusFunction.readHoldingRegisters ? holding : input;
        final bytes = <int>[];
        for (var i = 0; i < qty; i++) {
          final v = map[start + i] ?? 0;
          bytes.add((v >> 8) & 0xFF);
          bytes.add(v & 0xFF);
        }
        return Uint8List.fromList([fc, bytes.length, ...bytes]);
      }
      case ModbusFunction.readCoils:
      case ModbusFunction.readDiscreteInputs: {
        final start = (pdu[1] << 8) | pdu[2];
        final qty = (pdu[3] << 8) | pdu[4];
        final map = fc == ModbusFunction.readCoils ? coils : discretes;
        final byteCount = (qty + 7) ~/ 8;
        final bytes = List<int>.filled(byteCount, 0);
        for (var i = 0; i < qty; i++) {
          if (map[start + i] ?? false) {
            bytes[i ~/ 8] |= (1 << (i % 8));
          }
        }
        return Uint8List.fromList([fc, byteCount, ...bytes]);
      }
      case ModbusFunction.writeSingleRegister: {
        final addr = (pdu[1] << 8) | pdu[2];
        final value = (pdu[3] << 8) | pdu[4];
        holding[addr] = value;
        return Uint8List.fromList([fc, pdu[1], pdu[2], pdu[3], pdu[4]]);
      }
      case ModbusFunction.writeSingleCoil: {
        final addr = (pdu[1] << 8) | pdu[2];
        final on = ((pdu[3] << 8) | pdu[4]) == 0xFF00;
        coils[addr] = on;
        return Uint8List.fromList([fc, pdu[1], pdu[2], pdu[3], pdu[4]]);
      }
      case ModbusFunction.writeMultipleRegisters: {
        final start = (pdu[1] << 8) | pdu[2];
        final qty = (pdu[3] << 8) | pdu[4];
        for (var i = 0; i < qty; i++) {
          final v = (pdu[6 + i * 2] << 8) | pdu[7 + i * 2];
          holding[start + i] = v;
        }
        return Uint8List.fromList([fc, pdu[1], pdu[2], pdu[3], pdu[4]]);
      }
      case ModbusFunction.writeMultipleCoils: {
        final start = (pdu[1] << 8) | pdu[2];
        final qty = (pdu[3] << 8) | pdu[4];
        for (var i = 0; i < qty; i++) {
          final byte = pdu[6 + (i ~/ 8)];
          coils[start + i] = ((byte >> (i % 8)) & 0x01) == 1;
        }
        return Uint8List.fromList([fc, pdu[1], pdu[2], pdu[3], pdu[4]]);
      }
      default:
        // Return an exception PDU (ILLEGAL_FUNCTION).
        return Uint8List.fromList([fc | ModbusFunction.exceptionMask, 0x01]);
    }
  }

  /// Returns a pre-canned exception PDU; used to simulate server-side errors.
  Uint8List exception(int fc, int exCode) =>
      Uint8List.fromList([fc | ModbusFunction.exceptionMask, exCode]);
}

InMemoryModbusTransport _transportFor(_FakeSlave slave, {int? overrideExFc, int? overrideExCode}) {
  return InMemoryModbusTransport(({
    required int transactionId,
    required int unitId,
    required Uint8List pdu,
  }) async {
    if (overrideExFc != null && overrideExCode != null) {
      return slave.exception(overrideExFc, overrideExCode);
    }
    return slave.handle(pdu);
  });
}

void main() {
  group('ModbusTcpAdapter — read', () {
    test('read holding register → scalar value', () async {
      final slave = _FakeSlave()..holding[40] = 0x1234;
      final adapter = ModbusTcpAdapter(
        deviceId: 'plc-a', unitId: 1,
        transport: _transportFor(slave),
      );
      await adapter.connect();
      final result = await adapter.read(const ReadSpec(targets: ['holding/40']));
      expect(result.items, hasLength(1));
      final item = result.items.first;
      expect(item.error, isNull);
      expect(item.envelope?.payload.value, 0x1234);
      expect(item.envelope?.payload.type, PayloadType.scalar);
    });

    test('read coil true → bool value', () async {
      final slave = _FakeSlave()..coils[7] = true;
      final adapter = ModbusTcpAdapter(
        deviceId: 'plc-a', unitId: 1,
        transport: _transportFor(slave),
      );
      final result = await adapter.read(const ReadSpec(targets: ['coil/7']));
      expect(result.items.first.envelope?.payload.value, true);
    });

    test('read multiple targets — per-target error isolation', () async {
      final slave = _FakeSlave()..holding[10] = 99;
      final adapter = ModbusTcpAdapter(
        deviceId: 'plc-a', unitId: 1,
        transport: _transportFor(slave),
      );
      final result = await adapter.read(const ReadSpec(
        targets: ['holding/10', 'invalid-target'],
      ));
      expect(result.items[0].error, isNull);
      expect(result.items[0].envelope?.payload.value, 99);
      expect(result.items[1].error, isNotNull);
    });

    test('read through UriMapper — mapped path to native address', () async {
      final slave = _FakeSlave()..holding[40] = 7;
      final adapter = ModbusTcpAdapter(
        deviceId: 'plc-a', unitId: 1,
        transport: _transportFor(slave),
        uriMapper: UriMapper([
          const ResourceMapping(
            uriTemplate: 'reg/{addr}',
            addressTemplate: 'holding:{addr}',
          ),
        ]),
      );
      final result = await adapter.read(const ReadSpec(targets: ['reg/40']));
      expect(result.items.first.envelope?.payload.value, 7);
    });
  });

  group('ModbusTcpAdapter — execute (writes)', () {
    test('write_register updates slave holding map', () async {
      final slave = _FakeSlave();
      final adapter = ModbusTcpAdapter(
        deviceId: 'plc-a', unitId: 1,
        transport: _transportFor(slave),
      );
      final res = await adapter.execute(const Command(
        action: 'write_register', target: 'holding/5',
        args: {'value': 42},
      ));
      expect(res.status, CommandStatus.completed);
      expect(slave.holding[5], 42);
    });

    test('write_registers — multi-value', () async {
      final slave = _FakeSlave();
      final adapter = ModbusTcpAdapter(
        deviceId: 'plc-a', unitId: 1,
        transport: _transportFor(slave),
      );
      final res = await adapter.execute(const Command(
        action: 'write_registers', target: 'holding/10',
        args: {'values': [11, 22, 33]},
      ));
      expect(res.status, CommandStatus.completed);
      expect(slave.holding[10], 11);
      expect(slave.holding[11], 22);
      expect(slave.holding[12], 33);
    });

    test('write_coil — bool state', () async {
      final slave = _FakeSlave();
      final adapter = ModbusTcpAdapter(
        deviceId: 'plc-a', unitId: 1,
        transport: _transportFor(slave),
      );
      await adapter.execute(const Command(
        action: 'write_coil', target: 'coil/3', args: {'value': true},
      ));
      expect(slave.coils[3], isTrue);
    });

    test('write_coils — multi-bit', () async {
      final slave = _FakeSlave();
      final adapter = ModbusTcpAdapter(
        deviceId: 'plc-a', unitId: 1,
        transport: _transportFor(slave),
      );
      await adapter.execute(const Command(
        action: 'write_coils', target: 'coil/0',
        args: {'values': [true, false, true]},
      ));
      expect(slave.coils[0], isTrue);
      expect(slave.coils[1], isFalse);
      expect(slave.coils[2], isTrue);
    });

    test('write_register to coil target → rejected kind mismatch', () async {
      final slave = _FakeSlave();
      final adapter = ModbusTcpAdapter(
        deviceId: 'plc-a', unitId: 1,
        transport: _transportFor(slave),
      );
      final res = await adapter.execute(const Command(
        action: 'write_register', target: 'coil/1', args: {'value': 1},
      ));
      expect(res.status, CommandStatus.failed);
    });

    test('unknown action → rejected', () async {
      final slave = _FakeSlave();
      final adapter = ModbusTcpAdapter(
        deviceId: 'plc-a', unitId: 1,
        transport: _transportFor(slave),
      );
      final res = await adapter.execute(const Command(
        action: 'nonsense', target: 'holding/0', args: {},
      ));
      expect(res.status, CommandStatus.rejected);
      expect(res.error?.code, 'exec.unknown_action');
    });

    test('server exception (ILLEGAL_DATA_ADDRESS) → failed + IoError', () async {
      final slave = _FakeSlave();
      final adapter = ModbusTcpAdapter(
        deviceId: 'plc-a', unitId: 1,
        transport: _transportFor(
          slave,
          overrideExFc: ModbusFunction.writeSingleRegister, overrideExCode: 0x02,
        ),
      );
      final res = await adapter.execute(const Command(
        action: 'write_register', target: 'holding/5', args: {'value': 42},
      ));
      expect(res.status, CommandStatus.failed);
      expect(res.error, isNotNull);
    });
  });

  group('ModbusTcpAdapter — lifecycle + describe', () {
    test('connect sets state to connected; disconnect resets', () async {
      final slave = _FakeSlave();
      final transport = _transportFor(slave);
      final adapter = ModbusTcpAdapter(
        deviceId: 'plc-a', unitId: 1, transport: transport,
      );
      await adapter.connect();
      final d1 = await adapter.describe();
      expect(d1.connectionState, IoConnectionState.connected);
      await adapter.disconnect();
      expect(transport.isClosed, isTrue);
      final d2 = await adapter.describe();
      expect(d2.connectionState, IoConnectionState.disconnected);
    });

    test('probe returns empty (Modbus has no broadcast device enumeration)', () async {
      final adapter = ModbusTcpAdapter(
        deviceId: 'plc-a', unitId: 1,
        transport: _transportFor(_FakeSlave()),
      );
      expect(await adapter.probe(null), isEmpty);
    });

    test('subscribe returns polling stream', () async {
      final adapter = ModbusTcpAdapter(
        deviceId: 'plc-a', unitId: 1,
        transport: _transportFor(_FakeSlave()),
      );
      final stream = adapter.subscribe(const TopicSpec(
        uri: 'holding/0',
        mode: TopicMode.poll,
        options: TopicOptions(intervalMs: 50),
      ));
      // Take 2 polled samples then cancel.
      final samples = await stream.take(2).toList()
          .timeout(const Duration(seconds: 2));
      expect(samples, hasLength(2));
      expect(samples.first.uri, 'holding/0');
    });
  });

  group('transaction id', () {
    test('sequential requests get monotonically increasing transaction ids', () async {
      final ids = <int>[];
      final transport = InMemoryModbusTransport(({
        required int transactionId,
        required int unitId,
        required Uint8List pdu,
      }) async {
        ids.add(transactionId);
        return Uint8List.fromList([pdu[0], 2, 0, 1]);   // tiny read response
      });
      final adapter = ModbusTcpAdapter(
        deviceId: 'plc-a', unitId: 1, transport: transport,
      );
      await adapter.read(const ReadSpec(targets: ['holding/0']));
      await adapter.read(const ReadSpec(targets: ['holding/1']));
      await adapter.read(const ReadSpec(targets: ['holding/2']));
      expect(ids.length, 3);
      expect(ids[1], ids[0] + 1);
      expect(ids[2], ids[1] + 1);
    });
  });
}
