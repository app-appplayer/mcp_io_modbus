/// Modbus ASCII frame codec.
///
/// Wire layout:
///   ':' (0x3A) + ascii-hex(address) + ascii-hex(function) +
///   ascii-hex(data...) + ascii-hex(LRC) + CR LF (0x0D 0x0A)
///
/// Each binary byte is encoded as **two** uppercase hex characters.
/// The LRC is computed over the binary form of address + function +
/// data (NOT the hex-encoded form), then itself hex-encoded.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'lrc_modbus.dart';

class ModbusAsciiFrameError implements Exception {
  final String message;
  const ModbusAsciiFrameError(this.message);
  @override
  String toString() => 'ModbusAsciiFrameError: $message';
}

/// One decoded ASCII frame.
class ModbusAsciiFrame {
  final int slaveAddress;
  final int functionCode;
  final Uint8List data;

  const ModbusAsciiFrame({
    required this.slaveAddress,
    required this.functionCode,
    required this.data,
  });

  bool get isException => (functionCode & 0x80) != 0;
  int get exceptionCode => isException ? data[0] : 0;
}

class ModbusAsciiCodec {
  ModbusAsciiCodec._();

  /// Encode a frame to its ASCII wire bytes.
  static Uint8List encode({
    required int slaveAddress,
    required int functionCode,
    List<int> data = const [],
  }) {
    if (slaveAddress < 0 || slaveAddress > 247) {
      throw ModbusAsciiFrameError('slave address out of range: $slaveAddress');
    }
    final body = [slaveAddress & 0xFF, functionCode & 0xFF, ...data];
    final lrc = lrcModbus(body);
    final hex = StringBuffer(':');
    for (final b in body) {
      hex.write(_hex2(b));
    }
    hex.write(_hex2(lrc));
    hex.write('\r\n');
    return Uint8List.fromList(ascii.encode(hex.toString()));
  }

  /// Decode the supplied bytes as one ASCII frame. Throws when the
  /// frame is malformed or the LRC fails.
  static ModbusAsciiFrame decode(List<int> frame) {
    if (frame.length < 9) {
      throw ModbusAsciiFrameError('frame too short: ${frame.length}');
    }
    final str = ascii.decode(frame, allowInvalid: true);
    if (!str.startsWith(':')) {
      throw const ModbusAsciiFrameError('frame does not start with ":"');
    }
    if (!str.endsWith('\r\n')) {
      throw const ModbusAsciiFrameError('frame does not end with CRLF');
    }
    final hexBody = str.substring(1, str.length - 2);
    if (hexBody.length.isOdd) {
      throw const ModbusAsciiFrameError('hex body has odd length');
    }
    final bytes = <int>[];
    for (var i = 0; i < hexBody.length; i += 2) {
      final hi = _decodeHexChar(hexBody.codeUnitAt(i));
      final lo = _decodeHexChar(hexBody.codeUnitAt(i + 1));
      bytes.add((hi << 4) | lo);
    }
    if (bytes.length < 3) {
      // address + function + LRC minimum.
      throw const ModbusAsciiFrameError('decoded body too short');
    }
    final lrcRx = bytes.last;
    final body = bytes.sublist(0, bytes.length - 1);
    final lrcCalc = lrcModbus(body);
    if (lrcRx != lrcCalc) {
      throw ModbusAsciiFrameError(
        'LRC mismatch — expected 0x${lrcCalc.toRadixString(16)}, '
        'got 0x${lrcRx.toRadixString(16)}',
      );
    }
    return ModbusAsciiFrame(
      slaveAddress: body[0],
      functionCode: body[1],
      data: Uint8List.fromList(body.sublist(2)),
    );
  }

  static String _hex2(int b) {
    final s = (b & 0xFF).toRadixString(16).toUpperCase();
    return s.length == 1 ? '0$s' : s;
  }

  static int _decodeHexChar(int code) {
    if (code >= 0x30 && code <= 0x39) return code - 0x30;
    if (code >= 0x41 && code <= 0x46) return code - 0x41 + 10;
    if (code >= 0x61 && code <= 0x66) return code - 0x61 + 10;
    throw ModbusAsciiFrameError(
      'invalid hex character: 0x${code.toRadixString(16)}',
    );
  }
}
