/// ModbusTcpAdapter — `AdapterBase` implementation for Modbus TCP.
///
/// URI convention (caller provides via UriMapper):
///   URI path:       `holding/{addr}` · `coil/{addr}` · `input/{addr}` · `discrete/{addr}`
///   Native address: `holding:{addr}` · `coil:{addr}` · `input:{addr}` · `discrete:{addr}`
///
/// Command actions:
///   - `write_register`  (target=holding/{addr},  args={value: int})
///   - `write_registers` (target=holding/{start}, args={values: [int,...]})
///   - `write_coil`      (target=coil/{addr},     args={value: bool})
///   - `write_coils`     (target=coil/{start},    args={values: [bool,...]})
library;

import 'dart:typed_data';

import 'package:mcp_bundle/mcp_bundle.dart';
import 'package:mcp_io/mcp_io.dart';

import 'modbus_codec.dart';
import 'modbus_transport.dart';

class ModbusTcpAdapter extends AdapterBase {
  final String deviceId;
  final int unitId;
  final ModbusTransport _transport;
  final UriMapper? _uriMapper;

  /// Default read quantity (1). Per-call overrides via ReadSpec options are TBD.
  final int defaultReadQuantity;

  int _txId = 0;
  IoConnectionState _state = IoConnectionState.disconnected;

  ModbusTcpAdapter({
    required this.deviceId,
    required this.unitId,
    required ModbusTransport transport,
    UriMapper? uriMapper,
    this.defaultReadQuantity = 1,
    AdapterManifest? manifest,
  })  : _transport = transport,
        _uriMapper = uriMapper,
        super(manifest: manifest ?? _defaultManifest);

  static final AdapterManifest _defaultManifest = AdapterManifest(
    adapterId: 'mcp_io_modbus_tcp',
    adapterVersion: '0.1.0',
    contractVersionRange: '>=0.1.0 <1.0.0',
    displayName: 'Modbus TCP Adapter',
    description: 'Modbus TCP adapter — FC01/03/05/06/15/16.',
  );

  int _nextTxId() {
    _txId = (_txId + 1) & 0xFFFF;
    if (_txId == 0) _txId = 1;
    return _txId;
  }

  // === Lifecycle ===

  @override
  Future<void> connect() async {
    _state = IoConnectionState.connected;
  }

  @override
  Future<void> disconnect() async {
    await _transport.close();
    _state = IoConnectionState.disconnected;
  }

  @override
  Future<List<DeviceDescriptor>> probe(dynamic transport) async {
    // Modbus TCP has no explicit "device" probe. Pinging unit ids 1..247 via
    // FC 03 is possible but outside the current scope.
    return [];
  }

  // === 4-Primitive Contract ===

  @override
  Future<DeviceDescriptor> describe() async {
    return DeviceDescriptor(
      deviceId: deviceId,
      manufacturer: 'Modbus',
      model: 'Modbus TCP device',
      transport: 'tcp',
      connectionState: _state,
    );
  }

  @override
  Future<ReadResult> read(ReadSpec spec) async {
    final items = <ReadResultItem>[];
    for (final target in spec.targets) {
      try {
        final env = await _readOne(target);
        items.add(ReadResultItem(uri: target, envelope: env));
      } catch (e) {
        items.add(ReadResultItem(
          uri: target, error: AdapterBase.mapException(e),
        ));
      }
    }
    return ReadResult(items: items);
  }

  Future<PayloadEnvelope> _readOne(String target) async {
    final parsed = _parseTarget(target);
    final resp = await _sendRequest(
      _encodeReadForKind(parsed.kind, parsed.address, 1),
    );
    final value = _decodeSingleValue(parsed.kind, resp);
    return PayloadEnvelope(
      uri: target,
      kind: PayloadKind.read,
      // PayloadType has no dedicated boolean; coils/discretes use scalar (bool value).
      payload: TypedPayload(
        type: PayloadType.scalar,
        value: value,
        timestamp: DateTime.now(),
      ),
      meta: EnvelopeMeta(
        capturedAt: DateTime.now(),
        sourceAddress: _nativeAddress(parsed),
      ),
    );
  }

