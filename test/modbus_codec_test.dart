import 'dart:typed_data';

import 'package:mcp_io_modbus/src/modbus_codec.dart';
import 'package:test/test.dart';

void main() {
  group('MBAP header encode/decode', () {
    test('round-trip preserves fields', () {
      const h = MbapHeader(
        transactionId: 0x1234, length: 6, unitId: 0x11,
      );
      final enc = h.encode();
      expect(enc, hasLength(7));
      final dec = MbapHeader.decode(enc);
      expect(dec.transactionId, 0x1234);
      expect(dec.protocolId, 0);
      expect(dec.length, 6);
      expect(dec.unitId, 0x11);
    });

    test('decode rejects short bytes', () {
      expect(
        () => MbapHeader.decode([0x00, 0x01]),
        throwsA(isA<ModbusProtocolError>()),
      );
    });
  });

  group('FC01 Read Coils encode/decode', () {
    test('encode → byte layout', () {
      final pdu = encodeReadCoils(0x0013, 0x0025);
      expect(pdu, [0x01, 0x00, 0x13, 0x00, 0x25]);
    });

    test('decode typical response — 19 coils across 3 bytes', () {
      // Response PDU: FC=01, byteCount=3, bytes=0xCD 0x6B 0x05
      final resp = [0x01, 0x03, 0xCD, 0x6B, 0x05];
      final decoded = decodeReadCoils(resp, 19);
      // First byte 0xCD = 1100_1101 → bits (lsb first): 1,0,1,1,0,0,1,1
      expect(decoded.values.take(8).toList(),
        [true, false, true, true, false, false, true, true]);
    });

    test('decode exception PDU → throws ModbusException', () {
      final resp = [0x81, 0x02];   // FC with MSB set = 0x81 (= 0x01 | 0x80), ex=ILLEGAL_DATA_ADDRESS
      expect(
        () => decodeReadCoils(resp, 1),
        throwsA(isA<ModbusException>()
          .having((e) => e.functionCode, 'fc', 0x01)
          .having((e) => e.exceptionCode, 'ex', 0x02)
          .having((e) => e.name, 'name', 'ILLEGAL_DATA_ADDRESS')),
      );
    });
  });

  group('FC03 Read Holding Registers encode/decode', () {
    test('encode → byte layout', () {
      final pdu = encodeReadHoldingRegisters(0x006B, 0x0003);
      expect(pdu, [0x03, 0x00, 0x6B, 0x00, 0x03]);
    });

    test('decode response — 3 registers', () {
      final resp = [0x03, 0x06, 0x02, 0x2B, 0x00, 0x00, 0x00, 0x64];
      final decoded = decodeReadRegisters(resp);
      expect(decoded.registers, [0x022B, 0x0000, 0x0064]);
    });

    test('decode byte count mismatch throws', () {
      final resp = [0x03, 0x06, 0x01];   // declares 6 bytes, only 1 present
      expect(
        () => decodeReadRegisters(resp),
        throwsA(isA<ModbusProtocolError>()),
      );
    });

    test('decode odd byte count throws', () {
      final resp = [0x03, 0x03, 0x01, 0x02, 0x03];
      expect(
        () => decodeReadRegisters(resp),
        throwsA(isA<ModbusProtocolError>()),
      );
    });
  });

  group('FC05 Write Single Coil', () {
    test('encode ON → 0xFF00 value', () {
      final pdu = encodeWriteSingleCoil(0x00AC, true);
      expect(pdu, [0x05, 0x00, 0xAC, 0xFF, 0x00]);
    });

    test('encode OFF → 0x0000 value', () {
      final pdu = encodeWriteSingleCoil(0x00AC, false);
      expect(pdu, [0x05, 0x00, 0xAC, 0x00, 0x00]);
    });

    test('decode echo response', () {
      final decoded = decodeWriteSingle([0x05, 0x00, 0xAC, 0xFF, 0x00]);
      expect(decoded.address, 0xAC);
      expect(decoded.echoValue, 0xFF00);
    });
  });

  group('FC06 Write Single Register', () {
    test('encode', () {
      final pdu = encodeWriteSingleRegister(0x0001, 0x0003);
      expect(pdu, [0x06, 0x00, 0x01, 0x00, 0x03]);
    });

    test('encode rejects out-of-range value', () {
      expect(
        () => encodeWriteSingleRegister(0, 0x10000),
        throwsA(isA<ModbusProtocolError>()),
      );
    });
  });

  group('FC15 Write Multiple Coils', () {
    test('encode packs bits lsb-first within each byte (Modbus spec example)', () {
      // Modbus spec example: 10 coils encoded as CD 01 (hex).
      // 0xCD = 0b1100_1101, bit[0..7] (lsb first) = 1,0,1,1,0,0,1,1.
      // 0x01 = 0b0000_0001, bit[8..9]             = 1,0.
      final pdu = encodeWriteMultipleCoils(0x0013, const [
        true, false, true, true, false, false, true, true,
        true, false,
      ]);
      expect(pdu, [0x0F, 0x00, 0x13, 0x00, 0x0A, 0x02, 0xCD, 0x01]);
    });

    test('decode response', () {
      final decoded = decodeWriteMultiple([0x0F, 0x00, 0x13, 0x00, 0x0A]);
      expect(decoded.startAddress, 0x0013);
      expect(decoded.quantity, 0x000A);
    });
  });

  group('FC16 Write Multiple Registers', () {
    test('encode', () {
      final pdu = encodeWriteMultipleRegisters(0x0001, const [0x000A, 0x0102]);
      expect(pdu, [0x10, 0x00, 0x01, 0x00, 0x02, 0x04, 0x00, 0x0A, 0x01, 0x02]);
    });

    test('encode rejects oversized quantity', () {
      expect(
        () => encodeWriteMultipleRegisters(0, List.filled(124, 0)),
        throwsA(isA<ModbusProtocolError>()),
      );
    });
  });

  group('TCP ADU frame/parse', () {
    test('round-trip frame + parse returns original pdu', () {
      final pdu = Uint8List.fromList([0x03, 0x00, 0x00, 0x00, 0x02]);
      final frame = frameTcpAdu(transactionId: 0xABCD, unitId: 0x05, pdu: pdu);
      final parsed = parseTcpAdu(frame);
      expect(parsed.transactionId, 0xABCD);
      expect(parsed.unitId, 0x05);
      expect(parsed.pdu, pdu);
    });

    test('parseTcpAdu rejects non-zero protocolId', () {
      // Manually craft frame with protocolId = 1.
      final bad = Uint8List.fromList([0, 1, 0, 1, 0, 2, 5, 0x03]);
      expect(
        () => parseTcpAdu(bad),
        throwsA(isA<ModbusProtocolError>()),
      );
    });
  });
}
