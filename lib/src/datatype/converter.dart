import 'dart:convert';
import 'dart:typed_data';

import 'byte_order.dart';
import 'data_type.dart';
import 'scaling.dart';

/// Encodes / decodes engineering values to and from Modbus register
/// arrays, applying [ByteOrder] and optional [Scaling].
///
class DataTypeConverter {
  DataTypeConverter._();

  // -------------------------------------------------------------------------
  // Decode (registers → engineering value)
  // -------------------------------------------------------------------------

  /// Decode a register / bit array into an engineering value.
  ///
  /// `registers` may be `List<int>` (uint16 registers, FC03/FC04 result),
  /// or `List<bool>` (FC01/FC02 result) for [ModbusDataType.bool_].
  /// `byteOrder` is ignored for `bool_` and single-register types where
  /// it has no effect.
  static Object decode({
    required List<int> registers,
    required ModbusDataType type,
    required ByteOrder order,
    Scaling? scaling,
    int? stringLength,
  }) {
    final raw = switch (type) {
      ModbusDataType.bool_ =>
        // For coils/discretes the caller passes the bit as registers[0].
        registers.isEmpty ? false : registers[0] != 0,
      ModbusDataType.int16 => _toSigned16(registers[0]),
      ModbusDataType.uint16 => registers[0] & 0xFFFF,
      ModbusDataType.int32 => _decodeInt32(registers, order),
      ModbusDataType.uint32 => _decodeUint32(registers, order),
      ModbusDataType.int64 => _decodeInt64(registers, order),
      ModbusDataType.uint64 => _decodeUint64(registers, order),
      ModbusDataType.float32 => _decodeFloat32(registers, order),
      ModbusDataType.float64 => _decodeFloat64(registers, order),
      ModbusDataType.string =>
        _decodeString(registers, order, stringLength ?? registers.length * 2),
      ModbusDataType.bcd => _decodeBcd(registers[0]),
    };

    if (scaling != null && raw is num && type != ModbusDataType.string) {
      return scaling.apply(raw);
    }
    return raw;
  }

  // -------------------------------------------------------------------------
  // Encode (engineering value → registers / bits)
  // -------------------------------------------------------------------------

  /// Encode an engineering value into a register array (or single-bit
  /// list for [ModbusDataType.bool_]).
  static List<int> encode({
    required Object value,
    required ModbusDataType type,
    required ByteOrder order,
    Scaling? scaling,
    int? stringLength,
  }) {
    Object effective = value;
    if (scaling != null && value is num && type != ModbusDataType.string) {
      effective = scaling.invert(value);
    }

    switch (type) {
      case ModbusDataType.bool_:
        return [(effective as bool) ? 1 : 0];
      case ModbusDataType.int16:
        return [_clampSigned16(effective as num)];
      case ModbusDataType.uint16:
        return [(effective as num).toInt() & 0xFFFF];
      case ModbusDataType.int32:
        return _encodeInt32((effective as num).toInt(), order);
      case ModbusDataType.uint32:
        return _encodeUint32((effective as num).toInt(), order);
      case ModbusDataType.int64:
        return _encodeInt64((effective as num).toInt(), order);
      case ModbusDataType.uint64:
        return _encodeUint64((effective as num).toInt(), order);
      case ModbusDataType.float32:
        return _encodeFloat32((effective as num).toDouble(), order);
      case ModbusDataType.float64:
        return _encodeFloat64((effective as num).toDouble(), order);
      case ModbusDataType.string:
        final length = stringLength ?? (effective as String).length;
        return _encodeString(effective as String, order, length);
      case ModbusDataType.bcd:
        return [_encodeBcd((effective as num).toInt())];
    }
  }

  // -------------------------------------------------------------------------
  // 16-bit helpers
  // -------------------------------------------------------------------------

  static int _toSigned16(int v) {
    final masked = v & 0xFFFF;
    return masked >= 0x8000 ? masked - 0x10000 : masked;
  }

  static int _clampSigned16(num v) {
    final i = v.toInt();
    return i & 0xFFFF;
  }

  // -------------------------------------------------------------------------
  // 32-bit (2 registers)
  // -------------------------------------------------------------------------

