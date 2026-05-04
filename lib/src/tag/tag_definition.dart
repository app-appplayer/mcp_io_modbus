import '../datatype/byte_order.dart';
import '../datatype/data_type.dart';
import '../datatype/scaling.dart';

/// Modbus address area.
enum ModbusArea {
  /// FC01 / FC05 / FC15 — single bit, RW.
  coil,

  /// FC02 — single bit, RO.
  discrete,

  /// FC03 / FC06 / FC16 — 16-bit register, RW.
  holding,

  /// FC04 — 16-bit register, RO.
  input;

  bool get isBitArea =>
      this == ModbusArea.coil || this == ModbusArea.discrete;

  /// FC for read on this area.
  int get readFunctionCode {
    switch (this) {
      case ModbusArea.coil:
        return 0x01;
      case ModbusArea.discrete:
        return 0x02;
      case ModbusArea.holding:
        return 0x03;
      case ModbusArea.input:
        return 0x04;
    }
  }
}

/// Access mode for a tag.
enum TagAccess {
  /// Read-only.
  ro,

  /// Read-write.
  rw,

  /// Write-only (rare; some control registers).
  wo;

  bool get isReadable => this != TagAccess.wo;
  bool get isWritable => this != TagAccess.ro;
}

/// Industrial PLC tag — semantic mapping over a Modbus address.
///
class TagDefinition {
  const TagDefinition({
    required this.name,
    required this.area,
    required this.offset,
    required this.dataType,
    this.byteOrder = ByteOrder.abcd,
    this.scaling,
    this.unit,
    this.access = TagAccess.rw,
    this.stringLength,
    this.description,
  }) : assert(
          dataType != ModbusDataType.string || stringLength != null,
          'stringLength required for ModbusDataType.string',
        );

  /// Caller-defined identifier (e.g. `temp_zone1`).
  final String name;

  /// Which Modbus address area this tag lives in.
  final ModbusArea area;

  /// 1-based register address (e.g. `40001` for the first holding
  /// register, mapped to coil/discrete/holding/input internally as a
  /// 0-based offset by the codec).
  ///
  /// Industrial convention: 40001 = first holding register, 30001 = first
  /// input, 10001 = first discrete, 00001 = first coil.
  final int offset;

  final ModbusDataType dataType;
  final ByteOrder byteOrder;
  final Scaling? scaling;
  final String? unit;
  final TagAccess access;

  /// Required for [ModbusDataType.string]. Number of registers reserved
  /// (string byte length = stringLength × 2).
  final int? stringLength;

  /// Human-readable description (optional).
  final String? description;

  /// Number of 16-bit registers / bits this tag spans.
  int get registerCount {
    if (dataType == ModbusDataType.string) return stringLength!;
    return dataType.registerCount;
  }

  /// 0-based register address inside the area (offset adjusted by area
  /// convention — strips the leading 1 thousands digit).
  int get baseAddress {
    if (offset >= 40001) return offset - 40001;
    if (offset >= 30001) return offset - 30001;
    if (offset >= 10001) return offset - 10001;
    if (offset >= 1) return offset - 1;
    return offset;
  }

  /// Last (inclusive) 0-based register / bit index this tag occupies.
  int get endAddress => baseAddress + registerCount - 1;

  Map<String, dynamic> toJson() => {
        'name': name,
        'area': area.name,
        'offset': offset,
        'dataType': dataType.name,
        'byteOrder': byteOrder.name,
        if (scaling != null) 'scaling': scaling!.toMap(),
        if (unit != null) 'unit': unit,
        'access': access.name,
        if (stringLength != null) 'stringLength': stringLength,
        if (description != null) 'description': description,
      };
}
