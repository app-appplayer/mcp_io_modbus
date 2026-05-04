/// `ModbusRtuAdapter` integration via paired in-memory byte transport.
///
/// A small RTU "slave" decodes incoming RTU frames and synthesises the
/// matching responses for FC01-06 + FC15/16, exercising the same
/// 4-Primitive surface as the TCP adapter (`read`, `execute(write_*)`,
/// tag-based read/write, bulk read).
library;

import 'package:mcp_bundle/mcp_bundle.dart';
import 'package:mcp_io_modbus/mcp_io_modbus.dart';
import 'package:test/test.dart';

class _FakeRtuSlave {
  _FakeRtuSlave(this.transport) {
    transport.incoming.listen(_onChunk);
  }

  final InMemoryModbusByteTransport transport;
  final int address = 1;

  /// Holding register store (16-bit words).
  final Map<int, int> holding = {};

  /// Coil store (1-bit booleans).
  final Map<int, bool> coils = {};

  void _onChunk(List<int> chunk) {
    final ModbusRtuFrame req;
    try {
      req = ModbusRtuCodec.decode(chunk);
    } on Object {
      return;
    }
    if (req.slaveAddress != address) return;

    switch (req.functionCode) {
      case 1: // ReadCoils
        final start = (req.data[0] << 8) | req.data[1];
        final qty = (req.data[2] << 8) | req.data[3];
        final byteCount = (qty + 7) ~/ 8;
        final out = <int>[byteCount];
        for (var byteIdx = 0; byteIdx < byteCount; byteIdx++) {
          var b = 0;
          for (var bit = 0; bit < 8; bit++) {
            final i = byteIdx * 8 + bit;
            if (i < qty && (coils[start + i] ?? false)) b |= 1 << bit;
          }
          out.add(b);
        }
        _reply(req.functionCode, out);
        break;
      case 3: // ReadHoldingRegisters
        final start = (req.data[0] << 8) | req.data[1];
        final qty = (req.data[2] << 8) | req.data[3];
        final out = <int>[qty * 2];
        for (var i = 0; i < qty; i++) {
          final v = holding[start + i] ?? 0;
          out.add((v >> 8) & 0xFF);
          out.add(v & 0xFF);
        }
        _reply(req.functionCode, out);
        break;
      case 5: // WriteSingleCoil
        final addr = (req.data[0] << 8) | req.data[1];
        final on = (req.data[2] == 0xFF && req.data[3] == 0x00);
        coils[addr] = on;
        _reply(req.functionCode, req.data);
        break;
      case 6: // WriteSingleRegister
        final addr = (req.data[0] << 8) | req.data[1];
        final val = (req.data[2] << 8) | req.data[3];
        holding[addr] = val;
        _reply(req.functionCode, req.data);
        break;
      case 15: // WriteMultipleCoils
        {
          final start = (req.data[0] << 8) | req.data[1];
          final qty = (req.data[2] << 8) | req.data[3];
          for (var i = 0; i < qty; i++) {
            final byteIdx = i ~/ 8;
            final bit = i % 8;
            final v = (req.data[5 + byteIdx] >> bit) & 0x01;
            coils[start + i] = v == 1;
          }
          _reply(req.functionCode,
              [req.data[0], req.data[1], req.data[2], req.data[3]]);
          // ignore: avoid_init_to_null
          break;
        }
      case 16: // WriteMultipleRegisters
        {
          final start = (req.data[0] << 8) | req.data[1];
          final qty = (req.data[2] << 8) | req.data[3];
          for (var i = 0; i < qty; i++) {
            final hi = req.data[5 + i * 2];
            final lo = req.data[5 + i * 2 + 1];
            holding[start + i] = (hi << 8) | lo;
          }
          _reply(req.functionCode,
              [req.data[0], req.data[1], req.data[2], req.data[3]]);
          break;
        }
      default:
        // unsupported FC — silent so the client times out.
        break;
    }
  }

  void _reply(int fc, List<int> data) {
    transport.send(ModbusRtuCodec.encode(
      slaveAddress: address, functionCode: fc, data: data,
    ));
  }
}

