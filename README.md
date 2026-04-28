# MCP IO Modbus

Modbus TCP / RTU adapter for [`mcp_io`](https://pub.dev/packages/mcp_io). Implements the 4-Primitive Contract with FC01 / FC03 / FC05 / FC06 / FC15 / FC16 support.

```dart
import 'package:mcp_io_modbus/mcp_io_modbus.dart';

final adapter = ModbusTcpAdapter(ModbusTcpTransport(host: 'plc.local', port: 502));
registry.register('plc', adapter);
```

## License

MIT — see [LICENSE](LICENSE).
