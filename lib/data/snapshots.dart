import 'dart:io';
import 'dart:typed_data';

import '../domain/channel.dart';
import '../domain/profile.dart';
import 'profile_store.dart';

/// Identifica o cartão (nome e categoria), não a versão: a foto continua
/// valendo quando a versão preferida muda.
String snapshotKey(Channel card) => '${card.group ?? ''}\u0000${card.name}';

/// Nome de arquivo sem nada da lista (FNV-1a de 64 bits em hexadecimal).
String snapshotFileName(String key) {
  int h = 0xcbf29ce484222325;
  for (final int b in key.codeUnits) {
    h ^= b;
    h *= 0x100000001b3;
  }
  return '${h.toUnsigned(64).toRadixString(16).padLeft(16, '0')}.jpg';
}

String _snapDirPath(Profile p) => '${dataDir().path}/snap_${p.id}';

void deleteSnapshots(Profile p) {
  final Directory d = Directory(_snapDirPath(p));
  if (d.existsSync()) d.deleteSync(recursive: true);
}

/// Fotos do que está passando nos canais ao vivo, uma por cartão; a data do
/// arquivo é a hora da foto.
class SnapshotStore {
  SnapshotStore(this.dir) {
    dir.createSync(recursive: true);
  }

  factory SnapshotStore.forProfile(Profile p) =>
      SnapshotStore(Directory(_snapDirPath(p)));

  final Directory dir;
  final Map<String, DateTime?> _taken = <String, DateTime?>{};
  final Map<String, bool> _second = <String, bool>{};

  File fileFor(String key) => File('${dir.path}/${snapshotFileName(key)}');

  /// A segunda foto, tirada logo depois da primeira (pode não haver).
  File secondFor(String key) => File(
    '${dir.path}/${snapshotFileName(key).replaceFirst('.jpg', 'b.jpg')}',
  );

  /// Se há a segunda foto.
  bool hasSecond(String key) =>
      _second[key] ??= takenAt(key) != null && secondFor(key).existsSync();

  /// Quando a foto foi tirada (null se não há).
  DateTime? takenAt(String key) {
    if (_taken.containsKey(key)) return _taken[key];
    final File f = fileFor(key);
    return _taken[key] = f.existsSync() ? f.lastModifiedSync() : null;
  }

  void save(String key, Uint8List bytes, {Uint8List? second, DateTime? now}) {
    final DateTime at = now ?? DateTime.now();
    final File b = secondFor(key);
    if (second == null) {
      if (b.existsSync()) b.deleteSync();
    } else {
      _write(b, second, at);
    }
    _write(fileFor(key), bytes, at);
    _taken[key] = at;
    _second[key] = second != null;
  }

  static void _write(File f, Uint8List bytes, DateTime at) {
    final File tmp = File('${f.path}.tmp');
    tmp.writeAsBytesSync(bytes, flush: true);
    tmp.renameSync(f.path);
    f.setLastModifiedSync(at);
  }

  /// Apaga fotos mais velhas que [maxAge] (canais que saíram da lista).
  void prune({Duration maxAge = const Duration(days: 7), DateTime? now}) {
    final DateTime limit = (now ?? DateTime.now()).subtract(maxAge);
    for (final FileSystemEntity e in dir.listSync()) {
      if (e is File && e.lastModifiedSync().isBefore(limit)) e.deleteSync();
    }
    _taken.clear();
    _second.clear();
  }
}

/// Próximo cartão a fotografar: primeiro os que estão na tela sem foto,
/// depois os da tela com foto mais velha que [refresh], depois os de fora da
/// tela na mesma ordem. Cartões em [failedUntil] esperam a vez deles, e os
/// de [busy] já estão sendo fotografados.
Channel? nextSnapshot({
  required List<Channel> cards,
  required Set<String> visible,
  required DateTime? Function(String key) takenAt,
  required Map<String, DateTime> failedUntil,
  required DateTime now,
  Set<String> busy = const <String>{},
  Duration refresh = const Duration(minutes: 5),
}) {
  bool waiting(String k) =>
      busy.contains(k) || (failedUntil[k]?.isAfter(now) ?? false);
  Channel? best(bool onScreen) {
    Channel? oldest;
    DateTime? oldestAt;
    for (final Channel c in cards) {
      final String k = snapshotKey(c);
      if (visible.contains(k) != onScreen || waiting(k)) continue;
      final DateTime? at = takenAt(k);
      if (at == null) return c;
      if (now.difference(at) < refresh) continue;
      if (oldestAt == null || at.isBefore(oldestAt)) {
        oldest = c;
        oldestAt = at;
      }
    }
    return oldest;
  }

  return best(true) ?? best(false);
}

/// Prazo de [nextSnapshot] numa volta do segundo plano começada em [start]:
/// entram as fotos tiradas até 5 min antes da volta (as mais novas vieram
/// agora do carrossel ou do player), e nada se repete na mesma volta.
Duration lapRefresh(DateTime start, DateTime now) =>
    now.difference(start) + const Duration(minutes: 5);
