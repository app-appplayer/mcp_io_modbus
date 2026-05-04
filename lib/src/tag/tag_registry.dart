import 'dart:collection';

import 'tag_definition.dart';

/// In-memory tag registry. Tags are indexed by name and by sorted
/// address per area to support bulk-read optimisation.
///
class TagRegistry {
  final Map<String, TagDefinition> _byName = {};
  final Map<ModbusArea, SplayTreeMap<int, TagDefinition>> _byAddress = {
    for (final a in ModbusArea.values) a: SplayTreeMap<int, TagDefinition>(),
  };

  /// Register a tag. Throws on duplicate name.
  void register(TagDefinition tag) {
    if (_byName.containsKey(tag.name)) {
      throw ArgumentError.value(
        tag.name,
        'tag.name',
        'duplicate tag name',
      );
    }
    _byName[tag.name] = tag;
    _byAddress[tag.area]![tag.baseAddress] = tag;
  }

  /// Register many tags at once.
  void registerAll(Iterable<TagDefinition> tags) {
    for (final t in tags) {
      register(t);
    }
  }

  /// Retrieve a tag by name, or null when unknown.
  TagDefinition? get(String name) => _byName[name];

  /// All tag names, in registration order.
  Iterable<String> get names => _byName.keys;

  /// All tag definitions in [area], sorted by base address ascending.
  List<TagDefinition> tagsInArea(ModbusArea area) {
    return _byAddress[area]!.values.toList();
  }

  /// All tag definitions whose base address falls in [start..endInclusive],
  /// inclusive. Sorted ascending.
  List<TagDefinition> tagsInRange(
    ModbusArea area, {
    required int startInclusive,
    required int endInclusive,
  }) {
    return _byAddress[area]!
        .entries
        .where((e) => e.key >= startInclusive && e.key <= endInclusive)
        .map((e) => e.value)
        .toList();
  }

  /// Remove a tag. Returns true when present.
  bool unregister(String name) {
    final tag = _byName.remove(name);
    if (tag == null) return false;
    _byAddress[tag.area]!.remove(tag.baseAddress);
    return true;
  }

  void clear() {
    _byName.clear();
    for (final m in _byAddress.values) {
      m.clear();
    }
  }

  int get length => _byName.length;
}
