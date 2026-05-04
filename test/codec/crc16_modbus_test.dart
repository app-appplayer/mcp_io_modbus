import 'package:mcp_io_modbus/mcp_io_modbus.dart';
import 'package:test/test.dart';

void main() {
  group('crc16Modbus — published vectors', () {
    test('TC-CRC-001 empty input returns the initial 0xFFFF', () {
      expect(crc16Modbus(const []), 0xFFFF);
    });

    test('TC-CRC-002 single byte 0x00 yields 0x40BF', () {
      // Cross-checked against reference implementations.
      expect(crc16Modbus(const [0x00]), 0x40BF);
    });

    test('TC-CRC-003 ASCII "123456789" yields 0x4B37 (Modbus standard vector)',
        () {
      // The standard CRC-16/Modbus check value.
      expect(
        crc16Modbus('123456789'.codeUnits),
        0x4B37,
      );
    });

    test('TC-CRC-004 typical ReadHoldingRegisters request yields known CRC',
        () {
      // Slave 1, FC 03, start 0x0000, qty 0x000A.
      // Body: 01 03 00 00 00 0A
      // Modbus reference CRC: lo=0xC5, hi=0xCD → 0xCDC5.
      expect(
        crc16Modbus(const [0x01, 0x03, 0x00, 0x00, 0x00, 0x0A]),
        0xCDC5,
      );
    });
  });
}
