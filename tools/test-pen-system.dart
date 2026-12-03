import 'dart:io';

import '../../denial/packages/denial_flutter_sdk/lib/src/services/pen_system_backend.dart';
import '../../denial/packages/denial_flutter_sdk/lib/src/models/logind.dart';

Future<void> main() async {
  final directory = await Directory.systemTemp.createTemp('denial-pen-power-');
  final helper = File('${directory.path}/helper.sh');
  await helper.writeAsString('''
case "\$1" in
  status) cat "${directory.path}/status.json" ;;
  Reboot|PowerOff) printf '%s' "\$1" >"${directory.path}/requested" ;;
  *) exit 64 ;;
esac
''');
  final status = File('${directory.path}/status.json');
  final service = PenSystemBackend(helper.path);
  void check(bool value, String message) {
    if (!value) throw StateError(message);
  }

  try {
    await status.writeAsString(
      '{"Reboot":"yes","PowerOff":"yes","Suspend":"na","Hibernate":"na"}',
    );
    await service.start();
    check(
      service.currentSnapshot.serviceAvailable,
      'Firmware service is available',
    );
    check(
      service.currentSnapshot.capabilityFor(LogindAction.reboot).canRequest,
      'Reboot is available',
    );
    check(
      !service.currentSnapshot.capabilityFor(LogindAction.suspend).canRequest,
      'Suspend remains unsupported',
    );
    try {
      await service.perform(LogindAction.suspend);
      throw StateError('Unsupported action was executed');
    } on LogindActionUnavailableException {
      /* expected */
    }
    check(
      !File('${directory.path}/requested').existsSync(),
      'Unsupported action never reaches firmware',
    );
    await service.perform(LogindAction.reboot);
    check(
      await File('${directory.path}/requested').readAsString() == 'Reboot',
      'Exact action is delivered',
    );
    await status.writeAsString('{"Reboot":"no","PowerOff":"no"}');
    try {
      await service.perform(LogindAction.powerOff);
      throw StateError('OTA-inhibited action was executed');
    } on LogindActionUnavailableException {
      /* expected */
    }
    check(
      await File('${directory.path}/requested').readAsString() == 'Reboot',
      'Capability is rechecked before acting',
    );
    await status.writeAsString('broken JSON');
    await service.refresh();
    check(
      !service.currentSnapshot.serviceAvailable,
      'Corrupt status fails closed',
    );
    await service.dispose();
    await service.refresh();
    print(
      'Pen system capability, unsupported action, dispatch, OTA guard, corrupt status and disposal checks passed',
    );
  } finally {
    await service.dispose();
    await directory.delete(recursive: true);
  }
}