void main() {
  late InMemoryModbusByteTransport masterT;
  late InMemoryModbusByteTransport slaveT;
  late _FakeRtuSlave slave;
  late ModbusRtuClient client;
  late ModbusRtuAdapter adapter;

  setUp(() async {
    masterT = InMemoryModbusByteTransport();
    slaveT = InMemoryModbusByteTransport();
    masterT.pairWith(slaveT);
    slave = _FakeRtuSlave(slaveT);
    // ignore: unused_local_variable
    final _ = slave;
    await slaveT.open();
    client = ModbusRtuClient(transport: masterT);
    adapter = ModbusRtuAdapter(
      deviceId: 'plc-1', unitId: 1, client: client,
    );
    await adapter.connect();
  });

  tearDown(() async {
    await adapter.disconnect();
    await slaveT.close();
  });

  group('ModbusRtuAdapter — 4-Primitive', () {
    test('TC-RTUA-001 describe reports serial transport', () async {
      final d = await adapter.describe();
      expect(d.transport, 'serial');
      expect(d.connectionState, IoConnectionState.connected);
    });

    test('TC-RTUA-002 read holding/{addr} returns the seeded register',
        () async {
      slave.holding[42] = 0x1234;
      final r = await adapter.read(const ReadSpec(targets: ['holding/42']));
      expect(r.items, hasLength(1));
      expect(r.items.first.envelope?.payload.value, 0x1234);
    });

    test('TC-RTUA-003 read coil/{addr} returns the seeded boolean', () async {
      slave.coils[5] = true;
      final r = await adapter.read(const ReadSpec(targets: ['coil/5']));
      expect(r.items.first.envelope?.payload.value, isTrue);
    });

    test('TC-RTUA-004 execute write_register echoes via FC06', () async {
      final res = await adapter.execute(const Command(
        action: 'write_register', target: 'holding/100',
        args: {'value': 0xBEEF},
      ));
      expect(res.status, CommandStatus.completed);
      expect(slave.holding[100], 0xBEEF);
    });

    test('TC-RTUA-005 execute write_registers via FC16', () async {
      final res = await adapter.execute(const Command(
        action: 'write_registers', target: 'holding/200',
        args: {'values': [1, 2, 3, 4]},
      ));
      expect(res.status, CommandStatus.completed);
      expect(slave.holding[200], 1);
      expect(slave.holding[201], 2);
      expect(slave.holding[202], 3);
      expect(slave.holding[203], 4);
    });

    test('TC-RTUA-006 execute write_coil via FC05', () async {
      final res = await adapter.execute(const Command(
        action: 'write_coil', target: 'coil/7',
        args: {'value': true},
      ));
      expect(res.status, CommandStatus.completed);
      expect(slave.coils[7], isTrue);
    });

    test('TC-RTUA-007 execute write_coils via FC15', () async {
      final res = await adapter.execute(const Command(
        action: 'write_coils', target: 'coil/0',
        args: {'values': [true, false, true, true]},
      ));
      expect(res.status, CommandStatus.completed);
      expect(slave.coils[0], isTrue);
      expect(slave.coils[1], isFalse);
      expect(slave.coils[2], isTrue);
      expect(slave.coils[3], isTrue);
    });

    test('TC-RTUA-008 unknown action rejected', () async {
      final res = await adapter.execute(const Command(
        action: 'pew_pew', target: 'holding/0',
      ));
      expect(res.status, CommandStatus.rejected);
      expect(res.error?.code, 'exec.unknown_action');
    });

    test('TC-RTUA-009 manifest reports the RTU adapter id', () {
      expect(adapter.manifest.adapterId, 'mcp_io_modbus_rtu');
      expect(adapter.manifest.capabilities, isNotEmpty);
    });

    test('TC-RTUA-010 emergencyStop returns device.unsupported (generic)',
        () async {
      final r = await adapter.emergencyStop(
        const EmergencyStopRequest(reason: 'test', actorId: 'op'),
      );
      expect(r.success, isFalse);
      expect(r.error?.code, 'device.unsupported');
    });
  });

  group('ModbusRtuAdapter — tag mapping', () {
    test('TC-RTUA-011 register a tag and read it via plc.read_tag', () async {
      // Tag offset is 1-based — `offset: 50` resolves to register 49.
      adapter.tags.register(const TagDefinition(
        name: 'temperature',
        area: ModbusArea.holding,
        offset: 50,
        dataType: ModbusDataType.uint16,
        unit: '°C',
      ));
      slave.holding[49] = 235; // 23.5 °C × 10
      final r = await adapter.execute(const Command(
        action: 'plc.read_tag', target: '',
        args: {'name': 'temperature'},
      ));
      expect(r.status, CommandStatus.completed);
      expect(r.result?['value'], 235);
      expect(r.result?['unit'], '°C');
    });

    test('TC-RTUA-012 plc.write_tag rejected for read-only tag', () async {
      adapter.tags.register(const TagDefinition(
        name: 'serial',
        area: ModbusArea.input,
        offset: 0,
        dataType: ModbusDataType.uint16,
        access: TagAccess.ro,
      ));
      final r = await adapter.execute(const Command(
        action: 'plc.write_tag', target: '',
        args: {'name': 'serial', 'value': 1},
      ));
      expect(r.status, CommandStatus.rejected);
      expect(r.error?.code, 'tag.read_only');
    });

    test('TC-RTUA-013 plc.bulk_read groups consecutive tags into a single FC03',
        () async {
      // Tag offsets 11, 12 → register addresses 10, 11.
      adapter.tags.register(const TagDefinition(
        name: 'a',
        area: ModbusArea.holding,
        offset: 11,
        dataType: ModbusDataType.uint16,
      ));
      adapter.tags.register(const TagDefinition(
        name: 'b',
        area: ModbusArea.holding,
        offset: 12,
        dataType: ModbusDataType.uint16,
      ));
      slave.holding[10] = 0x1111;
      slave.holding[11] = 0x2222;
      final sentBefore = masterT.sent.length;
      final r = await adapter.execute(const Command(
        action: 'plc.bulk_read', target: '',
        args: {'names': ['a', 'b']},
      ));
      expect(r.status, CommandStatus.completed);
      expect(r.result?['values'], {'a': 0x1111, 'b': 0x2222});
      // The bulk optimiser collapses consecutive uint16 holding tags
      // into a single FC03 request — exactly one new outgoing chunk.
      expect(masterT.sent.length - sentBefore, 1);
    });
  });
}
