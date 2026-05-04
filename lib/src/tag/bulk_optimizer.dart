import 'tag_definition.dart';

/// Per-FC quantity ceilings (Modbus Application Protocol §6).
class _Limits {
  static int forArea(ModbusArea area) {
    switch (area) {
      case ModbusArea.coil:
      case ModbusArea.discrete:
        return 2000;
      case ModbusArea.holding:
      case ModbusArea.input:
        return 125;
    }
  }
}

/// A single bulk read request — one Modbus FC call covering several
/// adjacent tags.
class BulkRequest {
  BulkRequest({
    required this.area,
    required this.startAddress,
    required this.quantity,
    required this.tags,
  });

  final ModbusArea area;

  /// 0-based starting address inside the area.
  final int startAddress;

  /// Total registers / bits to fetch with the single FC call.
  final int quantity;

  /// Tags whose payload will be sliced out of the response.
  final List<TagDefinition> tags;

  int get endAddress => startAddress + quantity - 1;

  @override
  String toString() =>
      'BulkRequest(${area.name} [$startAddress..$endAddress], '
      'qty=$quantity, ${tags.length} tags)';
}

/// Configuration for [BulkOptimizer].
class BulkOptimizerConfig {
  const BulkOptimizerConfig({
    this.maxGap = 10,
  });

  /// Maximum register / bit gap that may be padded over to merge two
  /// tags into a single FC call. Default 10 — beyond this the savings
  /// of one FC versus two is outweighed by transferring useless bytes.
  final int maxGap;

  const BulkOptimizerConfig.defaults() : this();
}

/// Collapses a list of tag reads into the minimum set of FC requests
/// while honouring per-FC quantity limits and the configured `maxGap`.
class BulkOptimizer {
  BulkOptimizer({BulkOptimizerConfig? config})
      : _config = config ?? const BulkOptimizerConfig.defaults();

  final BulkOptimizerConfig _config;

  /// Group [tags] into the smallest number of [BulkRequest]s. Tags
  /// from different areas are split automatically.
  List<BulkRequest> plan(Iterable<TagDefinition> tags) {
    final byArea = <ModbusArea, List<TagDefinition>>{};
    for (final t in tags) {
      byArea.putIfAbsent(t.area, () => []).add(t);
    }
    final out = <BulkRequest>[];
    for (final entry in byArea.entries) {
      out.addAll(_planArea(entry.key, entry.value));
    }
    return out;
  }

  List<BulkRequest> _planArea(ModbusArea area, List<TagDefinition> tags) {
    if (tags.isEmpty) return const [];
    final sorted = [...tags]
      ..sort((a, b) => a.baseAddress.compareTo(b.baseAddress));
    final maxQty = _Limits.forArea(area);

    final requests = <BulkRequest>[];
    var bucket = <TagDefinition>[sorted.first];
    var start = sorted.first.baseAddress;
    var end = sorted.first.endAddress;

    for (var i = 1; i < sorted.length; i++) {
      final t = sorted[i];
      final candidateEnd = t.endAddress > end ? t.endAddress : end;
      final gap = t.baseAddress - end - 1; // 0 = directly adjacent
      final newQty = candidateEnd - start + 1;

      if (gap <= _config.maxGap && newQty <= maxQty) {
        bucket.add(t);
        end = candidateEnd;
      } else {
        requests.add(BulkRequest(
          area: area,
          startAddress: start,
          quantity: end - start + 1,
          tags: bucket,
        ));
        bucket = [t];
        start = t.baseAddress;
        end = t.endAddress;
      }
    }
    requests.add(BulkRequest(
      area: area,
      startAddress: start,
      quantity: end - start + 1,
      tags: bucket,
    ));
    return requests;
  }
}
