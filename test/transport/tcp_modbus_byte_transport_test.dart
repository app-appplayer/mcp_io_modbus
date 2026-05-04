/// Loopback integration test for [TcpModbusByteTransport].
///
/// A `dart:io ServerSocket` echoes received bytes back; the transport
/// is exercised over that loopback. A second test wraps the transport
/// in a [ModbusRtuClient] driven against a fake RTU slave running on
/// the server side — verifying that the TCP-to-RTU pipeline produces
/// correct framed responses.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:mcp_bundle/mcp_bundle.dart';
import 'package:mcp_io_modbus/io.dart';
import 'package:mcp_io_modbus/mcp_io_modbus.dart';
import 'package:test/test.dart';

void main() {
  group('TcpModbusByteTransport loopback', () {
    late ServerSocket server;
    late int port;

    setUp(() async {
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      port = server.port;
      server.listen((socket) {
        socket.listen(
          (chunk) {
            socket.add(chunk);
          },
          onDone: () => socket.destroy(),
        );
      });
    });

    tearDown(() async {
      await server.close();
    });

    test('TC-TBT-001 send + incoming roundtrip via echo server', () async {
      final t = TcpModbusByteTransport(host: '127.0.0.1', port: port);
      await t.open();
      final received = <int>[];
      final sub = t.incoming.listen(received.addAll);
      await t.send([0x10, 0x20, 0x30]);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(received, [0x10, 0x20, 0x30]);
      await sub.cancel();
      await t.close();
    });

    test('TC-TBT-002 send after close throws StateError', () async {
      final t = TcpModbusByteTransport(host: '127.0.0.1', port: port);
      await t.open();
      await t.close();
      expect(() => t.send([0]), throwsStateError);
    });

    test('TC-TBT-003 isOpen toggles correctly across lifecycle', () async {
      final t = TcpModbusByteTransport(host: '127.0.0.1', port: port);
      expect(t.isOpen, isFalse);
      await t.open();
      expect(t.isOpen, isTrue);
      await t.close();
      expect(t.isOpen, isFalse);
    });
  });

  group('TcpModbusByteTransport drives ModbusRtuClient via TCP', () {
    test('TC-TBT-004 FC03 Read against an RTU-over-TCP slave roundtrips',
        () async {
      // Server-side RTU slave: decode + reply with seeded values.
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((socket) {
        socket.listen((chunk) async {
          // We expect each `chunk` to carry a complete RTU frame —
          // the test driver writes one frame at a time.
          try {
            final req = ModbusRtuCodec.decode(chunk);
            if (req.functionCode == 3 && req.slaveAddress == 1) {
              final start = (req.data[0] << 8) | req.data[1];
              final qty = (req.data[2] << 8) | req.data[3];
              final out = <int>[qty * 2];
              for (var i = 0; i < qty; i++) {
                final v = (start + i + 0x100); // deterministic test pattern
                out.add((v >> 8) & 0xFF);
                out.add(v & 0xFF);
              }
              final resp = ModbusRtuCodec.encode(
                slaveAddress: 1, functionCode: 3, data: out,
              );
              socket.add(resp);
              await socket.flush();
            }
          } on Object {
            // Bad frame — stay silent; client will time out.
          }
        }, onDone: () => socket.destroy());
      });

      final transport = TcpModbusByteTransport(
        host: '127.0.0.1', port: server.port,
      );
      final client = ModbusRtuClient(transport: transport);
      await client.open();

      try {
        final resp = await client.request(
          slaveAddress: 1, functionCode: 3,
          data: const [0x00, 0x00, 0x00, 0x03],
        );
        expect(resp.functionCode, 3);
        // Byte count + 6 bytes (3 registers × 2 bytes).
        expect(resp.data.first, 6);
        // First register starts at 0x100 = 0x01 0x00.
        expect(resp.data.sublist(1, 7), [0x01, 0x00, 0x01, 0x01, 0x01, 0x02]);
      } finally {
        await client.close();
        await server.close();
      }
    });
  });

  group('TcpModbusByteTransport drives ModbusRtuAdapter via TCP', () {
    test('TC-TBT-005 read holding/{addr} via TCP-encapsulated RTU', () async {
      // Same fake-slave pattern as above but exposed through the
      // 4-Primitive adapter surface.
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      // Capture the connected client socket so we can route responses.
      final connected = Completer<Socket>();
      server.listen(connected.complete);

      final transport = TcpModbusByteTransport(
        host: '127.0.0.1', port: server.port,
      );
      final client = ModbusRtuClient(transport: transport);
      final adapter = ModbusRtuAdapter(
        deviceId: 'plc-1', unitId: 1, client: client,
      );
      await adapter.connect();
      final socket = await connected.future;
      socket.listen((chunk) async {
        final req = ModbusRtuCodec.decode(chunk);
        if (req.functionCode == 3) {
          final start = (req.data[0] << 8) | req.data[1];
          final qty = (req.data[2] << 8) | req.data[3];
          final out = <int>[qty * 2];
          for (var i = 0; i < qty; i++) {
            final v = (start == 7 && i == 0) ? 0xCAFE : 0;
            out.add((v >> 8) & 0xFF);
            out.add(v & 0xFF);
          }
          socket.add(Uint8List.fromList(ModbusRtuCodec.encode(
            slaveAddress: 1, functionCode: 3, data: out,
          )));
          await socket.flush();
        }
      });

      final r = await adapter.read(const ReadSpec(targets: ['holding/7']));
      expect(r.items.first.envelope?.payload.value, 0xCAFE);

      await adapter.disconnect();
      await server.close();
    });
  });
}
