import 'package:mcp_bundle/mcp_bundle.dart';

import '../modbus_codec.dart';

/// Translates [ModbusException] / [ModbusProtocolError] into canonical
/// [IoError] codes (transport / protocol / device / quota categories).
class ExceptionToIoError {
  ExceptionToIoError._();

  /// Convert a Modbus exception to an [IoError].
  static IoError fromModbusException(
    ModbusException e, {
    DateTime? timestamp,
  }) {
    final ts = timestamp ?? DateTime.now();
    switch (e.exceptionCode) {
      case 0x01:
        return IoError(
          code: 'protocol.illegal_function',
          message: 'Modbus exception: ILLEGAL_FUNCTION',
          timestamp: ts,
        );
      case 0x02:
        return IoError(
          code: 'protocol.illegal_address',
          message: 'Modbus exception: ILLEGAL_DATA_ADDRESS',
          timestamp: ts,
        );
      case 0x03:
        return IoError(
          code: 'protocol.illegal_value',
          message: 'Modbus exception: ILLEGAL_DATA_VALUE',
          timestamp: ts,
        );
      case 0x04:
        return IoError(
          code: 'device.failure',
          message: 'Modbus exception: SERVER_DEVICE_FAILURE',
          timestamp: ts,
        );
      case 0x05:
        return IoError(
          code: 'device.busy_ack',
          message: 'Modbus exception: ACKNOWLEDGE (long-running)',
          timestamp: ts,
        );
      case 0x06:
        return IoError(
          code: 'device.busy',
          message: 'Modbus exception: SERVER_DEVICE_BUSY',
          timestamp: ts,
        );
      case 0x08:
        return IoError(
          code: 'device.memory_parity',
          message: 'Modbus exception: MEMORY_PARITY_ERROR',
          timestamp: ts,
        );
      case 0x0A:
        return IoError(
          code: 'gateway.path_unavailable',
          message: 'Modbus exception: GATEWAY_PATH_UNAVAILABLE',
          timestamp: ts,
        );
      case 0x0B:
        return IoError(
          code: 'gateway.target_failed',
          message: 'Modbus exception: GATEWAY_TARGET_FAILED',
          timestamp: ts,
        );
      default:
        return IoError(
          code: 'protocol.unknown',
          message:
              'Modbus exception (code=0x${e.exceptionCode.toRadixString(16)}, fc=0x${e.functionCode.toRadixString(16)})',
          timestamp: ts,
        );
    }
  }

  /// Convert a [ModbusProtocolError] (frame / decoding error).
  static IoError fromProtocolError(
    ModbusProtocolError e, {
    DateTime? timestamp,
  }) {
    return IoError(
      code: 'protocol.malformed',
      message: 'Modbus protocol: ${e.message}',
      timestamp: timestamp ?? DateTime.now(),
    );
  }

  /// Convert a generic dart error caught around a Modbus call.
  /// Falls back to `exec.failed` when the type is unrecognised.
  static IoError fromAny(Object error, {DateTime? timestamp}) {
    if (error is ModbusException) return fromModbusException(error, timestamp: timestamp);
    if (error is ModbusProtocolError) {
      return fromProtocolError(error, timestamp: timestamp);
    }
    return IoError(
      code: 'exec.failed',
      message: '$error',
      timestamp: timestamp ?? DateTime.now(),
    );
  }
}
