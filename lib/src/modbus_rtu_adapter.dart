/// ModbusRtuAdapter — `AdapterBase` implementation for Modbus RTU /
/// Modbus ASCII over a serial-line `ModbusByteTransport`.
///
/// Surface mirrors `ModbusTcpAdapter` (same URI conventions, same
/// command actions + capability ids); only the wire framing differs.
/// All tag mapping / bulk optimisation / byte-order / scaling logic
/// is reused unchanged.
///
/// URI convention (caller provides via UriMapper):
///   URI path:       `holding/{addr}` · `coil/{addr}` · `input/{addr}` · `discrete/{addr}`
///   Native address: `holding:{addr}` · `coil:{addr}` · `input:{addr}` · `discrete:{addr}`
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:mcp_bundle/mcp_bundle.dart';
import 'package:mcp_io/mcp_io.dart';

import 'datatype/byte_order.dart';
import 'datatype/converter.dart';
import 'datatype/data_type.dart';
import 'mapping/exception_to_ioerror.dart';
import 'modbus_codec.dart';
import 'rtu_client.dart';
import 'subscribe/polling.dart';
import 'tag/bulk_optimizer.dart';
import 'tag/tag_definition.dart';
import 'tag/tag_registry.dart';

class ModbusRtuAdapter extends AdapterBase {
  final String deviceId;

  /// Modbus slave address (1..247). Maps to the [unitId] argument the
  /// rest of the package uses for documentation symmetry with TCP.
  final int unitId;

  final ModbusRtuClient _client;
  final UriMapper? _uriMapper;
  final TagRegistry _tags;
  final BulkOptimizer _optimizer;

  /// Default read quantity (1). Per-call overrides via ReadSpec options are TBD.
  final int defaultReadQuantity;

  IoConnectionState _state = IoConnectionState.disconnected;
  final List<PollingSubscription> _activePolls = [];

  ModbusRtuAdapter({
    required this.deviceId,
    required this.unitId,
    required ModbusRtuClient client,
    UriMapper? uriMapper,
    this.defaultReadQuantity = 1,
    AdapterManifest? manifest,
    TagRegistry? tags,
    BulkOptimizer? optimizer,
  })  : _client = client,
        _uriMapper = uriMapper,
        _tags = tags ?? TagRegistry(),
        _optimizer = optimizer ?? BulkOptimizer(),
        super(manifest: manifest ?? _defaultManifest);

  static final AdapterManifest _defaultManifest = AdapterManifest(
    adapterId: 'mcp_io_modbus_rtu',
    adapterVersion: '0.2.0',
    contractVersionRange: '>=0.1.0 <1.0.0',
    displayName: 'Modbus RTU / ASCII Adapter',
    description: 'Modbus RTU / ASCII over serial-line — FC01-06/15/16, '
        'INT/FLOAT data types, ABCD/CDAB/BADC/DCBA byte order, '
        'tag-based mapping, bulk read.',
    capabilities: const [
      CapabilityDescriptor(action: 'plc.read_coil', safetyClass: SafetyClass.safe),
      CapabilityDescriptor(action: 'plc.read_discrete', safetyClass: SafetyClass.safe),
      CapabilityDescriptor(action: 'plc.read_holding', safetyClass: SafetyClass.safe),
      CapabilityDescriptor(action: 'plc.read_input', safetyClass: SafetyClass.safe),
      CapabilityDescriptor(action: 'plc.write_coil', safetyClass: SafetyClass.guarded),
      CapabilityDescriptor(action: 'plc.write_register', safetyClass: SafetyClass.guarded),
      CapabilityDescriptor(action: 'plc.write_coils', safetyClass: SafetyClass.guarded),
      CapabilityDescriptor(action: 'plc.write_registers', safetyClass: SafetyClass.dangerous),
      CapabilityDescriptor(action: 'plc.read_tag', safetyClass: SafetyClass.safe),
      CapabilityDescriptor(action: 'plc.write_tag', safetyClass: SafetyClass.guarded),
      CapabilityDescriptor(action: 'plc.bulk_read', safetyClass: SafetyClass.safe),
    ],
  );

