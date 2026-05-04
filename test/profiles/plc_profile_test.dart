import 'package:mcp_io_modbus/mcp_io_modbus.dart';
import 'package:test/test.dart';

void main() {
  group('Default byte orders per vendor', () {
    test('TC-PLC-001 Siemens S7 defaults to ABCD', () {
      expect(ModbusPlcProfiles.siemensS7.defaultByteOrder, ByteOrder.abcd);
    });

    test('TC-PLC-002 Mitsubishi MELSEC defaults to BADC', () {
      expect(
        ModbusPlcProfiles.mitsubishiMelsec.defaultByteOrder,
        ByteOrder.badc,
      );
    });

    test('TC-PLC-003 Schneider Modicon defaults to CDAB', () {
      expect(
        ModbusPlcProfiles.schneiderModicon.defaultByteOrder,
        ByteOrder.cdab,
      );
    });

    test('TC-PLC-004 WAGO 750 / Beckhoff / ABB default to ABCD', () {
      expect(ModbusPlcProfiles.wago750.defaultByteOrder, ByteOrder.abcd);
      expect(
        ModbusPlcProfiles.beckhoffTwincat.defaultByteOrder,
        ByteOrder.abcd,
      );
      expect(ModbusPlcProfiles.abbAc500.defaultByteOrder, ByteOrder.abcd);
    });

    test('TC-PLC-005 Allen-Bradley (gateway) defaults to BADC', () {
      expect(ModbusPlcProfiles.allenBradley.defaultByteOrder, ByteOrder.badc);
    });
  });

  group('Mitsubishi named address resolver', () {
    final profile = ModbusPlcProfiles.mitsubishiMelsec;

    test('TC-PLC-MEL-001 D{n} → holding/{n}', () {
      final r = profile.resolveNamedAddress('D100')!;
      expect(r.area, ModbusArea.holding);
      expect(r.offset, 100);
    });

    test('TC-PLC-MEL-002 M{n} → coil/{n} and Y{n} → coil/{n}', () {
      expect(profile.resolveNamedAddress('M50')?.area, ModbusArea.coil);
      expect(profile.resolveNamedAddress('M50')?.offset, 50);
      expect(profile.resolveNamedAddress('Y10')?.area, ModbusArea.coil);
    });

    test('TC-PLC-MEL-003 X{n} → discrete/{n}', () {
      expect(profile.resolveNamedAddress('X3')?.area, ModbusArea.discrete);
    });

    test('TC-PLC-MEL-004 R{n} maps with +32768 offset', () {
      final r = profile.resolveNamedAddress('R0')!;
      expect(r.area, ModbusArea.holding);
      expect(r.offset, 32768);
    });

    test('TC-PLC-MEL-005 unknown prefix returns null', () {
      expect(profile.resolveNamedAddress('Z99'), isNull);
      expect(profile.resolveNamedAddress(''), isNull);
    });
  });

  group('Schneider named address resolver', () {
    final profile = ModbusPlcProfiles.schneiderModicon;

    test('TC-PLC-SCH-001 %MW{n} → holding', () {
      final r = profile.resolveNamedAddress('%MW100')!;
      expect(r.area, ModbusArea.holding);
      expect(r.offset, 100);
    });

    test('TC-PLC-SCH-002 %M{n} → coil (must not collide with %MW)', () {
      final r = profile.resolveNamedAddress('%M50')!;
      expect(r.area, ModbusArea.coil);
      expect(r.offset, 50);
    });

    test('TC-PLC-SCH-003 %I{n} / %Q{n} → discrete / coil', () {
      expect(profile.resolveNamedAddress('%I1')?.area, ModbusArea.discrete);
      expect(profile.resolveNamedAddress('%Q1')?.area, ModbusArea.coil);
    });

    test('TC-PLC-SCH-004 case-insensitive matching', () {
      expect(profile.resolveNamedAddress('%mw5')?.offset, 5);
    });

    test('TC-PLC-SCH-005 unknown prefix returns null', () {
      expect(profile.resolveNamedAddress('%XQ99'), isNull);
    });
  });

  group('Vendor matching heuristic', () {
    test('TC-PLC-VM-001 Siemens family detected', () {
      expect(
        ModbusPlcProfiles.fromVendorString('Siemens AG, S7-1500')?.vendor,
        'Siemens',
      );
    });

    test('TC-PLC-VM-002 Mitsubishi MELSEC iQ-R', () {
      expect(
        ModbusPlcProfiles.fromVendorString('Mitsubishi MELSEC iQ-R R08CPU')
            ?.family,
        'MELSEC iQ-R / FX5',
      );
    });

    test('TC-PLC-VM-003 Schneider M580', () {
      expect(
        ModbusPlcProfiles.fromVendorString('Schneider Electric M580')
            ?.vendor,
        'Schneider Electric',
      );
    });

    test('TC-PLC-VM-004 WAGO 750-352', () {
      expect(
        ModbusPlcProfiles.fromVendorString('WAGO 750-352 ETHERNET COUPLER')
            ?.vendor,
        'WAGO',
      );
    });

    test('TC-PLC-VM-005 Beckhoff TwinCAT', () {
      expect(
        ModbusPlcProfiles.fromVendorString('Beckhoff TwinCAT 3.1')?.vendor,
        'Beckhoff',
      );
    });

    test('TC-PLC-VM-006 Rockwell ControlLogix detected via gateway', () {
      expect(
        ModbusPlcProfiles.fromVendorString('Rockwell ControlLogix 5571')
            ?.vendor,
        'Rockwell',
      );
    });

    test('TC-PLC-VM-007 ABB AC500-eCo', () {
      expect(
        ModbusPlcProfiles.fromVendorString('ABB AC500-eCo PM554')?.vendor,
        'ABB',
      );
    });

    test('TC-PLC-VM-008 unknown vendor returns null', () {
      expect(ModbusPlcProfiles.fromVendorString('Acme Generic PLC'), isNull);
    });
  });

  group('buildTagFromNamedAddress', () {
    test('TC-PLC-TG-001 builds a holding-register tag from Mitsubishi D{n}',
        () {
      final tag = buildTagFromNamedAddress(
        profile: ModbusPlcProfiles.mitsubishiMelsec,
        tagName: 'speed',
        namedAddress: 'D100',
        dataType: ModbusDataType.uint16,
        unit: 'rpm',
      );
      expect(tag, isNotNull);
      expect(tag!.area, ModbusArea.holding);
      expect(tag.offset, 100);
      expect(tag.byteOrder, ByteOrder.badc); // profile default
      expect(tag.unit, 'rpm');
    });

    test('TC-PLC-TG-002 returns null for unresolvable address', () {
      final tag = buildTagFromNamedAddress(
        profile: ModbusPlcProfiles.mitsubishiMelsec,
        tagName: 'bad',
        namedAddress: 'Z99',
        dataType: ModbusDataType.uint16,
      );
      expect(tag, isNull);
    });

    test('TC-PLC-TG-003 caller can override byteOrder', () {
      final tag = buildTagFromNamedAddress(
        profile: ModbusPlcProfiles.mitsubishiMelsec,
        tagName: 'flow',
        namedAddress: 'D200',
        dataType: ModbusDataType.float32,
        byteOrder: ByteOrder.cdab,
      );
      expect(tag!.byteOrder, ByteOrder.cdab);
    });

    test('TC-PLC-TG-004 Schneider %MW100 builds holding tag', () {
      final tag = buildTagFromNamedAddress(
        profile: ModbusPlcProfiles.schneiderModicon,
        tagName: 'pressure',
        namedAddress: '%MW100',
        dataType: ModbusDataType.uint16,
      );
      expect(tag!.byteOrder, ByteOrder.cdab); // profile default
      expect(tag.offset, 100);
    });
  });
}
