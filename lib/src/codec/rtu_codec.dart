/// Modbus RTU frame codec.
///
/// Wire layout:
///   [slaveAddress (1)] [functionCode (1)] [data (N)] [CRC LE (2)]
///
/// The slave address + function code + data section is the **ADU**
/// minus the trailing CRC. `crc16Modbus` is computed over those bytes
/// and appended low-byte-first.
///
/// Inter-frame silence (≥ 3.5 character times) is a **transport-level**
/// concern — this codec only deals with the frame bytes themselves.
library;

import 'dart:typed_data';

import 'crc16_modbus.dart';

class ModbusRtuFrameError implements Exception {
  final String message;
  const ModbusRtuFrameError(this.message);
  @override
  String toString() => 'ModbusRtuFrameError: $message';
}

/// One decoded RTU frame.
class ModbusRtuFrame {
  final int slaveAddress;
  final int functionCode;
  final Uint8List data;

  const ModbusRtuFrame({
    required this.slaveAddress,
    required this.functionCode,
    required this.data,
  });

  bool get isException => (functionCode & 0x80) != 0;
  int get exceptionCode => isException ? data[0] : 0;
  int get baseFunctionCode => functionCode & 0x7F;
}

class ModbusRtuCodec {
  ModbusRtuCodec._();

  /// Encode a frame: address + function + data + CRC (LE).
  static Uint8List encode({
    required int slaveAddress,
    required int functionCode,
    List<int> data = const [],
  }) {
    if (slaveAddress < 0 || slaveAddress > 247) {
      throw ModbusRtuFrameError('slave address out of range: $slaveAddress');
    }
    if (functionCode < 0 || functionCode > 0xFF) {
      throw ModbusRtuFrameError('function code out of range: $functionCode');
    }
    final body = [slaveAddress & 0xFF, functionCode & 0xFF, ...data];
    final crc = crc16Modbus(body);
    final out = Uint8List(body.length + 2);
    out.setAll(0, body);
    out[body.length] = crc & 0xFF;
    out[body.length + 1] = (crc >> 8) & 0xFF;
    return out;
  }

  /// Decode the supplied bytes as one RTU frame. Throws when the CRC
  /// fails or the frame is too short to contain a header + CRC.
  static ModbusRtuFrame decode(List<int> frame) {
    if (frame.length < 4) {
      throw ModbusRtuFrameError('frame too short: ${frame.length}');
    }
    final body = frame.sublist(0, frame.length - 2);
    final lo = frame[frame.length - 2];
    final hi = frame[frame.length - 1];
    final receivedCrc = lo | (hi << 8);
    final expectedCrc = crc16Modbus(body);
    if (receivedCrc != expectedCrc) {
      throw ModbusRtuFrameError(
        'CRC mismatch — expected 0x${expectedCrc.toRadixString(16)}, '
        'got 0x${receivedCrc.toRadixString(16)}',
      );
    }
    return ModbusRtuFrame(
      slaveAddress: body[0],
      functionCode: body[1],
      data: Uint8List.fromList(body.sublist(2)),
    );
  }
}