  /// Compose 4 bytes from two registers per [ByteOrder].
  /// The result is in big-endian order (B3 first), so callers can read
  /// it via `ByteData.getInt32(0, Endian.big)`.
  static Uint8List _bytesFromRegisters2(List<int> regs, ByteOrder order) {
    final r0 = regs[0] & 0xFFFF;
    final r1 = regs[1] & 0xFFFF;
    final r0h = (r0 >> 8) & 0xFF;
    final r0l = r0 & 0xFF;
    final r1h = (r1 >> 8) & 0xFF;
    final r1l = r1 & 0xFF;
    switch (order) {
      case ByteOrder.abcd:
        return Uint8List.fromList([r0h, r0l, r1h, r1l]);
      case ByteOrder.dcba:
        return Uint8List.fromList([r1l, r1h, r0l, r0h]);
      case ByteOrder.badc:
        return Uint8List.fromList([r0l, r0h, r1l, r1h]);
      case ByteOrder.cdab:
        return Uint8List.fromList([r1h, r1l, r0h, r0l]);
    }
  }

  /// Inverse of [_bytesFromRegisters2]. Lays out 4 bytes (B3..B0,
  /// big-endian) into two registers per [ByteOrder].
  static List<int> _registers2FromBytes(Uint8List bytes, ByteOrder order) {
    final b3 = bytes[0], b2 = bytes[1], b1 = bytes[2], b0 = bytes[3];
    int r0, r1;
    switch (order) {
      case ByteOrder.abcd:
        // reg0 = [B3, B2], reg1 = [B1, B0]
        r0 = (b3 << 8) | b2;
        r1 = (b1 << 8) | b0;
      case ByteOrder.dcba:
        // reg0 = [B0, B1], reg1 = [B2, B3]
        r0 = (b0 << 8) | b1;
        r1 = (b2 << 8) | b3;
      case ByteOrder.badc:
        // reg0 = [B2, B3], reg1 = [B0, B1]
        r0 = (b2 << 8) | b3;
        r1 = (b0 << 8) | b1;
      case ByteOrder.cdab:
        // reg0 = [B1, B0], reg1 = [B3, B2]
        r0 = (b1 << 8) | b0;
        r1 = (b3 << 8) | b2;
    }
    return [r0 & 0xFFFF, r1 & 0xFFFF];
  }

  static int _decodeInt32(List<int> regs, ByteOrder order) =>
      ByteData.view(_bytesFromRegisters2(regs, order).buffer)
          .getInt32(0, Endian.big);

  static int _decodeUint32(List<int> regs, ByteOrder order) =>
      ByteData.view(_bytesFromRegisters2(regs, order).buffer)
          .getUint32(0, Endian.big);

  static double _decodeFloat32(List<int> regs, ByteOrder order) =>
      ByteData.view(_bytesFromRegisters2(regs, order).buffer)
          .getFloat32(0, Endian.big);

  static List<int> _encodeInt32(int value, ByteOrder order) {
    final bd = ByteData(4)..setInt32(0, value, Endian.big);
    return _registers2FromBytes(bd.buffer.asUint8List(), order);
  }

  static List<int> _encodeUint32(int value, ByteOrder order) {
    final bd = ByteData(4)..setUint32(0, value, Endian.big);
    return _registers2FromBytes(bd.buffer.asUint8List(), order);
  }

  static List<int> _encodeFloat32(double value, ByteOrder order) {
    final bd = ByteData(4)..setFloat32(0, value, Endian.big);
    return _registers2FromBytes(bd.buffer.asUint8List(), order);
  }

  // -------------------------------------------------------------------------
  // 64-bit (4 registers) — same byte-order rules applied per word-pair
  // -------------------------------------------------------------------------

  /// Compose 8 bytes (B7..B0, big-endian when interpreted as int64) from
  /// 4 registers per [ByteOrder]. Treats the high pair (regs[0], regs[1])
  /// and low pair (regs[2], regs[3]) using the same rule, then orders
  /// the pairs per the high vs low byte convention for that order.
  static Uint8List _bytesFromRegisters4(List<int> regs, ByteOrder order) {
    final hi = _bytesFromRegisters2([regs[0], regs[1]], order);
    final lo = _bytesFromRegisters2([regs[2], regs[3]], order);
    // For abcd / badc the high pair holds the most-significant 4 bytes;
    // for dcba / cdab the order is reversed across pairs.
    switch (order) {
      case ByteOrder.abcd:
      case ByteOrder.badc:
        return Uint8List.fromList([...hi, ...lo]);
      case ByteOrder.dcba:
      case ByteOrder.cdab:
        return Uint8List.fromList([...lo, ...hi]);
    }
  }

