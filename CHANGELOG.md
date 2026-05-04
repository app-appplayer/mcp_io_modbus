## [0.2.0] - 2026-05-04

- Industrial production depth — RTU + ASCII serial framing (CRC-16 / LRC),
  RTU-over-TCP gateway, FC02 / FC04 added.
- Industrial data-type conversion — INT / UINT / FLOAT 16/32/64 + STRING
  with byte-order matrix and scaling helpers.
- Tag mapping registry with bulk-read optimizer.
- PLC vendor profile catalog (Siemens / Mitsubishi / Schneider / WAGO /
  Beckhoff / AB / ABB).

## [0.1.0] - 2026-04-28 - Initial Release

### Added
- Modbus TCP / RTU codec, transport, and adapter for mcp_io.
- Function code support: FC01, FC03, FC05, FC06, FC15, FC16.
- Implements the mcp_io 4-Primitive Contract.
