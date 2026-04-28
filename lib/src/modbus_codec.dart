/// Modbus PDU / MBAP codec (pure logic).
///
/// Reference: Modbus Application Protocol V1.1b3 + Modbus Messaging on TCP/IP V1.0b.
library;

import 'dart:typed_data';

// === Function codes ===

class ModbusFunction {
  static const int readCoils = 0x01;
  static const int readDiscreteInputs = 0x02;
  static const int readHoldingRegisters = 0x03;
  static const int readInputRegisters = 0x04;
  static const int writeSingleCoil = 0x05;
  static const int writeSingleRegister = 0x06;
  static const int writeMultipleCoils = 0x0F;
  static const int writeMultipleRegisters = 0x10;

  /// FC with MSB set = exception response.
  static const int exceptionMask = 0x80;

  const ModbusFunction._();
}

// === Errors ===

class ModbusException implements Exception {
  final int functionCode;
  final int exceptionCode;
  const ModbusException(this.functionCode, this.exceptionCode);

  String get name {
    switch (exceptionCode) {
      case 0x01: return 'ILLEGAL_FUNCTION';
      case 0x02: return 'ILLEGAL_DATA_ADDRESS';
      case 0x03: return 'ILLEGAL_DATA_VALUE';
      case 0x04: return 'SERVER_DEVICE_FAILURE';
      case 0x05: return 'ACKNOWLEDGE';
      case 0x06: return 'SERVER_DEVICE_BUSY';
      case 0x08: return 'MEMORY_PARITY_ERROR';
      case 0x0A: return 'GATEWAY_PATH_UNAVAILABLE';
      case 0x0B: return 'GATEWAY_TARGET_DEVICE_FAILED_TO_RESPOND';
      default: return 'UNKNOWN';
    }
  }

  @override
  String toString() => 'ModbusException(fc=0x${functionCode.toRadixString(16)}, '
      'ex=0x${exceptionCode.toRadixString(16)} $name)';
}

class ModbusProtocolError implements Exception {
  final String message;
  const ModbusProtocolError(this.message);
  @override String toString() => 'ModbusProtocolError: $message';
}

// === MBAP header (Modbus TCP) ===

class MbapHeader {
  /// 0..65535.
  final int transactionId;
  /// Always 0 for Modbus.
  final int protocolId;
  /// Bytes following the length field (includes unitId + PDU).
  final int length;
  /// 0..255.
  final int unitId;

  const MbapHeader({
    required this.transactionId,
    this.protocolId = 0,
    required this.length,
    required this.unitId,
  });

  Uint8List encode() {
    final b = ByteData(7);
    b.setUint16(0, transactionId, Endian.big);
    b.setUint16(2, protocolId, Endian.big);
    b.setUint16(4, length, Endian.big);
    b.setUint8(6, unitId);
    return b.buffer.asUint8List();
  }

  factory MbapHeader.decode(List<int> bytes) {
    if (bytes.length < 7) {
      throw const ModbusProtocolError('MBAP header too short');
    }
    final b = ByteData.sublistView(Uint8List.fromList(bytes));
    return MbapHeader(
      transactionId: b.getUint16(0, Endian.big),
      protocolId: b.getUint16(2, Endian.big),
      length: b.getUint16(4, Endian.big),
      unitId: b.getUint8(6),
    );
  }
}

// === PDU encoders (request) ===

Uint8List encodeReadCoils(int startAddress, int quantity) =>
    _encodeSimpleRead(ModbusFunction.readCoils, startAddress, quantity);

Uint8List encodeReadDiscreteInputs(int startAddress, int quantity) =>
    _encodeSimpleRead(ModbusFunction.readDiscreteInputs, startAddress, quantity);

Uint8List encodeReadHoldingRegisters(int startAddress, int quantity) =>
    _encodeSimpleRead(ModbusFunction.readHoldingRegisters, startAddress, quantity);

