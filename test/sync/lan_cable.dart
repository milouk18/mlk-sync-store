// Shared by the link tests: a local TCP "cable" between the phone and the
// computer that a test can unplug and plug back (same port).
import 'dart:io';

/// The phone's way to the computer on the shop network.
class LanCable {
  LanCable(this.targetPort);
  int targetPort;
  int? port;
  ServerSocket? _server;
  final _open = <Socket>{};

  Future<void> plug() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, port ?? 0);
    port = _server!.port;
    _server!.listen((phoneSide) async {
      Socket hubSide;
      try {
        hubSide = await Socket.connect(InternetAddress.loopbackIPv4, targetPort);
      } catch (_) {
        phoneSide.destroy();
        return;
      }
      _open
        ..add(phoneSide)
        ..add(hubSide);
      void pipe(Socket from, Socket to) => from.listen(
            (data) {
              try {
                to.add(data);
              } catch (_) {}
            },
            onDone: to.destroy,
            onError: (_) => to.destroy(),
          );
      pipe(phoneSide, hubSide);
      pipe(hubSide, phoneSide);
    });
  }

  Future<void> unplug() async {
    await _server?.close();
    _server = null;
    for (final s in _open) {
      s.destroy();
    }
    _open.clear();
  }
}

