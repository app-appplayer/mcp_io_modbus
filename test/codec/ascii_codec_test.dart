import 'dart:convert';

import 'package:mcp_io_modbus/mcp_io_modbus.dart';
import 'package:test/test.dart';

void main() {
  group('lrcModbus — published vectors', () {
    test('TC-LRC-001 empty input returns 0x00', () {
      expect(lrcModbus(const []), 0x00);
    });

    test('TC-LRC-002 ReadHoldingRegisters request: 01 03 00 00 00 0A '
        'yields 0xF2', () {
      // Two's complement of (01+03+00+00+00+0A) = 0x0E → 0xF2.
      expect(
        lrcModbus(const [0x01, 0x03, 0x00, 0x00, 0x00, 0x0A]),
        0xF2,
      );
    });

    test('TC-LRC-003 sum that wraps modulo 0x100 yields the low byte\'s '
        'two\'s complement', () {
      // 0xFF + 0x01 = 0x00 → -0x00 = 0x00.
      expect(lrcModbus(const [0xFF, 0x01]), 0x00);
    });
  });

  group('ModbusAsciiCodec.encode', () {
    test('TC-ASC-001 ":<addr><fc><data><LRC>\\r\\n" produced uppercase', () {
      final frame = ModbusAsciiCodec.encode(
        slaveAddress: 1, functionCode: 3,
        data: const [0x00, 0x00, 0x00, 0x0A],
      );
      // ASCII: :01030000000AF2\r\n  (15 chars + 2 = 17 bytes)
      expect(ascii.decode(frame), ':01030000000AF2\r\n');
    });

    test('TC-ASC-002 invalid slave address rejected', () {
      expect(
        () => ModbusAsciiCodec.encode(slaveAddress: -1, functionCode: 3),
        throwsA(isA<ModbusAsciiFrameError>()),
      );
    });
  });

  group('ModbusAsciiCodec.decode', () {
    test('TC-ASC-003 valid frame decodes to address/function/data', () {
      final wire = ascii.encode(':01030064F8\r\n');
      // Body: 01 03 00 64 → LRC = -(01+03+00+64) & 0xFF = 0x98 NOT F8.
      // Recompute: 0x68 → -0x68 = 0x98. Use a frame whose LRC we encode
      // ourselves to avoid hand-LRC errors.
      final framed = ModbusAsciiCodec.encode(
        slaveAddress: 1, functionCode: 3,
        data: const [0x00, 0x64],
      );
      final back = ModbusAsciiCodec.decode(framed);
      expect(back.slaveAddress, 1);
      expect(back.functionCode, 3);
      expect(back.data, [0x00, 0x64]);
      expect(wire, isNotEmpty); // unused — but kept for readability
    });

    test('TC-ASC-004 missing leading ":" rejected', () {
      expect(
        () => ModbusAsciiCodec.decode(ascii.encode('01030000000AF2\r\n')),
        throwsA(isA<ModbusAsciiFrameError>()),
      );
    });

    test('TC-ASC-005 missing trailing CRLF rejected', () {
      expect(
        () => ModbusAsciiCodec.decode(ascii.encode(':01030000000AF2')),
        throwsA(isA<ModbusAsciiFrameError>()),
      );
    });

    test('TC-ASC-006 LRC mismatch rejected', () {
      // Tamper LRC byte (last 2 hex chars before CRLF).
      final ok = ModbusAsciiCodec.encode(
        slaveAddress: 1, functionCode: 3,
        data: const [0x00, 0x00, 0x00, 0x0A],
      );
      final tampered = [...ok];
      // Flip the LRC nibble (positions length-4 / -3 are LRC hex).
      tampered[tampered.length - 4] ^= 0x01;
      expect(
        () => ModbusAsciiCodec.decode(tampered),
        throwsA(isA<ModbusAsciiFrameError>()),
      );
    });

    test('TC-ASC-007 odd-length hex body rejected', () {
      expect(
        () => ModbusAsciiCodec.decode(ascii.encode(':010\r\n')),
        throwsA(isA<ModbusAsciiFrameError>()),
      );
    });

    test('TC-ASC-008 exception response decodes with isException=true', () {
      final framed = ModbusAsciiCodec.encode(
        slaveAddress: 1, functionCode: 0x83,
        data: const [0x02],
      );
      final back = ModbusAsciiCodec.decode(framed);
      expect(back.isException, isTrue);
      expect(back.exceptionCode, 2);
    });
  });

  group('ModbusAsciiCodec roundtrip', () {
    test('TC-ASC-009 random function/data combinations roundtrip', () {
      for (final fc in const [1, 2, 3, 4, 5, 6, 15, 16]) {
        final data = [for (var i = 0; i < 4; i++) (i * fc) & 0xFF];
        final encoded = ModbusAsciiCodec.encode(
          slaveAddress: 11, functionCode: fc, data: data,
        );
        final decoded = ModbusAsciiCodec.decode(encoded);
        expect(decoded.slaveAddress, 11);
        expect(decoded.functionCode, fc);
        expect(decoded.data, data);
      }
    });
  });
}
