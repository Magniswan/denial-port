import 'dart:io';

import '../../denial/packages/denial_flutter_sdk/lib/src/services/pen_wifi_backend.dart';
import '../../denial/packages/denial_flutter_sdk/lib/src/services/network_backend.dart';

void check(bool value, String message) {
  if (!value) throw StateError(message);
}

Future<void> main() async {
  const sample = r'''interface=wlan0
wpa_state=COMPLETED
bssid=02:00:00:00:00:01
ip_address=192.0.2.7
__NETWORKS__
bssid / frequency / signal level / flags / ssid
02:00:00:00:00:01	5220	-9	[WPA2-PSK-CCMP][ESS]	TestNet
02:00:00:00:00:02	2412	-70	[WPA2-PSK-CCMP][ESS]	TestNet
02:00:00:00:00:03	2412	-60	[WPA2-PSK-CCMP][ESS]	\xe7\xa4\xba\xe4\xbe\x8b
02:00:00:00:00:04	2412	-60	[WPA2-EAP-CCMP][ESS]	School
02:00:00:00:00:05	2412	-60	[ESS]	Open
__SAVED__
network id / ssid / bssid / flags
1	TestNet	any	[CURRENT]
2	Offline	any	
''';
  final input = sample.replaceAll(r'\t', '\t');
  final snapshot = parsePenWifiSnapshot(input);
  check(
    snapshot.serviceAvailable && snapshot.wirelessEnabled,
    'Firmware backend ready',
  );
  check(
    snapshot.status == NetworkConnectivityStatus.local,
    'IP does not prove Internet access',
  );
  check(snapshot.networks.length == 5, 'Same SSID/security APs deduplicate');
  check(
    snapshot.connectedNetwork?.savedNetworkPath == '1',
    'Saved and connected profile merged',
  );
  check(
    snapshot.networks.any((n) => n.ssid == '示例'),
    'Supplicant UTF-8 escapes decoded',
  );
  check(
    !snapshot.networks.firstWhere((n) => n.ssid == 'School').connectable,
    'Enterprise requires firmware support',
  );
  check(
    snapshot.networks.firstWhere((n) => n.ssid == 'Open').connectable,
    'Open network supported',
  );
  check(
    snapshot.networks.firstWhere((n) => n.ssid == 'Offline').saved,
    'Out of range profile retained',
  );
  check(
    parsePenWifiSnapshot(input.replaceAll('ip_address=192.0.2.7', ''))
            .status ==
        NetworkConnectivityStatus.connecting,
    'Wait for DHCP',
  );
  check(
    !parsePenWifiSnapshot('interface=wlan0\nwpa_state=INTERFACE_DISABLED\n')
        .wirelessEnabled,
    'Radio disabled state',
  );

  final directory = await Directory.systemTemp.createTemp('pen-wifi-test-');
  final helper = File('${directory.path}/helper.sh');
  final state = File('${directory.path}/state');
  await state.writeAsString(input);
  await helper.writeAsString('''
case "\$1" in
  status) cat '${state.path}' ;;
  connect)
    printf '%s\\n' "\$@" >'${directory.path}/arguments'
    IFS= read -r key
    [ "\$key" = 'example-password' ] || exit 65
    sed -i 's/^bssid=02:00:00:00:00:01/bssid=02:00:00:00:00:03/' '${state.path}'
    ;;
  enable) echo 'sensitive backend detail' >&2; exit 7 ;;
  *) exit 64 ;;
esac
''');
  final service = PenWifiBackend(helper.path);
  try {
    await service.start();
    check(service.currentSnapshot.networks.length == 5, 'Live helper snapshot');
    final network = snapshot.networks.firstWhere((n) => n.ssid == '示例');
    await service.connect(network, password: 'example-password');
    final arguments = await File('${directory.path}/arguments').readAsString();
    check(!arguments.contains('example-password'), 'Password absent from argv');
    check(
      arguments.contains('e7a4bae4be8b'),
      'SSID transmitted as validated bytes',
    );
    try {
      await service.setWirelessEnabled(true);
      throw StateError('Failure silently accepted');
    } catch (error) {
      check(
        error.toString().contains('(7)'),
        'Firmware rejection reaches caller',
      );
      check(
        !error.toString().contains('sensitive'),
        'Backend stderr is redacted',
      );
    }
  } finally {
    await service.dispose();
    await directory.delete(recursive: true);
  }
  print(
    'Pen Wi-Fi parsing, radio state, profile merge, DHCP state and secret transport passed',
  );
}
