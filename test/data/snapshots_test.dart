import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:bukanero/data/snapshots.dart';
import 'package:bukanero/domain/channel.dart';

Channel _ch(String name) =>
    Channel(name: name, url: 'http://example.test/$name', group: 'Abertos');

void main() {
  final DateTime now = DateTime(2026, 12, 6, 20);

  test('nome do arquivo é estável e não leva o nome do canal', () {
    final String a = snapshotFileName(snapshotKey(_ch('Canal Um')));
    expect(a, snapshotFileName(snapshotKey(_ch('Canal Um'))));
    expect(a, isNot(snapshotFileName(snapshotKey(_ch('Canal Dois')))));
    expect(a, matches(RegExp(r'^[0-9a-f]{16}\.jpg$')));
    // Nenhum nome com sinal de menos (metade dos hashes tem o bit alto).
    for (int i = 0; i < 200; i++) {
      expect(
        snapshotFileName(snapshotKey(_ch('Canal $i'))),
        matches(RegExp(r'^[0-9a-f]{16}\.jpg$')),
      );
    }
  });

  group('nextSnapshot', () {
    final List<Channel> cards = <Channel>[_ch('A'), _ch('B'), _ch('C')];
    String k(String n) => snapshotKey(_ch(n));

    test('na tela sem foto vem antes de fora da tela', () {
      final Channel? c = nextSnapshot(
        cards: cards,
        visible: <String>{k('C')},
        takenAt: (_) => null,
        failedUntil: <String, DateTime>{},
        now: now,
      );
      expect(c?.name, 'C');
    });

    test('foto recente não repete; a mais velha da tela atualiza', () {
      final Map<String, DateTime> taken = <String, DateTime>{
        k('A'): now.subtract(const Duration(minutes: 2)),
        k('B'): now.subtract(const Duration(minutes: 30)),
        k('C'): now.subtract(const Duration(minutes: 20)),
      };
      final Channel? c = nextSnapshot(
        cards: cards,
        visible: <String>{k('A'), k('B'), k('C')},
        takenAt: (String key) => taken[key],
        failedUntil: <String, DateTime>{},
        now: now,
      );
      expect(c?.name, 'B');
    });

    test('canal sendo fotografado pelo outro player fica de fora', () {
      final Channel? c = nextSnapshot(
        cards: cards,
        visible: <String>{k('A'), k('B')},
        takenAt: (_) => null,
        failedUntil: <String, DateTime>{},
        busy: <String>{k('A')},
        now: now,
      );
      expect(c?.name, 'B');
    });

    test('canal que falhou espera a vez; tudo em dia devolve null', () {
      final Map<String, DateTime> taken = <String, DateTime>{
        k('A'): now,
        k('B'): now,
      };
      expect(
        nextSnapshot(
          cards: cards,
          visible: <String>{k('C')},
          takenAt: (String key) => taken[key],
          failedUntil: <String, DateTime>{
            k('C'): now.add(const Duration(minutes: 5)),
          },
          now: now,
        ),
        isNull,
      );
    });
  });

  test('guarda, lê a hora e apaga as velhas', () {
    final Directory dir = Directory.systemTemp.createTempSync('snap_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final SnapshotStore s = SnapshotStore(dir);
    final String a = snapshotKey(_ch('A'));
    final String b = snapshotKey(_ch('B'));
    expect(s.takenAt(a), isNull);
    s.save(a, Uint8List.fromList(<int>[1, 2, 3]), now: now);
    s.save(
      b,
      Uint8List.fromList(<int>[4]),
      now: now.subtract(const Duration(days: 10)),
    );
    expect(s.takenAt(a), now);
    s.prune(now: now);
    expect(s.fileFor(a).existsSync(), isTrue);
    expect(s.fileFor(b).existsSync(), isFalse);
    expect(s.takenAt(b), isNull);
    s.clear();
    expect(s.fileFor(a).existsSync(), isFalse);
    expect(s.takenAt(a), isNull);
  });

  test('segunda foto: guarda junto e some quando não vem', () {
    final Directory dir = Directory.systemTemp.createTempSync('snap_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final SnapshotStore s = SnapshotStore(dir);
    final String a = snapshotKey(_ch('A'));
    expect(s.hasSecond(a), isFalse);
    s.save(
      a,
      Uint8List.fromList(<int>[1]),
      second: Uint8List.fromList(<int>[2]),
      now: now,
    );
    expect(s.hasSecond(a), isTrue);
    expect(s.secondFor(a).readAsBytesSync(), <int>[2]);
    s.save(a, Uint8List.fromList(<int>[3]), now: now);
    expect(s.hasSecond(a), isFalse);
    expect(s.secondFor(a).existsSync(), isFalse);
  });

  test('memória: fora do ar por 24 h e a versão que abriu primeiro', () {
    final Directory dir = Directory.systemTemp.createTempSync('snap_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final SnapshotStore s = SnapshotStore(dir);
    final String card = snapshotKey(_ch('A'));
    final List<Channel> vs = <Channel>[_ch('A HD'), _ch('A FHD'), _ch('A 4K')];
    expect(s.versionsToTry(card, vs).map((Channel c) => c.name), <String>[
      'A HD',
      'A FHD',
      'A 4K',
    ]);
    final DateTime today = DateTime.now();
    s.markDead(vs[0].url, now: today);
    s.markGood(card, vs[2].url);
    expect(s.isDead(vs[0].url, now: today), isTrue);
    expect(
      s.isDead(vs[0].url, now: today.add(const Duration(hours: 25))),
      isFalse,
    );
    // Lida de novo do disco, como na próxima abertura do carrossel.
    final SnapshotStore again = SnapshotStore(dir);
    expect(again.versionsToTry(card, vs).map((Channel c) => c.name), <String>[
      'A 4K',
      'A FHD',
    ]);
    // Apagar as fotos e limpar as velhas não apagam a memória.
    again.clear();
    again.prune(now: now.add(const Duration(days: 30)));
    expect(SnapshotStore(dir).versionsToTry(card, vs).first.name, 'A 4K');
    // A versão abriu de novo: sai do fora do ar.
    again.markGood(card, vs[0].url);
    expect(again.isDead(vs[0].url), isFalse);
  });

  test('cartão com todas as versões fora do ar fica sem tentativas', () {
    final Directory dir = Directory.systemTemp.createTempSync('snap_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final SnapshotStore s = SnapshotStore(dir);
    final Channel c = _ch('B');
    s.markDead(c.url);
    expect(s.versionsToTry(snapshotKey(c), <Channel>[c]), isEmpty);
    s.clearDead();
    expect(s.versionsToTry(snapshotKey(c), <Channel>[c]), hasLength(1));
  });
}
