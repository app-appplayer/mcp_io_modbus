import 'package:mcp_io_modbus/mcp_io_modbus.dart';
import 'package:test/test.dart';

TagDefinition _t(String name, int offset, ModbusDataType t,
        {ModbusArea area = ModbusArea.holding,
        ByteOrder order = ByteOrder.abcd,
        int? stringLength}) =>
    TagDefinition(
      name: name,
      area: area,
      offset: offset,
      dataType: t,
      byteOrder: order,
      stringLength: stringLength,
    );

void main() {
  group('TagDefinition', () {
    test('TC-TAG-001 register count by data type', () {
      expect(_t('a', 40001, ModbusDataType.int16).registerCount, 1);
      expect(_t('b', 40001, ModbusDataType.int32).registerCount, 2);
      expect(_t('c', 40001, ModbusDataType.float64).registerCount, 4);
      expect(
          _t('d', 40001, ModbusDataType.string, stringLength: 8).registerCount,
          8);
    });

    test('TC-TAG-002 base address strips area offset', () {
      expect(_t('a', 40001, ModbusDataType.int16).baseAddress, 0);
      expect(_t('b', 40010, ModbusDataType.int16).baseAddress, 9);
      expect(
          _t('c', 30001, ModbusDataType.int16, area: ModbusArea.input)
              .baseAddress,
          0);
      expect(
          _t('d', 10005, ModbusDataType.bool_, area: ModbusArea.discrete)
              .baseAddress,
          4);
    });

    test('TC-TAG-003 string requires stringLength', () {
      expect(
        () => TagDefinition(
          name: 'x',
          area: ModbusArea.holding,
          offset: 40001,
          dataType: ModbusDataType.string,
          // stringLength missing
        ),
        throwsA(isA<AssertionError>()),
      );
    });
  });

  group('TagRegistry', () {
    late TagRegistry r;
    setUp(() => r = TagRegistry());

    test('TC-REG-001 register + get', () {
      final t = _t('temp', 40001, ModbusDataType.float32);
      r.register(t);
      expect(r.get('temp'), same(t));
      expect(r.length, 1);
    });

    test('TC-REG-002 duplicate name throws', () {
      r.register(_t('a', 40001, ModbusDataType.int16));
      expect(
        () => r.register(_t('a', 40010, ModbusDataType.int16)),
        throwsArgumentError,
      );
    });

    test('TC-REG-003 tagsInArea sorted by base address', () {
      r.register(_t('c', 40010, ModbusDataType.int16));
      r.register(_t('a', 40001, ModbusDataType.int16));
      r.register(_t('b', 40005, ModbusDataType.int16));
      final names = r.tagsInArea(ModbusArea.holding).map((t) => t.name);
      expect(names, ['a', 'b', 'c']);
    });

    test('TC-REG-004 unregister', () {
      r.register(_t('x', 40001, ModbusDataType.int16));
      expect(r.unregister('x'), isTrue);
      expect(r.unregister('x'), isFalse);
      expect(r.get('x'), isNull);
    });
  });

  group('BulkOptimizer', () {
    late BulkOptimizer o;
    setUp(() => o = BulkOptimizer(
        config: const BulkOptimizerConfig(maxGap: 10)));

    test('TC-BLK-001 adjacent tags merged into single FC', () {
      final tags = [
        _t('a', 40001, ModbusDataType.int16),
        _t('b', 40002, ModbusDataType.int16),
        _t('c', 40003, ModbusDataType.int16),
      ];
      final plan = o.plan(tags);
      expect(plan.length, 1);
      expect(plan.first.startAddress, 0);
      expect(plan.first.quantity, 3);
      expect(plan.first.tags.length, 3);
    });

    test('TC-BLK-002 gap within maxGap merged', () {
      // a@40001 (1 reg), b@40005 (1 reg) — gap 3 < default 10
      final tags = [
        _t('a', 40001, ModbusDataType.int16),
        _t('b', 40005, ModbusDataType.int16),
      ];
      final plan = o.plan(tags);
      expect(plan.length, 1);
      expect(plan.first.quantity, 5); // 0..4
    });

    test('TC-BLK-003 gap beyond maxGap split', () {
      final tags = [
        _t('a', 40001, ModbusDataType.int16),
        _t('b', 40050, ModbusDataType.int16),
      ];
      final plan = o.plan(tags);
      expect(plan.length, 2);
    });

    test('TC-BLK-004 different areas split', () {
      final tags = [
        _t('a', 40001, ModbusDataType.int16),
        _t('b', 30001, ModbusDataType.int16, area: ModbusArea.input),
      ];
      final plan = o.plan(tags);
      expect(plan.length, 2);
    });

    test('TC-BLK-005 max quantity 125 split for holding', () {
      final tags = <TagDefinition>[];
      for (var i = 0; i < 130; i++) {
        tags.add(_t('t$i', 40001 + i, ModbusDataType.int16));
      }
      final plan = o.plan(tags);
      expect(plan.length, 2);
      expect(plan.first.quantity, lessThanOrEqualTo(125));
      expect(plan.last.quantity, lessThanOrEqualTo(125));
      expect(plan.first.tags.length + plan.last.tags.length, 130);
    });

    test('TC-BLK-006 multi-register tag spans', () {
      // a is FLOAT32 (2 regs) at 40001, b is INT16 at 40005 — gap=2 < 10
      final tags = [
        _t('a', 40001, ModbusDataType.float32),
        _t('b', 40005, ModbusDataType.int16),
      ];
      final plan = o.plan(tags);
      expect(plan.length, 1);
      // a covers 0..1, gap 2..3, b at 4 → quantity = 5 (0..4)
      expect(plan.first.quantity, 5);
    });
  });
}
