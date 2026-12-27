import 'dart:io';

import 'package:bukanero/data/profile_store.dart';
import 'package:bukanero/domain/profile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('bukanero_perfis');
    useDataDirForTest(dir);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('perfis gravados voltam iguais e sem sobra de arquivo', () {
    saveProfiles(<Profile>[
      const Profile(id: 'a', name: 'Casa', url: 'http://example.test/lista'),
    ]);
    expect(loadProfiles().single.name, 'Casa');
    expect(
      dir.listSync().where((FileSystemEntity e) => e.path.endsWith('.tmp')),
      isEmpty,
    );
  });

  test('gravação interrompida não estraga o arquivo anterior', () {
    final File f = File('${dir.path}/x');
    writeSafely(f, 'bom');
    // Uma pasta no lugar do temporário faz a gravação falhar.
    Directory('${f.path}.tmp').createSync();
    expect(() => writeSafely(f, 'novo'), throwsA(isA<FileSystemException>()));
    expect(f.readAsStringSync(), 'bom');
  });

  test('arquivo ilegível é guardado antes de recomeçar', () {
    saveProfiles(<Profile>[]);
    final File f = dir.listSync().whereType<File>().single;
    f.writeAsStringSync('[{"id":"a"');
    expect(loadProfiles(), isEmpty);
    expect(File('${f.path}.broken').readAsStringSync(), '[{"id":"a"');
  });
}
