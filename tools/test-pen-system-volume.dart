import 'dart:convert';
import 'dart:io';
import '../../piliplus/lib/utils/pen_system_volume.dart';

Future<void> main() async {
  final path = Platform.environment['DENIAL_SOCKET']!;
  final server = await ServerSocket.bind(InternetAddress(path, type: InternetAddressType.unix), 0);
  var level = 0.0;
  var sets = 0;
  var badResponse = false;
  server.listen((client) {
    client.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter()).listen((line) async {
      final request = jsonDecode(line);
      assert(request['version'] == 1);
      final method = request['method'];
      if (method == 'audio.set') {
        sets++;
        level = request['params']['percent'] / 100.0;
      } else {
        assert(method == 'audio.get');
      }
      client.writeln(jsonEncode({'version': 1, 'id': request['id'], 'ok': true,
        'result': method == 'audio.set' ? {'accepted': true} : {'level': badResponse ? 120 : level}}));
      await client.flush();
      await client.close();
    });
  });
  try {
    assert(await PenSystemVolume.read() == 0.0);
    assert(sets == 0);
    await PenSystemVolume.set(0.35);
    assert(await PenSystemVolume.read() == 0.35);
    await Future.wait([PenSystemVolume.set(0.2), PenSystemVolume.set(0.0)]);
    assert(await PenSystemVolume.read() == 0.0);
    assert(!PenSystemVolume.isSetting);
    badResponse = true;
    assert(await PenSystemVolume.read() == null);
    var rejected = false;
    try { await PenSystemVolume.set(double.nan); } catch (_) { rejected = true; }
    assert(rejected && sets == 3);
    stdout.writeln('Pili native volume IPC: no startup write, serial setters, zero and invalid values PASS');
  } finally {
    await server.close();
    if (File(path).existsSync()) File(path).deleteSync();
  }
}