Uint8List encodeReadInputRegisters(int startAddress, int quantity) =>
    _encodeSimpleRead(ModbusFunction.readInputRegisters, startAddress, quantity);

Uint8List _encodeSimpleRead(int fc, int addr, int qty) {
  _validateAddress(addr);
  _validateQuantity(qty, min: 1, max: 2000);
  final b = ByteData(5);
  b.setUint8(0, fc);
  b.setUint16(1, addr, Endian.big);
  b.setUint16(3, qty, Endian.big);
  return b.buffer.asUint8List();
}

Uint8List encodeWriteSingleCoil(int address, bool value) {
  _validateAddress(address);
  final b = ByteData(5);
  b.setUint8(0, ModbusFunction.writeSingleCoil);
  b.setUint16(1, address, Endian.big);
  b.setUint16(3, value ? 0xFF00 : 0x0000, Endian.big);
  return b.buffer.asUint8List();
}

Uint8List encodeWriteSingleRegister(int address, int value) {
  _validateAddress(address);
  if (value < 0 || value > 0xFFFF) {
    throw ModbusProtocolError('register value out of range: $value');
  }
  final b = ByteData(5);
  b.setUint8(0, ModbusFunction.writeSingleRegister);
  b.setUint16(1, address, Endian.big);
  b.setUint16(3, value, Endian.big);
  return b.buffer.asUint8List();
}

Uint8List encodeWriteMultipleRegisters(int startAddress, List<int> values) {
  _validateAddress(startAddress);
  _validateQuantity(values.length, min: 1, max: 123);
  final byteCount = values.length * 2;
  final b = ByteData(6 + byteCount);
  b.setUint8(0, ModbusFunction.writeMultipleRegisters);
  b.setUint16(1, startAddress, Endian.big);
  b.setUint16(3, values.length, Endian.big);
  b.setUint8(5, byteCount);
  for (var i = 0; i < values.length; i++) {
    final v = values[i];
    if (v < 0 || v > 0xFFFF) {
      throw ModbusProtocolError('register[$i] out of range: $v');
    }
    b.setUint16(6 + i * 2, v, Endian.big);
  }
  return b.buffer.asUint8List();
}

Uint8List encodeWriteMultipleCoils(int startAddress, List<bool> values) {
  _validateAddress(startAddress);
  _validateQuantity(values.length, min: 1, max: 1968);
  final byteCount = (values.length + 7) ~/ 8;
  final b = ByteData(6 + byteCount);
  b.setUint8(0, ModbusFunction.writeMultipleCoils);
  b.setUint16(1, startAddress, Endian.big);
  b.setUint16(3, values.length, Endian.big);
  b.setUint8(5, byteCount);
  for (var i = 0; i < values.length; i++) {
    if (values[i]) {
      final byteIdx = 6 + (i ~/ 8);
      final bitIdx = i % 8;
      b.setUint8(byteIdx, b.getUint8(byteIdx) | (1 << bitIdx));
    }
  }
  return b.buffer.asUint8List();
}

// === PDU decoders (response) ===

class ReadCoilsResponse {
  final List<bool> values;
  const ReadCoilsResponse(this.values);
}

class ReadRegistersResponse {
  final List<int> registers;
  const ReadRegistersResponse(this.registers);
}

class WriteSingleResponse {
  final int address;
  final int echoValue;
  const WriteSingleResponse({required this.address, required this.echoValue});
}

class WriteMultipleResponse {
  final int startAddress;
  final int quantity;
  const WriteMultipleResponse({required this.startAddress, required this.quantity});
}

/// Throws [ModbusException] when the first PDU byte has the FC exception bit set.
void _checkException(List<int> pdu) {
  if (pdu.isEmpty) throw const ModbusProtocolError('empty PDU');
  final fc = pdu[0];
  if (fc & ModbusFunction.exceptionMask != 0) {
    if (pdu.length < 2) {
      throw const ModbusProtocolError('exception PDU missing code');
    }
    throw ModbusException(fc & 0x7F, pdu[1]);
  }
}

