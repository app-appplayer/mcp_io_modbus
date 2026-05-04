/// Vendor-specific PLC profile for Modbus.
///
/// Each profile bundles three things that vary across PLC families:
///
/// 1. **Default byte order** for multi-register types (FLOAT/DINT) —
///    Siemens defaults to ABCD; many Asian and legacy controllers use
///    BADC; Schneider Modicon often CDAB.
/// 2. **Named memory areas** — Mitsubishi `D100`/`M50` and Schneider
///    `%MW100`/`%MX0.5` map onto standard Modbus areas (holding/coil).
///    [resolveNamedAddress] translates a vendor identifier into a
///    `(area, address)` pair.
/// 3. **Standard tag presets** — common system registers (PLC mode,
///    fault status, scan time) pre-defined for plug-and-play
///    monitoring. Consumers register the subset they care about with
///    `adapter.tags.register(profile.standardTags[name])`.
library;

import '../datatype/byte_order.dart';
import '../datatype/data_type.dart';
import '../tag/tag_definition.dart';

/// Outcome of [ModbusPlcProfile.resolveNamedAddress].
class ModbusNamedAddress {
  final ModbusArea area;
  final int offset;
  const ModbusNamedAddress({required this.area, required this.offset});

  @override
  String toString() => '${area.name}/$offset';
}

class ModbusPlcProfile {
  final String vendor;
  final String family;

  /// Default byte order for FLOAT/DINT registers when the host does
  /// not specify one. Many vendors document a preferred default.
  final ByteOrder defaultByteOrder;

  /// Convenience presets — populate `adapter.tags` from a curated set
  /// of system registers.
  final Map<String, TagDefinition> standardTags;

  /// Vendor-specific named-address resolver — `null` for vendors that
  /// expose only raw `coil/{addr}` / `holding/{addr}` URIs.
  final ModbusNamedAddress? Function(String name)? namedAddressResolver;

  const ModbusPlcProfile({
    required this.vendor,
    required this.family,
    required this.defaultByteOrder,
    this.standardTags = const {},
    this.namedAddressResolver,
  });

  /// Convenience accessor — null when the profile or the supplied name
  /// can't be resolved.
  ModbusNamedAddress? resolveNamedAddress(String name) =>
      namedAddressResolver?.call(name);
}

/// Pre-built profiles for common PLCs that expose a Modbus interface.
class ModbusPlcProfiles {
  ModbusPlcProfiles._();

  /// Siemens S7-1200/1500 — typically reachable via a Modbus TCP server
  /// instruction (`MB_SERVER`) mapping S7 DB blocks onto holding /
  /// coil areas. The S7 native float order is ABCD.
  static final ModbusPlcProfile siemensS7 = ModbusPlcProfile(
    vendor: 'Siemens',
    family: 'S7-1200/1500',
    defaultByteOrder: ByteOrder.abcd,
    standardTags: {},
  );

  /// Mitsubishi MELSEC iQ-R / FX5. Memory areas:
  ///   D{n}  — Data register      → holding register
  ///   M{n}  — Internal relay     → coil
  ///   Y{n}  — Output             → coil
  ///   X{n}  — Input              → discrete input
  ///   R{n}  — File register      → holding register (offset by 32768)
  ///
  /// Default float order on MELSEC is BADC (little-endian word order
  /// inside a 32-bit float).
  static final ModbusPlcProfile mitsubishiMelsec = ModbusPlcProfile(
    vendor: 'Mitsubishi',
    family: 'MELSEC iQ-R / FX5',
    defaultByteOrder: ByteOrder.badc,
    namedAddressResolver: _melsecResolver,
  );

  /// Schneider Modicon (Quantum, M340, M580) — original Modbus inventor.
  /// `%MW{n}` (memory words) → holding registers; `%M{n}` (memory bits)
  /// → coils. Default float order on Modicon is CDAB (big-endian byte
  /// order, swapped word order).
  static final ModbusPlcProfile schneiderModicon = ModbusPlcProfile(
    vendor: 'Schneider Electric',
    family: 'Modicon Quantum / M340 / M580',
    defaultByteOrder: ByteOrder.cdab,
    namedAddressResolver: _schneiderResolver,
  );

  /// WAGO 750-series fieldbus coupler (750-352 / 750-362 etc.). Process
  /// image:
  ///   coils 0x0000+    — digital outputs (PFC mode)
  ///   discrete 0x0000+ — digital inputs
  ///   holding 0x0000+  — analog outputs
  ///   input 0x0000+    — analog inputs
  /// Float order: ABCD by default.
  static final ModbusPlcProfile wago750 = ModbusPlcProfile(
    vendor: 'WAGO',
    family: '750 fieldbus coupler',
    defaultByteOrder: ByteOrder.abcd,
  );

  /// Beckhoff TwinCAT — Modbus TCP server module exposes ADS process
  /// image. Default ABCD; Beckhoff PCs natively run little-endian.
  static final ModbusPlcProfile beckhoffTwincat = ModbusPlcProfile(
    vendor: 'Beckhoff',
    family: 'TwinCAT Modbus TCP',
    defaultByteOrder: ByteOrder.abcd,
  );