  /// Mutable tag registry. Caller may register tags after construction.
  TagRegistry get tags => _tags;

  // === Lifecycle ===

  @override
  Future<void> connect() async {
    await _client.open();
    _state = IoConnectionState.connected;
  }

  @override
  Future<void> disconnect() async {
    await _client.close();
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
      model: 'Modbus RTU/ASCII device',
      transport: 'serial',
      connectionState: _state,
    );
  }

  @override
  Future<ReadResult> read(ReadSpec spec) async {
    final items = <ReadResultItem>[];

    // Split tag-based targets out so they can use the bulk optimiser.
    final tagTargets = <_TagTarget>[];
    final rawTargets = <String>[];
    for (final target in spec.targets) {
      final tagName = _extractTagName(target);
      if (tagName != null) {
        final tag = _tags.get(tagName);
        if (tag != null) {
          tagTargets.add(_TagTarget(uri: target, tag: tag));
          continue;
        }
      }
      rawTargets.add(target);
    }

    // Tag reads — bulk-optimised.
    if (tagTargets.isNotEmpty) {
      final tagsToFetch = tagTargets.map((t) => t.tag).toList();
      final plan = _optimizer.plan(tagsToFetch);
      final fetched = <String, _BulkFetchResult>{};
      for (final req in plan) {
        try {
          final result = await _fetchBulk(req);
          fetched[_planKey(req)] = result;
        } on Object catch (e) {
          for (final tag in req.tags) {
            items.add(_findTargetForTag(tagTargets, tag).asError(
              ExceptionToIoError.fromAny(e),
            ));
          }
        }
      }
      for (final tt in tagTargets) {
        try {
          final req = plan.firstWhere((p) => p.tags.contains(tt.tag));
          final fetch = fetched[_planKey(req)];
          if (fetch == null) continue; // already errored
          items.add(tt.asEnvelope(fetch));
        } on Object catch (e) {
          items.add(tt.asError(ExceptionToIoError.fromAny(e)));
        }
      }
    }

    // Raw addr targets — legacy single-register read.
    for (final target in rawTargets) {
      try {
        final env = await _readOne(target);
        items.add(ReadResultItem(uri: target, envelope: env));
      } catch (e) {
        items.add(ReadResultItem(
          uri: target,
          error: AdapterBase.mapException(e),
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
        case 'plc.read_tag': {
          final name = command.args['name'] as String;
          final tag = _tags.get(name);
          if (tag == null) {
            return CommandResult(
              status: CommandStatus.failed,
              error: IoError(
                code: 'tag.not_found',
                message: 'Unknown tag: $name',
                timestamp: DateTime.now(),
              ),
            );
          }
          final fetch = await _fetchBulk(BulkRequest(
            area: tag.area,
            startAddress: tag.baseAddress,
            quantity: tag.registerCount,
            tags: [tag],
          ));
          final value = fetch.valueForTag(tag);
          return CommandResult(
            status: CommandStatus.completed,
            result: {'name': name, 'value': value, 'unit': tag.unit},
          );
        }
        case 'plc.write_tag': {
          final name = command.args['name'] as String;
          final tag = _tags.get(name);
          if (tag == null) {
            return CommandResult(
              status: CommandStatus.failed,
              error: IoError(
                code: 'tag.not_found',
                message: 'Unknown tag: $name',
                timestamp: DateTime.now(),
              ),
            );
          }
          if (!tag.access.isWritable) {
            return CommandResult(
              status: CommandStatus.rejected,
              error: IoError(
                code: 'tag.read_only',
                message: 'Tag $name is read-only',
                timestamp: DateTime.now(),
              ),
            );
          }
          await _writeTag(tag, command.args['value'] as Object);
          return CommandResult(
            status: CommandStatus.completed,
            result: {'name': name},
          );
        }
        case 'plc.bulk_read': {
          // Caller passes a list of tag names; bulk optimiser groups them.
          final names = (command.args['names'] as List).cast<String>();
          final tags = <TagDefinition>[];
          for (final n in names) {
            final t = _tags.get(n);
            if (t != null) tags.add(t);
          }
          final plan = _optimizer.plan(tags);
          final values = <String, Object?>{};
          for (final req in plan) {
            final fetch = await _fetchBulk(req);
            for (final t in req.tags) {
              values[t.name] = fetch.valueForTag(t);
            }
          }
          return CommandResult(
            status: CommandStatus.completed,
            result: {'values': values},
          );
        }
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
    // Modbus has no native push, so subscribe polls at the requested
    // interval and emits each fresh read. URI may be a tag URI or a
    // raw addr target.
    final intervalMs = spec.options?.intervalMs ?? 1000;
    final interval = Duration(milliseconds: intervalMs);
    final controller = PollingSubscription(
      uri: spec.uri,
      interval: interval,
      changeOfValueOnly: spec.mode == TopicMode.onChange,
      poll: () async {
        final result = await read(ReadSpec(targets: [spec.uri]));
        if (result.items.isEmpty) return null;
        return result.items.first.envelope;
      },
    );
    _activePolls.add(controller);
    controller.start();
    // Stop on stream cancel.
    return controller.stream.transform(StreamTransformer<PayloadEnvelope,
        PayloadEnvelope>.fromHandlers(handleDone: (sink) async {
      await controller.stop();
      _activePolls.remove(controller);
      sink.close();
    }));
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

  /// Send a PDU over RTU and return the response PDU (function code +
  /// payload bytes). Slave address framing + CRC live inside the
  /// [ModbusRtuClient].
  Future<Uint8List> _sendRequest(Uint8List pdu) async {
    if (pdu.isEmpty) {
      throw const ModbusProtocolError('empty PDU');
    }
    final fc = pdu[0];
    final body = pdu.sublist(1);
    final frame = await _client.request(
      slaveAddress: unitId,
      functionCode: fc,
      data: body,
    );
    // Reconstruct the response PDU: [responseFc, ...frame.data].
    final resp = Uint8List(1 + frame.data.length);
    resp[0] = frame.functionCode;
    resp.setAll(1, frame.data);
    return resp;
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

  // ===== Tag-based read helpers =====

  /// Extract `<name>` from `io://<dev>/tag/<name>/value` (or any URI with
  /// `/tag/<name>` in the path). Returns null when the URI is not a tag
  /// reference.
  String? _extractTagName(String uri) {
    final match = RegExp(r'/tag/([^/]+)').firstMatch(uri);
    return match?.group(1);
  }

  /// Send a single bulk read request and decode the response into a
  /// raw register / bit array.
  Future<_BulkFetchResult> _fetchBulk(BulkRequest req) async {
    final fc = req.area.readFunctionCode;
    final pdu = _encodeReadByFc(fc, req.startAddress, req.quantity);
    final respPdu = await _sendRequest(pdu);
    if (req.area.isBitArea) {
      final decoded = decodeReadCoils(respPdu, req.quantity);
      return _BulkFetchResult.bits(req: req, bits: decoded.values);
    }
    final decoded = decodeReadRegisters(respPdu);
    return _BulkFetchResult.registers(req: req, registers: decoded.registers);
  }

  Uint8List _encodeReadByFc(int fc, int addr, int qty) {
    switch (fc) {
      case 0x01:
        return encodeReadCoils(addr, qty);
      case 0x02:
        return encodeReadDiscreteInputs(addr, qty);
      case 0x03:
        return encodeReadHoldingRegisters(addr, qty);
      case 0x04:
        return encodeReadInputRegisters(addr, qty);
      default:
        throw ModbusProtocolError('unsupported read FC: 0x${fc.toRadixString(16)}');
    }
  }

  /// Write a tag value using the appropriate FC (FC05 / FC06 / FC15 /
  /// FC16) based on the tag's data type and register count.
  Future<void> _writeTag(TagDefinition tag, Object value) async {
    if (tag.area.isBitArea) {
      // FC05 single, FC15 multiple bits — for v1 only single coils via tag.
      final regs = DataTypeConverter.encode(
        value: value,
        type: tag.dataType,
        order: tag.byteOrder,
        scaling: tag.scaling,
      );
      final pdu = encodeWriteSingleCoil(tag.baseAddress, regs[0] != 0);
      final resp = await _sendRequest(pdu);
      decodeWriteSingle(resp);
      return;
    }

    final regs = DataTypeConverter.encode(
      value: value,
      type: tag.dataType,
      order: tag.byteOrder,
      scaling: tag.scaling,
      stringLength: tag.stringLength,
    );
    if (regs.length == 1) {
      final pdu = encodeWriteSingleRegister(tag.baseAddress, regs.first);
      final resp = await _sendRequest(pdu);
      decodeWriteSingle(resp);
    } else {
      final pdu = encodeWriteMultipleRegisters(tag.baseAddress, regs);
      final resp = await _sendRequest(pdu);
      decodeWriteMultiple(resp);
    }
  }

  static String _planKey(BulkRequest req) =>
      '${req.area.name}:${req.startAddress}:${req.quantity}';

  static _TagTarget _findTargetForTag(
      List<_TagTarget> targets, TagDefinition tag) {
    return targets.firstWhere((t) => t.tag == tag);
  }
}

enum _ModbusKind { holding, input, coil, discrete }

class _ParsedTarget {
  final _ModbusKind kind;
  final int address;
  const _ParsedTarget({required this.kind, required this.address});
}

/// Pairing of an incoming read URI with its resolved [TagDefinition].
class _TagTarget {
  _TagTarget({required this.uri, required this.tag});
  final String uri;
  final TagDefinition tag;

  ReadResultItem asEnvelope(_BulkFetchResult fetch) {
    final value = fetch.valueForTag(tag);
    return ReadResultItem(
      uri: uri,
      envelope: PayloadEnvelope(
        uri: uri,
        kind: PayloadKind.read,
        payload: TypedPayload(
          type: _payloadTypeFor(tag.dataType),
          value: value,
          unit: tag.unit,
          timestamp: DateTime.now(),
        ),
        meta: EnvelopeMeta(
          capturedAt: DateTime.now(),
          sourceAddress: '${tag.area.name}:${tag.offset}',
        ),
      ),
    );
  }

  ReadResultItem asError(IoError error) =>
      ReadResultItem(uri: uri, error: error);

  static PayloadType _payloadTypeFor(ModbusDataType type) {
    switch (type) {
      case ModbusDataType.bool_:
      case ModbusDataType.int16:
      case ModbusDataType.uint16:
      case ModbusDataType.int32:
      case ModbusDataType.uint32:
      case ModbusDataType.int64:
      case ModbusDataType.uint64:
      case ModbusDataType.float32:
      case ModbusDataType.float64:
      case ModbusDataType.bcd:
      case ModbusDataType.string:
        return PayloadType.scalar;
    }
  }
}

/// Raw outcome of a single FC03 / FC04 / FC01 / FC02 call covering one
/// or more tags. [valueForTag] slices and decodes the value for a given
/// tag using the same byte-order / scaling rules as direct reads.
class _BulkFetchResult {
  _BulkFetchResult._({
    required this.req,
    required this.registers,
    required this.bits,
  });

  factory _BulkFetchResult.registers({
    required BulkRequest req,
    required List<int> registers,
  }) =>
      _BulkFetchResult._(req: req, registers: registers, bits: null);

  factory _BulkFetchResult.bits({
    required BulkRequest req,
    required List<bool> bits,
  }) =>
      _BulkFetchResult._(req: req, registers: null, bits: bits);

  final BulkRequest req;
  final List<int>? registers;
  final List<bool>? bits;

  Object? valueForTag(TagDefinition tag) {
    final localStart = tag.baseAddress - req.startAddress;
    if (tag.area.isBitArea) {
      final bit = bits![localStart];
      return DataTypeConverter.decode(
        registers: [bit ? 1 : 0],
        type: ModbusDataType.bool_,
        order: ByteOrder.abcd,
      );
    }
    final slice =
        registers!.sublist(localStart, localStart + tag.registerCount);
    return DataTypeConverter.decode(
      registers: slice,
      type: tag.dataType,
      order: tag.byteOrder,
      scaling: tag.scaling,
      stringLength:
          tag.dataType == ModbusDataType.string ? tag.stringLength! * 2 : null,
    );
  }
}
