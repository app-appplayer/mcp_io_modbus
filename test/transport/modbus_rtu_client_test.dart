/// Half-duplex RTU client integration test.
///
/// Drives a [ModbusRtuClient] against a fake "slave" running on the
/// other end of a paired in-memory byte transport. The slave decodes
/// incoming RTU frames and synthesises matching responses for FC 3
/// (ReadHoldingRegisters), FC 6 (WriteSingleRegister), and a forced
/// exception (FC 4 → FC 0x84).
library;

import 'package:mcp_io_modbus/mcp_io_modbus.dart';
import 'package:test/test.dart';

class _FakeSlave {
  _FakeSlave(this.transport, {this.address = 1}) {
    transport.incoming.listen(_onChunk);
  }

  final InMemoryModbusByteTransport transport;
  final int address;

  /// FC 3 register store — 16-bit words by start address.
  final Map<int, int> holding = {};

  void _onChunk(List<int> chunk) {
    // Real slaves would buffer + frame on inter-frame silence; for the
    // paired in-memory channel each chunk arrives whole.
    final ModbusRtuFrame req;
    try {
      req = ModbusRtuCodec.decode(chunk);
    } on Object {
      return;
    }
    if (req.slaveAddress != address) return;

    switch (req.functionCode) {
      case 3:
        // data: [startHi, startLo, qtyHi, qtyLo]
        final start = (req.data[0] << 8) | req.data[1];
        final qty = (req.data[2] << 8) | req.data[3];
        final out = <int>[qty * 2];
        for (var i = 0; i < qty; i++) {
          final v = holding[start + i] ?? 0;
          out.add((v >> 8) & 0xFF);
          out.add(v & 0xFF);
        }
        transport.send(ModbusRtuCodec.encode(
          slaveAddress: address, functionCode: 3, data: out,
        ));
        break;
      case 6:
        // data: [addrHi, addrLo, valHi, valLo] — echoed back unchanged.
        final addr = (req.data[0] << 8) | req.data[1];
        final val = (req.data[2] << 8) | req.data[3];
        holding[addr] = val;
        transport.send(ModbusRtuCodec.encode(
          slaveAddress: address, functionCode: 6, data: req.data,
        ));
        break;
      case 4:
        // Force an exception response (illegal data address).
        transport.send(ModbusRtuCodec.encode(
          slaveAddress: address,
          functionCode: req.functionCode | 0x80,
          data: const [0x02],
        ));
        break;
      default:
        // Unimplemented FC — silent so the client times out.
        break;
    }
  }
}

void main() {
  group('ModbusRtuClient round-trips against a paired fake slave', () {
    late InMemoryModbusByteTransport masterT;
    late InMemoryModbusByteTransport slaveT;
    late _FakeSlave slave;
    late ModbusRtuClient client;

    setUp(() async {
      masterT = InMemoryModbusByteTransport();
      slaveT = InMemoryModbusByteTransport();
      masterT.pairWith(slaveT);
      slave = _FakeSlave(slaveT, address: 1);
      // ignore: unused_local_variable
      final _ = slave;
      await slaveT.open();
      client = ModbusRtuClient(transport: masterT);
      await client.open();
    });

    tearDown(() async {
      await client.close();
      await slaveT.close();
    });

    test('TC-RTUC-001 FC03 ReadHoldingRegisters returns the expected words',
        () async {
      slave.holding[100] = 0x1234;
      slave.holding[101] = 0xABCD;
      final resp = await client.request(
        slaveAddress: 1, functionCode: 3,
        data: const [0x00, 0x64, 0x00, 0x02],
      );
      expect(resp.functionCode, 3);
      // Byte count + 4 data bytes.
      expect(resp.data, [4, 0x12, 0x34, 0xAB, 0xCD]);
    });

    test('TC-RTUC-002 FC06 WriteSingleRegister echoes the request', () async {
      final resp = await client.request(
        slaveAddress: 1, functionCode: 6,
        data: const [0x00, 0xC8, 0x00, 0x42],
      );
      expect(resp.data, [0x00, 0xC8, 0x00, 0x42]);
      expect(slave.holding[200], 0x42);
    });

    test('TC-RTUC-003 exception response surfaces as ModbusRtuFrame.isException',
        () async {
      final resp = await client.request(
        slaveAddress: 1, functionCode: 4,
        data: const [0x00, 0x00, 0x00, 0x01],
      );
      expect(resp.isException, isTrue);
      expect(resp.baseFunctionCode, 4);
      expect(resp.exceptionCode, 2);
    });

    test('TC-RTUC-004 unknown function code times out', () async {
      // FC 99 — slave does not respond.
      await expectLater(
        client.request(
          slaveAddress: 1, functionCode: 99,
          timeout: const Duration(milliseconds: 50),
        ),
        throwsA(isA<ModbusRtuTimeout>()),
      );
    });

    test('TC-RTUC-005 wrong-slave responses are dropped', () async {
      // Inject a valid frame from slave 2 directly into master's input
      // before issuing a request to slave 1 — the request to slave 1
      // should still complete based on the *real* slave's reply.
      masterT.inject(ModbusRtuCodec.encode(
        slaveAddress: 2, functionCode: 3,
        data: const [4, 0x00, 0x00, 0x00, 0x00],
      ));
      slave.holding[0] = 0x1111;
      final resp = await client.request(
        slaveAddress: 1, functionCode: 3,
        data: const [0x00, 0x00, 0x00, 0x01],
      );
      expect(resp.slaveAddress, 1);
      expect(resp.data, [2, 0x11, 0x11]);
    });

    test('TC-RTUC-006 sequential requests are serialised by the gate',
        () async {
      slave.holding[0] = 0x1111;
      slave.holding[1] = 0x2222;
      final r1Fut = client.request(
        slaveAddress: 1, functionCode: 3,
        data: const [0x00, 0x00, 0x00, 0x01],
      );
      final r2Fut = client.request(
        slaveAddress: 1, functionCode: 3,
        data: const [0x00, 0x01, 0x00, 0x01],
      );
      final r1 = await r1Fut;
      final r2 = await r2Fut;
      expect(r1.data, [2, 0x11, 0x11]);
      expect(r2.data, [2, 0x22, 0x22]);
    });
  });
}
