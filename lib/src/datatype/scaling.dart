/// Linear scaling between raw register value and engineering value.
///
/// `engineering = raw × multiplier + offset`
///
/// Use case: PLC raw register holds an integer count (e.g. 0–10000) but
/// the engineering unit is a percentage (0.0–100.0). Scaling lets
/// TagDefinition expose the engineering value directly.
class Scaling {
  const Scaling({
    this.multiplier = 1.0,
    this.offset = 0.0,
  });

  /// Identity scaling (no transform).
  static const Scaling identity = Scaling();

  final double multiplier;
  final double offset;

  /// raw → engineering.
  double apply(num raw) => raw.toDouble() * multiplier + offset;

  /// engineering → raw. Inverse of [apply].
  double invert(num engineering) =>
      (engineering.toDouble() - offset) / multiplier;

  Map<String, dynamic> toMap() => {
        'multiplier': multiplier,
        'offset': offset,
      };
}
