/// Modbus tag data type. Drives register count + bytewise interpretation
/// in [DataTypeConverter].
enum ModbusDataType {
  /// Single coil / discrete input — bit (0/1).
  bool_,

  /// 16-bit signed integer (1 register).
  int16,

  /// 16-bit unsigned integer (1 register).
  uint16,

  /// 32-bit signed integer (2 registers).
  int32,

  /// 32-bit unsigned integer (2 registers).
  uint32,

  /// 64-bit signed integer (4 registers).
  int64,

  /// 64-bit unsigned integer (4 registers).
  uint64,

  /// IEEE 754 single precision float (2 registers).
  float32,

  /// IEEE 754 double precision float (4 registers).
  float64,

  /// ASCII / UTF-8 packed string (length declared per Tag).
  string,

  /// Binary-coded decimal (1+ registers, 4 bits per nibble).
  bcd;

  /// Number of 16-bit registers required to represent this type.
  ///
  /// For [ModbusDataType.string] callers must specify length explicitly
  /// since strings are variable-sized; this getter returns 0 for that
  /// case and `TagDefinition.registerCount` resolves it via length.
  int get registerCount {
    switch (this) {
      case ModbusDataType.bool_:
      case ModbusDataType.int16:
      case ModbusDataType.uint16:
      case ModbusDataType.bcd:
        return 1;
      case ModbusDataType.int32:
      case ModbusDataType.uint32:
      case ModbusDataType.float32:
        return 2;
      case ModbusDataType.int64:
      case ModbusDataType.uint64:
      case ModbusDataType.float64:
        return 4;
      case ModbusDataType.string:
        return 0;
    }
  }

  /// Whether this type is a single-bit boolean addressed by coil/discrete
  /// FCs (FC01/FC02/FC05/FC15) rather than register FCs.
  bool get isBitType => this == ModbusDataType.bool_;
}
