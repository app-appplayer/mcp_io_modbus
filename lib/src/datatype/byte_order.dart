/// Multi-register byte ordering for Modbus values.
///
/// A 32-bit value `[B3, B2, B1, B0]` (MSB first when interpreted as a
/// big-endian integer) is laid out across two 16-bit registers per the
/// vendor convention. The four orderings cover every PLC vendor seen
/// in industrial deployments.
enum ByteOrder {
  /// Big-endian, no swap (network standard). Schneider Modicon often.
  /// Layout: reg0=[B3,B2], reg1=[B1,B0].
  abcd,

  /// Little-endian, full reverse. Allen-Bradley CompactLogix often.
  /// Layout: reg0=[B0,B1], reg1=[B2,B3].
  dcba,

  /// Big-endian byte-swap.
  /// Layout: reg0=[B2,B3], reg1=[B0,B1].
  badc,

  /// Little-endian byte-swap (word-swapped). Siemens Modbus gateway,
  /// WAGO 750 default.
  /// Layout: reg0=[B1,B0], reg1=[B3,B2].
  cdab;
}
