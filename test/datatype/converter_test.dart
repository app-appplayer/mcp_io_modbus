import 'package:mcp_io_modbus/mcp_io_modbus.dart';
import 'package:test/test.dart';

void main() {
  group('DataTypeConverter - INT32', () {
    // Reference: -559038737 = 0xDEADBEEF (signed int32)
    // Bytes B3..B0: 0xDE 0xAD 0xBE 0xEF
    // ABCD: reg0=0xDEAD, reg1=0xBEEF
    // DCBA: reg0=0xEFBE, reg1=0xADDE
    // BADC: reg0=0xADDE, reg1=0xEFBE
    // CDAB: reg0=0xBEEF, reg1=0xDEAD

    const expected = -559038737;

    test('TC-DT-001 ABCD decode', () {
      final v = DataTypeConverter.decode(
        registers: [0xDEAD, 0xBEEF],
        type: ModbusDataType.int32,
        order: ByteOrder.abcd,
      );
      expect(v, expected);
    });

    test('TC-DT-002 DCBA decode', () {
      final v = DataTypeConverter.decode(
        registers: [0xEFBE, 0xADDE],
        type: ModbusDataType.int32,
        order: ByteOrder.dcba,
      );
      expect(v, expected);
    });

    test('TC-DT-003 BADC decode', () {
      final v = DataTypeConverter.decode(
        registers: [0xADDE, 0xEFBE],
        type: ModbusDataType.int32,
        order: ByteOrder.badc,
      );
      expect(v, expected);
    });

    test('TC-DT-004 CDAB decode', () {
      final v = DataTypeConverter.decode(
        registers: [0xBEEF, 0xDEAD],
        type: ModbusDataType.int32,
        order: ByteOrder.cdab,
      );
      expect(v, expected);
    });

    test('TC-DT-005 ABCD roundtrip', () {
      for (final order in ByteOrder.values) {
        final encoded = DataTypeConverter.encode(
          value: expected,
          type: ModbusDataType.int32,
          order: order,
        );
        final decoded = DataTypeConverter.decode(
          registers: encoded,
          type: ModbusDataType.int32,
          order: order,
        );
        expect(decoded, expected, reason: 'order=${order.name}');
      }
    });
  });

  group('DataTypeConverter - FLOAT32', () {
    test('TC-DT-010 round-trip 1.0 across all orders', () {
      const value = 1.0;
      for (final order in ByteOrder.values) {
        final encoded = DataTypeConverter.encode(
          value: value,
          type: ModbusDataType.float32,
          order: order,
        );
        expect(encoded.length, 2);
        final decoded = DataTypeConverter.decode(
          registers: encoded,
          type: ModbusDataType.float32,
          order: order,
        );
        expect(decoded, closeTo(1.0, 1e-6), reason: 'order=${order.name}');
      }
    });

    test('TC-DT-011 negative + decimal value', () {
      for (final order in ByteOrder.values) {
        final v = DataTypeConverter.encode(
          value: -3.14,
          type: ModbusDataType.float32,
          order: order,
        );
        final back = DataTypeConverter.decode(
          registers: v,
          type: ModbusDataType.float32,
          order: order,
        );
        expect(back, closeTo(-3.14, 1e-5));
      }
    });

    test('TC-DT-012 NaN + Infinity preserved', () {
      for (final order in ByteOrder.values) {
        final nan = DataTypeConverter.encode(
            value: double.nan,
            type: ModbusDataType.float32,
            order: order);
        final back = DataTypeConverter.decode(
            registers: nan,
            type: ModbusDataType.float32,
            order: order) as double;
        expect(back.isNaN, isTrue);

        final inf = DataTypeConverter.encode(
            value: double.infinity,
            type: ModbusDataType.float32,
            order: order);
        final backInf = DataTypeConverter.decode(
            registers: inf,
            type: ModbusDataType.float32,
            order: order) as double;
        expect(backInf, double.infinity);
      }
    });
  });

  group('DataTypeConverter - INT16 / UINT16', () {
    test('TC-DT-020 INT16 negative', () {
      final v = DataTypeConverter.decode(
        registers: [0xFFFF],
        type: ModbusDataType.int16,
        order: ByteOrder.abcd,
      );
      expect(v, -1);
    });

    test('TC-DT-021 UINT16 max', () {
      final v = DataTypeConverter.decode(
        registers: [0xFFFF],
        type: ModbusDataType.uint16,
        order: ByteOrder.abcd,
      );
      expect(v, 0xFFFF);
    });

    test('TC-DT-022 INT16 boundary', () {
      // -32768 ↔ 0x8000
      expect(
        DataTypeConverter.decode(
          registers: [0x8000],
          type: ModbusDataType.int16,
          order: ByteOrder.abcd,
        ),
        -32768,
      );
      // 32767 ↔ 0x7FFF
      expect(
        DataTypeConverter.decode(
          registers: [0x7FFF],
          type: ModbusDataType.int16,
          order: ByteOrder.abcd,
        ),
        32767,
      );
    });
  });

  group('DataTypeConverter - INT64 / FLOAT64', () {
    test('TC-DT-030 INT64 roundtrip across all orders', () {
      const value = -1234567890123;
      for (final order in ByteOrder.values) {
        final regs = DataTypeConverter.encode(
            value: value, type: ModbusDataType.int64, order: order);
        expect(regs.length, 4);
        final back = DataTypeConverter.decode(
            registers: regs, type: ModbusDataType.int64, order: order);
        expect(back, value, reason: 'order=${order.name}');
      }
    });

    test('TC-DT-031 FLOAT64 roundtrip', () {
      for (final order in ByteOrder.values) {
        const v = 3.141592653589793;
        final regs = DataTypeConverter.encode(
            value: v, type: ModbusDataType.float64, order: order);
        final back = DataTypeConverter.decode(
            registers: regs,
            type: ModbusDataType.float64,
            order: order) as double;
        expect(back, closeTo(v, 1e-12));
      }
    });
  });

  group('DataTypeConverter - STRING', () {
    test('TC-DT-040 high-byte first roundtrip (ABCD)', () {
      const text = 'HELLO';
      final regs = DataTypeConverter.encode(
        value: text,
        type: ModbusDataType.string,
        order: ByteOrder.abcd,
        stringLength: 4, // 8 bytes total
      );
      expect(regs.length, 4);
      final back = DataTypeConverter.decode(
        registers: regs,
        type: ModbusDataType.string,
        order: ByteOrder.abcd,
        stringLength: 8,
      );
      expect(back, 'HELLO');
    });

    test('TC-DT-041 low-byte first (DCBA)', () {
      const text = 'OK';
      final regs = DataTypeConverter.encode(
        value: text,
        type: ModbusDataType.string,
        order: ByteOrder.dcba,
        stringLength: 1,
      );
      // 'O'=0x4F 'K'=0x4B → reg = 0x4B4F (low first)
      expect(regs[0], 0x4B4F);
    });
  });

  group('DataTypeConverter - BOOL', () {
    test('TC-DT-050 decode bit', () {
      expect(
          DataTypeConverter.decode(
            registers: [1],
            type: ModbusDataType.bool_,
            order: ByteOrder.abcd,
          ),
          isTrue);
      expect(
          DataTypeConverter.decode(
            registers: [0],
            type: ModbusDataType.bool_,
            order: ByteOrder.abcd,
          ),
          isFalse);
    });
  });

  group('DataTypeConverter - Scaling', () {
    test('TC-DT-060 raw int → engineering float via multiplier', () {
      const scaling = Scaling(multiplier: 0.1);
      // raw 235 → 23.5
      final regs = DataTypeConverter.encode(
        value: 23.5,
        type: ModbusDataType.int16,
        order: ByteOrder.abcd,
        scaling: scaling,
      );
      expect(regs[0], 235);

      final back = DataTypeConverter.decode(
        registers: [235],
        type: ModbusDataType.int16,
        order: ByteOrder.abcd,
        scaling: scaling,
      );
      expect(back, closeTo(23.5, 1e-9));
    });

    test('TC-DT-061 multiplier + offset', () {
      const scaling = Scaling(multiplier: 0.5, offset: 10);
      // raw 100 → 100*0.5 + 10 = 60
      final back = DataTypeConverter.decode(
        registers: [100],
        type: ModbusDataType.int16,
        order: ByteOrder.abcd,
        scaling: scaling,
      );
      expect(back, closeTo(60, 1e-9));
    });
  });

  group('DataTypeConverter - BCD', () {
    test('TC-DT-070 decode 0x1234 → 1234', () {
      expect(
        DataTypeConverter.decode(
          registers: [0x1234],
          type: ModbusDataType.bcd,
          order: ByteOrder.abcd,
        ),
        1234,
      );
    });

    test('TC-DT-071 encode 9999 → 0x9999', () {
      final regs = DataTypeConverter.encode(
        value: 9999,
        type: ModbusDataType.bcd,
        order: ByteOrder.abcd,
      );
      expect(regs[0], 0x9999);
    });
  });
}
