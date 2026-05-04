/// Modbus TCP/RTU adapter for mcp_io.
library;

// Codec
export 'src/modbus_codec.dart';

// Serial-line framing (RTU + ASCII).
export 'src/codec/crc16_modbus.dart';
export 'src/codec/lrc_modbus.dart';
export 'src/codec/rtu_codec.dart';
export 'src/codec/ascii_codec.dart';

// RTU / ASCII byte transport + half-duplex client.
export 'src/transport/modbus_byte_transport.dart';
export 'src/rtu_client.dart';

// Transport
export 'src/modbus_transport.dart';

// Data types + byte order + scaling
export 'src/datatype/byte_order.dart';
export 'src/datatype/converter.dart';
export 'src/datatype/data_type.dart';
export 'src/datatype/scaling.dart';

// Tag mapping
export 'src/tag/bulk_optimizer.dart';
export 'src/tag/tag_definition.dart';
export 'src/tag/tag_registry.dart';

// Adapter
export 'src/modbus_tcp_adapter.dart';
export 'src/modbus_rtu_adapter.dart';

// PLC vendor profile catalog (Siemens / Mitsubishi / Schneider / WAGO /
// Beckhoff / AB / ABB).
export 'src/profiles/plc_profile.dart';