  @override
  Future<CommandResult> execute(Command command) async {
    try {
      switch (command.action) {
        case 'write_register': {
          final parsed = _parseTarget(command.target, expected: _ModbusKind.holding);
          final value = command.args['value'] as int;
          final pdu = encodeWriteSingleRegister(parsed.address, value);
          final respPdu = await _sendRequest(pdu);
          // Echo validation (throws on exception PDU).
          decodeWriteSingle(respPdu);
          return CommandResult(
            status: CommandStatus.completed, result: {'address': parsed.address},
          );
        }
        case 'write_registers': {
          final parsed = _parseTarget(command.target, expected: _ModbusKind.holding);
          final values = (command.args['values'] as List).cast<int>();
          final pdu = encodeWriteMultipleRegisters(parsed.address, values);
          final respPdu = await _sendRequest(pdu);
          final decoded = decodeWriteMultiple(respPdu);
          return CommandResult(
            status: CommandStatus.completed,
            result: {
              'startAddress': decoded.startAddress,
              'quantity': decoded.quantity,
            },
          );
        }
        case 'write_coil': {
          final parsed = _parseTarget(command.target, expected: _ModbusKind.coil);
          final value = command.args['value'] as bool;
          final pdu = encodeWriteSingleCoil(parsed.address, value);
          final respPdu = await _sendRequest(pdu);
          decodeWriteSingle(respPdu);
          return CommandResult(
            status: CommandStatus.completed, result: {'address': parsed.address},
          );
        }
        case 'write_coils': {
          final parsed = _parseTarget(command.target, expected: _ModbusKind.coil);
          final values = (command.args['values'] as List).cast<bool>();
          final pdu = encodeWriteMultipleCoils(parsed.address, values);
          final respPdu = await _sendRequest(pdu);
          final decoded = decodeWriteMultiple(respPdu);
          return CommandResult(
            status: CommandStatus.completed,
            result: {
              'startAddress': decoded.startAddress,
              'quantity': decoded.quantity,
            },
          );
        }
        default:
          return CommandResult(
            status: CommandStatus.rejected,
            error: IoError(
              code: 'exec.unknown_action',
              message: 'Unknown action: ${command.action}',
              timestamp: DateTime.now(),
            ),
          );
      }
    } catch (e) {
      return CommandResult(
        status: CommandStatus.failed,
        error: AdapterBase.mapException(e),
      );
    }
  }

  @override
  Stream<PayloadEnvelope> subscribe(TopicSpec spec) {
    // Modbus has no native push; a poll-based implementation using
    // TopicOptions.intervalMs is out of the current scope.
    throw UnsupportedError('Modbus subscribe is poll-based (TBD)');
  }

  @override
  Future<EmergencyStopResult> emergencyStop(EmergencyStopRequest request) async {
    // Generic Modbus: the actual safety coil/register is device-specific
    // and must be configured by the caller.
    return EmergencyStopResult(
      success: false,
      error: IoError(
        code: 'device.unsupported',
        message: 'device-specific emergency stop not configured',
        timestamp: DateTime.now(),
      ),
    );
  }

  // === Internal helpers ===

  Future<Uint8List> _sendRequest(Uint8List pdu) async {
    final frame = frameTcpAdu(
      transactionId: _nextTxId(), unitId: unitId, pdu: pdu,
    );
    final respFrame = await _transport.request(frame);
    final parsed = parseTcpAdu(respFrame);
    return Uint8List.fromList(parsed.pdu);
  }

  _ParsedTarget _parseTarget(String target, {_ModbusKind? expected}) {
    // If a UriMapper is present, try the mapped native address first.
    // Otherwise parse the incoming target directly.
    String pathToParse = target;
    if (_uriMapper != null) {
      final mapping = _uriMapper.resolve(target);
      if (mapping != null) {
        pathToParse = mapping.nativeAddress;
      }
    }
    // Accepted formats: `{kind}/{addr}` or `{kind}:{addr}`.
    final sepIdx = pathToParse.indexOf(RegExp('[:/]'));
    if (sepIdx < 0) {
      throw ModbusProtocolError('invalid target (missing kind/addr): $target');
    }
    final kindStr = pathToParse.substring(0, sepIdx);
    final addrStr = pathToParse.substring(sepIdx + 1);
    final kind = _parseKind(kindStr);
    final addr = int.tryParse(addrStr);
    if (addr == null) {
      throw ModbusProtocolError('invalid address: $addrStr');
    }
    if (expected != null && kind != expected) {
      throw ModbusProtocolError(
        'target kind mismatch — expected ${expected.name}, got ${kind.name}',
      );
    }
    return _ParsedTarget(kind: kind, address: addr);
  }

  _ModbusKind _parseKind(String s) {
    switch (s) {
      case 'holding': return _ModbusKind.holding;
      case 'input': return _ModbusKind.input;
      case 'coil': return _ModbusKind.coil;
      case 'discrete': return _ModbusKind.discrete;
      default:
        throw ModbusProtocolError('unknown kind: $s');
    }
  }

  Uint8List _encodeReadForKind(_ModbusKind kind, int addr, int qty) {
    switch (kind) {
      case _ModbusKind.holding:
        return encodeReadHoldingRegisters(addr, qty);
      case _ModbusKind.input:
        return encodeReadInputRegisters(addr, qty);
      case _ModbusKind.coil:
        return encodeReadCoils(addr, qty);
      case _ModbusKind.discrete:
        return encodeReadDiscreteInputs(addr, qty);
    }
  }

  Object _decodeSingleValue(_ModbusKind kind, Uint8List respPdu) {
    switch (kind) {
      case _ModbusKind.holding:
      case _ModbusKind.input:
        final r = decodeReadRegisters(respPdu);
        return r.registers.first;
      case _ModbusKind.coil:
      case _ModbusKind.discrete:
        final r = decodeReadCoils(respPdu, 1);
        return r.values.first;
    }
  }

  String _nativeAddress(_ParsedTarget p) => '${p.kind.name}:${p.address}';
}

enum _ModbusKind { holding, input, coil, discrete }

class _ParsedTarget {
  final _ModbusKind kind;
  final int address;
  const _ParsedTarget({required this.kind, required this.address});
}