ReadCoilsResponse decodeReadCoils(List<int> pdu, int expectedQuantity) {
  _checkException(pdu);
  if (pdu.length < 2) throw const ModbusProtocolError('read coils too short');
  final byteCount = pdu[1];
  if (pdu.length < 2 + byteCount) {
    throw const ModbusProtocolError('read coils byte count mismatch');
  }
  final bits = <bool>[];
  for (var i = 0; i < expectedQuantity; i++) {
    final byteIdx = 2 + (i ~/ 8);
    final bitIdx = i % 8;
    bits.add((pdu[byteIdx] >> bitIdx) & 0x01 == 1);
  }
  return ReadCoilsResponse(bits);
}

ReadRegistersResponse decodeReadRegisters(List<int> pdu) {
  _checkException(pdu);
  if (pdu.length < 2) throw const ModbusProtocolError('read registers too short');
  final byteCount = pdu[1];
  if (byteCount % 2 != 0) {
    throw const ModbusProtocolError('read registers byte count odd');
  }
  if (pdu.length < 2 + byteCount) {
    throw const ModbusProtocolError('read registers byte count mismatch');
  }
  final b = ByteData.sublistView(Uint8List.fromList(pdu));
  final regs = <int>[];
  for (var i = 0; i < byteCount ~/ 2; i++) {
    regs.add(b.getUint16(2 + i * 2, Endian.big));
  }
  return ReadRegistersResponse(regs);
}

WriteSingleResponse decodeWriteSingle(List<int> pdu) {
  _checkException(pdu);
  if (pdu.length < 5) throw const ModbusProtocolError('write single too short');
  final b = ByteData.sublistView(Uint8List.fromList(pdu));
  return WriteSingleResponse(
    address: b.getUint16(1, Endian.big),
    echoValue: b.getUint16(3, Endian.big),
  );
}

WriteMultipleResponse decodeWriteMultiple(List<int> pdu) {
  _checkException(pdu);
  if (pdu.length < 5) throw const ModbusProtocolError('write multiple too short');
  final b = ByteData.sublistView(Uint8List.fromList(pdu));
  return WriteMultipleResponse(
    startAddress: b.getUint16(1, Endian.big),
    quantity: b.getUint16(3, Endian.big),
  );
}

// === Helpers ===

void _validateAddress(int addr) {
  if (addr < 0 || addr > 0xFFFF) {
    throw ModbusProtocolError('address out of range: $addr');
  }
}

void _validateQuantity(int qty, {required int min, required int max}) {
  if (qty < min || qty > max) {
    throw ModbusProtocolError('quantity out of range ($min..$max): $qty');
  }
}

/// Build a complete Modbus TCP ADU (MBAP header + PDU).
Uint8List frameTcpAdu({
  required int transactionId,
  required int unitId,
  required Uint8List pdu,
}) {
  final header = MbapHeader(
    transactionId: transactionId,
    // unitId + PDU bytes.
    length: 1 + pdu.length,
    unitId: unitId,
  ).encode();
  return Uint8List.fromList([...header, ...pdu]);
}

/// Extract the PDU from a received Modbus TCP ADU.
/// Validates MBAP header, returns (transactionId, unitId, pdu).
({int transactionId, int unitId, List<int> pdu}) parseTcpAdu(List<int> frame) {
  final header = MbapHeader.decode(frame);
  if (header.protocolId != 0) {
    throw ModbusProtocolError('unexpected protocolId: ${header.protocolId}');
  }
  if (frame.length < 7 + (header.length - 1)) {
    throw const ModbusProtocolError('frame shorter than declared MBAP length');
  }
  final pdu = frame.sublist(7, 7 + (header.length - 1));
  return (
    transactionId: header.transactionId,
    unitId: header.unitId,
    pdu: pdu,
  );
}
