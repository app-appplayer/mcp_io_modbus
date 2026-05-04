/// Longitudinal Redundancy Check (LRC) used by Modbus ASCII framing.
///
/// LRC is the two's-complement of the unsigned 8-bit sum of every byte
/// in the message (slave address + function code + data). The result
/// is the trailing checksum byte on the wire.
library;

/// Compute the Modbus LRC of [bytes]. Returns 0..0xFF.
int lrcModbus(List<int> bytes) {
  var sum = 0;
  for (final b in bytes) {
    sum = (sum + (b & 0xFF)) & 0xFF;
  }
  return ((-sum) & 0xFF);
}
