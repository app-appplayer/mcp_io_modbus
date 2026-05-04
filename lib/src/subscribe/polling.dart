import 'dart:async';

import 'package:mcp_bundle/mcp_bundle.dart';

/// Periodically polls a read function and emits each result on a
/// broadcast stream. Optionally suppresses unchanged values
/// (`changeOfValueOnly`).
///
class PollingSubscription {
  PollingSubscription({
    required this.uri,
    required this.interval,
    required Future<PayloadEnvelope?> Function() poll,
    this.changeOfValueOnly = false,
  }) : _poll = poll;

  final String uri;
  final Duration interval;
  final Future<PayloadEnvelope?> Function() _poll;
  final bool changeOfValueOnly;

  Timer? _timer;
  Object? _last;

  // ignore: close_sinks
  // Closed in stop().
  final StreamController<PayloadEnvelope> _ctrl =
      StreamController<PayloadEnvelope>.broadcast();

  /// Live stream of payloads. Subscribe before [start].
  Stream<PayloadEnvelope> get stream => _ctrl.stream;

  bool get isRunning => _timer != null;

  /// Begin polling. Idempotent.
  void start() {
    if (_timer != null) return;
    _timer = Timer.periodic(interval, (_) async {
      try {
        final envelope = await _poll();
        if (envelope == null) return;
        if (changeOfValueOnly && envelope.payload.value == _last) return;
        _last = envelope.payload.value;
        if (!_ctrl.isClosed) _ctrl.add(envelope);
      } on Object catch (e, st) {
        if (!_ctrl.isClosed) _ctrl.addError(e, st);
      }
    });
  }

  /// Stop polling and close the stream. Idempotent.
  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    if (!_ctrl.isClosed) await _ctrl.close();
  }
}