  static List<int> _registers4FromBytes(Uint8List bytes, ByteOrder order) {
    Uint8List hi, lo;
    switch (order) {
      case ByteOrder.abcd:
      case ByteOrder.badc:
        hi = bytes.sublist(0, 4);
        lo = bytes.sublist(4, 8);
      case ByteOrder.dcba:
      case ByteOrder.cdab:
        lo = bytes.sublist(0, 4);
        hi = bytes.sublist(4, 8);
    }
    return [
      ..._registers2FromBytes(hi, order),
      ..._registers2FromBytes(lo, order),
    ];
  }

  static int _decodeInt64(List<int> regs, ByteOrder order) =>
      ByteData.view(_bytesFromRegisters4(regs, order).buffer)
          .getInt64(0, Endian.big);

  static int _decodeUint64(List<int> regs, ByteOrder order) =>
      ByteData.view(_bytesFromRegisters4(regs, order).buffer)
          .getUint64(0, Endian.big);

  static double _decodeFloat64(List<int> regs, ByteOrder order) =>
      ByteData.view(_bytesFromRegisters4(regs, order).buffer)
          .getFloat64(0, Endian.big);

  static List<int> _encodeInt64(int value, ByteOrder order) {
    final bd = ByteData(8)..setInt64(0, value, Endian.big);
    return _registers4FromBytes(bd.buffer.asUint8List(), order);
  }

  static List<int> _encodeUint64(int value, ByteOrder order) {
    final bd = ByteData(8)..setUint64(0, value, Endian.big);
    return _registers4FromBytes(bd.buffer.asUint8List(), order);
  }

  static List<int> _encodeFloat64(double value, ByteOrder order) {
    final bd = ByteData(8)..setFloat64(0, value, Endian.big);
    return _registers4FromBytes(bd.buffer.asUint8List(), order);
  }

  // -------------------------------------------------------------------------
  // String — packed two ASCII chars per register, byte-swap option
  // -------------------------------------------------------------------------

  static String _decodeString(
      List<int> regs, ByteOrder order, int byteLength) {
    final bytes = <int>[];
    for (final r in regs) {
      // abcd / cdab → high byte first (network standard char order)
      // dcba / badc → low byte first (some legacy PLCs)
      if (order == ByteOrder.abcd || order == ByteOrder.cdab) {
        bytes.add((r >> 8) & 0xFF);
        bytes.add(r & 0xFF);
      } else {
        bytes.add(r & 0xFF);
        bytes.add((r >> 8) & 0xFF);
      }
    }
    final truncated = bytes.take(byteLength).takeWhile((b) => b != 0).toList();
    return utf8.decode(truncated, allowMalformed: true);
  }

  static List<int> _encodeString(
      String value, ByteOrder order, int registerCount) {
    final encoded = utf8.encode(value);
    final padded = Uint8List(registerCount * 2);
    for (var i = 0; i < encoded.length && i < padded.length; i++) {
      padded[i] = encoded[i];
    }
    final regs = <int>[];
    for (var i = 0; i < registerCount; i++) {
      final hi = padded[i * 2];
      final lo = padded[i * 2 + 1];
      if (order == ByteOrder.abcd || order == ByteOrder.cdab) {
        regs.add(((hi & 0xFF) << 8) | (lo & 0xFF));
      } else {
        regs.add(((lo & 0xFF) << 8) | (hi & 0xFF));
      }
    }
    return regs;
  }

  // -------------------------------------------------------------------------
  // BCD — two BCD digits per byte, little-end nibble ordering
  // -------------------------------------------------------------------------

  /// Decode a single BCD register (4 nibbles, e.g. 0x1234 ↔ 1234).
  static int _decodeBcd(int value) {
    final masked = value & 0xFFFF;
    final d3 = (masked >> 12) & 0xF;
    final d2 = (masked >> 8) & 0xF;
    final d1 = (masked >> 4) & 0xF;
    final d0 = masked & 0xF;
    return d3 * 1000 + d2 * 100 + d1 * 10 + d0;
  }

  /// Encode 0..9999 into a single BCD register.
  static int _encodeBcd(int decimal) {
    final v = decimal % 10000;
    final d3 = (v ~/ 1000) & 0xF;
    final d2 = ((v % 1000) ~/ 100) & 0xF;
    final d1 = ((v % 100) ~/ 10) & 0xF;
    final d0 = (v % 10) & 0xF;
    return (d3 << 12) | (d2 << 8) | (d1 << 4) | d0;
  }
}
