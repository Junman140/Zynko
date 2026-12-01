import 'package:flutter_test/flutter_test.dart';
import 'package:control_hub/hub_program_output_service.dart';

void main() {
  group('HubProgramOutputService', () {
    test('updates normalized settings, audits, emits, and broadcasts', () {
      final audit = <String>[];
      final broadcasts = <String>[];
      var emits = 0;
      final service = HubProgramOutputService(
        initialName: 'hub',
        canAct: (_) => true,
        recordAction: (source, {required action}) =>
            audit.add('$source:$action'),
        emit: () => emits++,
        broadcast: broadcasts.add,
      );

      service.update(
        name: '  Main  ',
        format: ' 1080p30 ',
        path: ' NDI ',
        controllerId: 'remote-1',
      );

      expect(service.name, 'Main');
      expect(service.format, '1080p30');
      expect(service.path, 'NDI');
      expect(audit, ['remote-1:program-output-settings']);
      expect(emits, 1);
      expect(broadcasts, ['remote-1']);
    });

    test('rejects unauthorized updates and ignores blank fields', () {
      final audit = <String>[];
      var emits = 0;
      final service = HubProgramOutputService(
        initialName: 'hub',
        canAct: (_) => false,
        recordAction: (source, {required action}) => audit.add(action),
        emit: () => emits++,
        broadcast: (_) {},
      );

      service.update(name: 'Changed', controllerId: 'locked');
      expect(service.name, 'hub');
      expect(audit, isEmpty);
      expect(emits, 0);

      final allowed = HubProgramOutputService(
        initialName: 'kept',
        canAct: (_) => true,
        recordAction: (_, {required action}) {},
        emit: () {},
        broadcast: (_) {},
      );
      allowed.update(name: '  ', format: '');
      expect(allowed.name, 'kept');
      expect(allowed.format, '720p30');
    });

    test('requested changes broadcast once and defaults can be restored', () {
      final broadcasts = <String>[];
      final service = HubProgramOutputService(
        initialName: 'custom',
        canAct: (_) => true,
        recordAction: (_, {required action}) {},
        emit: () {},
        broadcast: broadcasts.add,
      );

      service.setRequested(true);
      service.setRequested(true);
      service.resetDefaults('host');

      expect(service.requested, isTrue);
      expect(service.name, 'host');
      expect(service.format, '720p30');
      expect(service.path, 'NDI + localhost');
      expect(broadcasts, ['hub']);
    });
  });
}