  /// Allen-Bradley ControlLogix — does **not** speak Modbus natively;
  /// most deployments add a ProSoft / Anybus / HMS gateway. Float order
  /// is gateway-configurable (commonly BADC on Anybus). This profile
  /// is a starting point; integrators should override
  /// `defaultByteOrder` per gateway.
  static final ModbusPlcProfile allenBradley = ModbusPlcProfile(
    vendor: 'Rockwell',
    family: 'ControlLogix via gateway',
    defaultByteOrder: ByteOrder.badc,
  );

  /// ABB AC500 — Modbus TCP via CM57x6 / CM5790 modules. Default ABCD.
  static final ModbusPlcProfile abbAc500 = ModbusPlcProfile(
    vendor: 'ABB',
    family: 'AC500',
    defaultByteOrder: ByteOrder.abcd,
  );

  /// Heuristic — pick a profile from a vendor / model string fragment.
  /// Returns `null` when no rule matches.
  static ModbusPlcProfile? fromVendorString(String vendor) {
    final s = vendor.toUpperCase();
    if (s.contains('SIEMENS') || s.contains('S7-1') || s.contains('S7-2')) {
      return siemensS7;
    }
    if (s.contains('MITSUBISHI') || s.contains('MELSEC')) {
      return mitsubishiMelsec;
    }
    if (s.contains('SCHNEIDER') || s.contains('MODICON') ||
        s.contains('QUANTUM') || s.contains('M340') || s.contains('M580')) {
      return schneiderModicon;
    }
    if (s.contains('WAGO')) return wago750;
    if (s.contains('BECKHOFF') || s.contains('TWINCAT')) {
      return beckhoffTwincat;
    }
    if (s.contains('ALLEN-BRADLEY') || s.contains('ROCKWELL') ||
        s.contains('CONTROLLOGIX') || s.contains('PROSOFT')) {
      return allenBradley;
    }
    if (s.contains('ABB') || s.contains('AC500')) return abbAc500;
    return null;
  }

  // === Internal resolvers ===

  static ModbusNamedAddress? _melsecResolver(String name) {
    if (name.length < 2) return null;
    final prefix = name[0].toUpperCase();
    final rest = name.substring(1);
    final addr = int.tryParse(rest);
    if (addr == null || addr < 0) return null;
    switch (prefix) {
      case 'D':
        return ModbusNamedAddress(area: ModbusArea.holding, offset: addr);
      case 'M':
      case 'Y':
        return ModbusNamedAddress(area: ModbusArea.coil, offset: addr);
      case 'X':
        return ModbusNamedAddress(area: ModbusArea.discrete, offset: addr);
      case 'R':
        // File register — offset by 32768 in MELSEC iQ-R Modbus mapping.
        return ModbusNamedAddress(
          area: ModbusArea.holding, offset: 32768 + addr,
        );
      default:
        return null;
    }
  }

  static ModbusNamedAddress? _schneiderResolver(String name) {
    final upper = name.toUpperCase();
    // %MW{n} → holding/{n}.
    if (upper.startsWith('%MW')) {
      final addr = int.tryParse(upper.substring(3));
      if (addr == null) return null;
      return ModbusNamedAddress(area: ModbusArea.holding, offset: addr);
    }
    // %M{n} → coil/{n}. Must be checked AFTER %MW.
    if (upper.startsWith('%M')) {
      final addr = int.tryParse(upper.substring(2));
      if (addr == null) return null;
      return ModbusNamedAddress(area: ModbusArea.coil, offset: addr);
    }
    // %I{n} → discrete/{n} (digital input).
    if (upper.startsWith('%I')) {
      final addr = int.tryParse(upper.substring(2));
      if (addr == null) return null;
      return ModbusNamedAddress(area: ModbusArea.discrete, offset: addr);
    }
    // %Q{n} → coil/{n} (output).
    if (upper.startsWith('%Q')) {
      final addr = int.tryParse(upper.substring(2));
      if (addr == null) return null;
      return ModbusNamedAddress(area: ModbusArea.coil, offset: addr);
    }
    return null;
  }
}

/// Helper to build a [TagDefinition] from a Mitsubishi / Schneider
/// named address using a profile's resolver.
TagDefinition? buildTagFromNamedAddress({
  required ModbusPlcProfile profile,
  required String tagName,
  required String namedAddress,
  required ModbusDataType dataType,
  ByteOrder? byteOrder,
  String? unit,
  TagAccess access = TagAccess.rw,
}) {
  final resolved = profile.resolveNamedAddress(namedAddress);
  if (resolved == null) return null;
  return TagDefinition(
    name: tagName,
    area: resolved.area,
    offset: resolved.offset,
    dataType: dataType,
    byteOrder: byteOrder ?? profile.defaultByteOrder,
    unit: unit,
    access: access,
  );
}
