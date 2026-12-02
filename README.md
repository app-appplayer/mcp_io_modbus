# mcp_io_modbus

Modbus adapter for [`mcp_io`](https://pub.dev/packages/mcp_io) — full
Modbus TCP / RTU / ASCII over a single 4-Primitive surface, with
industrial PLC mappings and a vendor profile catalog.

## Capability matrix

| Area | Support |
|---|---|
| Wire | TCP (MBAP), RTU (CRC-16), ASCII (LRC), RTU-over-TCP gateway |
| Function codes | FC01-06, FC15, FC16 + exception responses 0x01..0x0B |
| Data types | BOOL, INT16/UINT16, INT32/UINT32, INT64/UINT64, FLOAT32, FLOAT64, STRING, BCD |
| Byte order | ABCD / DCBA / BADC / CDAB (full matrix) |
| Tag mapping | `TagDefinition` (name → area + offset + dataType + byteOrder + scaling + unit + access) |
| Bulk read | Adjacent registers auto-coalesced (≤ 125 register/call) |
| Subscribe | Polling (interval / change-of-value) |
| Vendor catalog | Siemens S7 · Mitsubishi MELSEC · Schneider Modicon · WAGO 750 · Beckhoff TwinCAT · Rockwell ControlLogix · ABB AC500 |

## Modbus TCP

```dart
import 'package:mcp_bundle/mcp_bundle.dart';
import 'package:mcp_io_modbus/mcp_io_modbus.dart';

Future<void> main() async {
  final adapter = ModbusTcpAdapter(
    deviceId: 'plc-1',
    unitId: 1,
    transport: TcpModbusTransport(host: 'plc.local', port: 502),
  );
  adapter.tags.register(const TagDefinition(
    name: 'temperature',
    area: ModbusArea.holding,
    offset: 1001,
    dataType: ModbusDataType.float32,
    byteOrder: ByteOrder.cdab,
    unit: '°C',
  ));
  await adapter.connect();

  final r = await adapter.read(const ReadSpec(targets: ['/tag/temperature']));
  final celsius = r.items.first.envelope?.payload.value;
}
```

## Modbus RTU / ASCII

`ModbusRtuClient` mirrors the half-duplex serial-line semantics over
any `ModbusByteTransport`. `ModbusRtuAdapter` exposes the same
4-Primitive surface as the TCP adapter (capabilities, tag mapping,
bulk read, polling) — only the wire framing differs.

```dart
import 'package:mcp_io_modbus/mcp_io_modbus.dart';
import 'package:mcp_io_modbus/io.dart'; // TcpModbusByteTransport

// Option A — Modbus RTU over a TCP gateway (Moxa NPort, ICP DAS, ...).
ModbusRtuAdapter rtuOverGateway() {
  final transport = TcpModbusByteTransport(host: '10.1.2.3', port: 502);
  final client = ModbusRtuClient(transport: transport);
  return ModbusRtuAdapter(deviceId: 'plc-2', unitId: 1, client: client);
}

// Option B — Modbus RTU over a real serial port: bridge a SerialTransport
// from `mcp_io_serial` into a ModbusByteTransport (a few-line adapter).
```

## PLC vendor profiles

Pre-built profiles bundle a vendor's default byte order, named
memory-area resolver (Mitsubishi `D{n}` / `M{n}` / Schneider
`%MW{n}` / ...), and helpers:

```dart
import 'package:mcp_io_modbus/mcp_io_modbus.dart';

void registerFlowRate(ModbusTcpAdapter adapter) {
  final profile = ModbusPlcProfiles.mitsubishiMelsec;
  adapter.tags.register(buildTagFromNamedAddress(
    profile: profile,
    tagName: 'flowRate',
    namedAddress: 'D100',
    dataType: ModbusDataType.float32,
  )!);
  // Profile's default BADC byte order is applied automatically.
}
```

Heuristic vendor matching:
`ModbusPlcProfiles.fromVendorString('Siemens S7-1500')` →
`siemensS7` profile.

## Learn more

- **Samples** — runnable examples: [github.com/makemind-academy](https://github.com/makemind-academy)
- **Lessons** — step-by-step courses: [academy.makemind.dev](https://academy.makemind.dev)
- **Magazine** — articles and case studies: [makemind.dev](https://makemind.dev)

## License

MIT — see [LICENSE](LICENSE).
