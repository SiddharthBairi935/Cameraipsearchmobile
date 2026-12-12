import 'dart:async';
import 'dart:io';

typedef TcpPortConnector = Future<bool> Function(
  InternetAddress address,
  int port,
  InternetAddress sourceAddress,
  Duration timeout,
);

/// Probes a small, bounded set of service ports concurrently for one host.
///
/// A closed or filtered port is treated as a negative observation, not proof
/// that the host is offline. Callers should bound host-level concurrency.
Future<List<int>> probeTcpPorts({
  required InternetAddress address,
  required InternetAddress sourceAddress,
  required List<int> ports,
  Duration timeout = const Duration(milliseconds: 350),
  TcpPortConnector? connector,
}) async {
  final connect = connector ?? _connectTcp;
  final results = await Future.wait<bool>(ports.map((port) async {
    try {
      return await connect(address, port, sourceAddress, timeout);
    } on SocketException {
      return false;
    } on TimeoutException {
      return false;
    }
  }));
  return [
    for (var index = 0; index < ports.length; index++)
      if (results[index]) ports[index],
  ];
}

Future<bool> _connectTcp(
  InternetAddress address,
  int port,
  InternetAddress sourceAddress,
  Duration timeout,
) async {
  final socket = await Socket.connect(
    address,
    port,
    sourceAddress: sourceAddress,
    timeout: timeout,
  );
  socket.destroy();
  return true;
}
