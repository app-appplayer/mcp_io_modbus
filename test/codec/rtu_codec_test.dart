import 'package:mcp_io_modbus/mcp_io_modbus.dart';
import 'package:test/test.dart';

void main() {
  group('ModbusRtuCodec.encode', () {
    test('TC-RTU-001 ReadHoldingRegisters: addr 1, fc 3, start 0, qty 10', () {
      final frame = ModbusRtuCodec.encode(
        slaveAddress: 1,
        functionCode: 3,
        data: const [0x00, 0x00, 0x00, 0x0A],
      );
      // 01 03 00 00 00 0A C5 CD
      expect(frame, [0x01, 0x03, 0x00, 0x00, 0x00, 0x0A, 0xC5, 0xCD]);
    });

    test('TC-RTU-002 WriteSingleCoil: addr 17, fc 5, coil 172, value=ON', () {
      // Request body: 11 05 00 AC FF 00
      final frame = ModbusRtuCodec.encode(
        slaveAddress: 17,
        functionCode: 5,
        data: const [0x00, 0xAC, 0xFF, 0x00],
      );
      expect(frame.length, 8);
      expect(frame.sublist(0, 6), [0x11, 0x05, 0x00, 0xAC, 0xFF, 0x00]);
      // CRC verified by roundtrip below.
    });

    test('TC-RTU-003 invalid slave address rejected', () {
      expect(
        () => ModbusRtuCodec.encode(slaveAddress: 248, functionCode: 3),
        throwsA(isA<ModbusRtuFrameError>()),
      );
    });
  });

  group('ModbusRtuCodec.decode', () {
    test('TC-RTU-004 valid frame decodes to address/function/data', () {
      final frame = ModbusRtuCodec.encode(
        slaveAddress: 1,
        functionCode: 3,
        data: const [0x02, 0x00, 0x64, 0x00, 0xC8],
      );
      final back = ModbusRtuCodec.decode(frame);
      expect(back.slaveAddress, 1);
      expect(back.functionCode, 3);
      expect(back.data, [0x02, 0x00, 0x64, 0x00, 0xC8]);
      expect(back.isException, isFalse);
    });

    test('TC-RTU-005 exception response (function | 0x80) flagged', () {
      final frame = ModbusRtuCodec.encode(
        slaveAddress: 1,
        functionCode: 0x83, // Exception for FC 3.
        data: const [0x02], // Illegal data address.
      );
      final back = ModbusRtuCodec.decode(frame);
      expect(back.isException, isTrue);
      expect(back.baseFunctionCode, 3);
      expect(back.exceptionCode, 2);
    });

    test('TC-RTU-006 corrupted CRC raises ModbusRtuFrameError', () {
      final frame = ModbusRtuCodec.encode(
        slaveAddress: 1,
        functionCode: 3,
        data: const [0x00, 0x00, 0x00, 0x0A],
      );
      // Flip the CRC low byte.
      final tampered = [...frame];
      tampered[tampered.length - 2] ^= 0xFF;
      expect(
        () => ModbusRtuCodec.decode(tampered),
        throwsA(isA<ModbusRtuFrameError>()),
      );
    });

    test('TC-RTU-007 frame shorter than 4 bytes raises', () {
      expect(
        () => ModbusRtuCodec.decode(const [0x01, 0x03, 0x00]),
        throwsA(isA<ModbusRtuFrameError>()),
      );
    });
  });

  group('ModbusRtuCodec roundtrip', () {
    test('TC-RTU-008 random function/data combinations roundtrip', () {
      for (final fc in const [1, 2, 3, 4, 5, 6, 15, 16, 23]) {
        final data = [for (var i = 0; i < 5; i++) (i + fc) & 0xFF];
        final encoded = ModbusRtuCodec.encode(
          slaveAddress: 7, functionCode: fc, data: data,
        );
        final decoded = ModbusRtuCodec.decode(encoded);
        expect(decoded.slaveAddress, 7);
        expect(decoded.functionCode, fc);
        expect(decoded.data, data);
      }
    });
  });
}
