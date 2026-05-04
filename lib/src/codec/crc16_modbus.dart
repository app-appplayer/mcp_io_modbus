/// CRC-16 used by Modbus RTU framing.
///
/// Polynomial 0xA001 (reflected 0x8005), initial value 0xFFFF, no
/// final XOR, no input/output reflection beyond what the polynomial
/// captures (which is mathematically equivalent to processing each byte
/// least-significant-bit first against polynomial 0x8005 — the form
/// most often shown in spec tables).
///
/// The result is **little-endian** on the wire — Modbus appends
/// `[crc & 0xFF, (crc >> 8) & 0xFF]`.
library;

/// Compute the CRC-16/Modbus checksum of [bytes].
///
/// Returned value is in the range 0..0xFFFF. Splitting on the wire:
/// `lo = crc & 0xFF`, `hi = (crc >> 8) & 0xFF`, sent in that order.
int crc16Modbus(List<int> bytes) {
  var crc = 0xFFFF;
  for (final b in bytes) {
    crc ^= b & 0xFF;
    for (var i = 0; i < 8; i++) {
      if ((crc & 0x0001) != 0) {
        crc = (crc >> 1) ^ 0xA001;
      } else {
        crc >>= 1;
      }
    }
  }
  return crc & 0xFFFF;
}
