import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../data/epg.dart';
import '../data/snapshots.dart';
import '../domain/channel.dart';
import '../l10n/tr.dart';
import 'cover_image.dart';
import 'snapshot_player.dart';

/// Abre o carrossel do ao vivo: fotos do que está passando em [channels]
/// (cartões, na ordem da lista), [screens] canais por vez (o usuário muda
/// na tela, e a escolha volta em [onScreens]). Abre rolado em [offset] e
/// devolve a rolagem em [onOffset] ao fechar. Devolve o cartão clicado, ou
/// null.
Future<Channel?> showCarousel(
  BuildContext context, {
  required List<Channel> channels,
  required SnapshotStore store,
  required List<Channel> Function(Channel card) versionsOf,
  required Programme? Function(Channel card) nowOn,
  required int screens,
  double offset = 0,
  ValueChanged<double>? onOffset,
  Duration expire = const Duration(minutes: 30),
  ValueChanged<int>? onScreens,
  bool preview = false,
  ValueChanged<bool>? onPreview,
  double volume = 100,
}) {
  return showDialog<Channel>(
    context: context,
    builder: (BuildContext ctx) => Dialog.fullscreen(
      child: _CarouselPage(
        channels: channels,
        store: store,
        versionsOf: versionsOf,
        nowOn: nowOn,
        screens: screens,
        offset: offset,
        onOffset: onOffset,
        expire: expire,
        onScreens: onScreens,
        preview: preview,
        onPreview: onPreview,
        volume: volume,
      ),
    ),
  );
}

/// "agora", "há 5 min", "há 2 h", "há 3 d".
String snapshotAge(DateTime at, DateTime now) {
  final Duration d = now.difference(at);
  if (d.inMinutes < 1) return tr.ageNow;
  if (d.inHours < 1) return tr.ageMinutes(d.inMinutes);
  if (d.inDays < 1) return tr.ageHours(d.inHours);
  return tr.ageDays(d.inDays);
}

class _CarouselPage extends StatefulWidget {
  const _CarouselPage({
    required this.channels,
    required this.store,
    required this.versionsOf,
    required this.nowOn,
    required this.screens,
    required this.offset,
    required this.onOffset,
    required this.expire,
    required this.onScreens,
    required this.preview,
    required this.onPreview,
    required this.volume,
  });

  final List<Channel> channels;
  final SnapshotStore store;
  final List<Channel> Function(Channel card) versionsOf;
  final Programme? Function(Channel card) nowOn;

  /// Quantos canais abrir ao mesmo tempo (1 a [maxScreens]).
  final int screens;
  static const int maxScreens = 5;
  final double offset;
  final ValueChanged<double>? onOffset;

  /// Foto mais velha que isto some do cartão (fica o logo até a nova).
  final Duration expire;
  final ValueChanged<int>? onScreens;

  /// Prévia ao passar o mouse: o cartão parado sob o mouse toca ali mesmo.
  final bool preview;
  final ValueChanged<bool>? onPreview;

  /// Volume da prévia: o mesmo do player principal (0 a 100).
  final double volume;

  @override
  State<_CarouselPage> createState() => _CarouselPageState();
}

class _CarouselPageState extends State<_CarouselPage> {
  // Cartões montados agora (na tela ou quase): têm a vez na fila.
  final Set<String> _visible = <String>{};
  final Map<String, DateTime> _failedUntil = <String, DateTime>{};
  final Set<String> _failed = <String>{};
  // Cartões com todas as versões fora do ar (404 nas últimas 24 h): saem da
  // fila até o Atualizar.
  late final Set<String> _offAir = <String>{
    for (final Channel c in _order)
      if (_tries(c).isEmpty) snapshotKey(c),
  };
  // Muda a cada foto nova, para o cartão recarregar o arquivo.
  final Map<String, int> _version = <String, int>{};
  late final List<(String, List<Channel>)> _rows = _byGroup(widget.channels);
  // Os cartões em sequência; o primeiro de cada categoria leva o nome dela.
  late final List<(Channel, String?)> _cells = <(Channel, String?)>[
    for (final (String group, List<Channel> cards) in _rows)
      for (int i = 0; i < cards.length; i++) (cards[i], i == 0 ? group : null),
  ];
  static const double _headerHeight = 26;
  // A fila anda na ordem em que os cartões aparecem na tela.
  late final List<Channel> _order = <Channel>[
    for (final (Channel c, String? _) in _cells) c,
  ];
  // Sendo fotografados agora: chave -> nome.
  final Map<String, String> _busy = <String, String>{};
  late int _screens = widget.screens.clamp(1, _CarouselPage.maxScreens);
  int _workers = 0;
  // Fotografando agora: player -> cartão. A prévia usa uma das cargas.
  final Map<SnapshotPlayer, String> _grabbing = <SnapshotPlayer, String>{};
  // A prévia ocupa uma das cargas desde que começa até a conexão dela
  // fechar. Alguns servidores derrubam a conexão mais antiga uns 30 s depois
  // de abrir outra (medido com uma lista real): a prévia reabre sozinha.
  int _previewHolds = 0;
  int get _limit => _screens - (_previewHolds > 0 ? 1 : 0);
  // Duas conexões nunca abrem no mesmo instante: alguns servidores travam
  // com pedidos colados, mesmo dentro do número de telas.
  static const Duration _openGap = Duration(milliseconds: 800);
  // Depois de fechar uma conexão, o servidor leva um pouco para liberá-la.
  static const Duration _releaseGap = Duration(seconds: 1);
  DateTime _lastOpen = DateTime(2000);
  late bool _preview = widget.preview;
  // Prévia: o cartão sob o mouse (espera meio segundo parado) e o que toca.
  Timer? _hoverTimer;
  String? _hoverKey;
  Channel? _previewing;
  bool _previewShown = false;
  int _previewToken = 0;
  Player? _pv;
  VideoController? _pvc;
  final GlobalKey _previewFrame = GlobalKey();
  // Botão Atualizar: fotos de antes disto entram na fila como vencidas.
  DateTime? _forcedAt;
  final Set<SnapshotPlayer> _players = <SnapshotPlayer>{};
  bool _closed = false;
  Timer? _clock;
  late final ScrollController _scroll = ScrollController(
    initialScrollOffset: widget.offset,
  );
  // Guardada a cada rolagem: no dispose a grade já soltou o controle.
  late double _offset = widget.offset;

  static List<(String, List<Channel>)> _byGroup(List<Channel> cs) {
    final Map<String, List<Channel>> m = <String, List<Channel>>{};
    for (final Channel c in cs) {
      (m[c.group ?? ''] ??= <Channel>[]).add(c);
    }
    return <(String, List<Channel>)>[
      for (final MapEntry<String, List<Channel>> e in m.entries)
        (e.key, e.value),
    ];
  }

  @override
  void initState() {
    super.initState();
    // Atualiza o "há X min" dos cartões.
    _clock = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    _scroll.addListener(() => _offset = _scroll.offset);
    _startWorkers();
  }

  void _startWorkers() {
    while (_workers < _screens) {
      _workers++;
      unawaited(_run());
    }
  }

  @override
  void dispose() {
    _closed = true;
    _clock?.cancel();
    _hoverTimer?.cancel();
    unawaited(_pv?.dispose());
    widget.onOffset?.call(_offset);
    _scroll.dispose();
    // Fecha as conexões já, mesmo no meio de uma foto: o player principal
    // vai voltar a tocar.
    for (final SnapshotPlayer p in _players) {
      unawaited(p.dispose());
    }
    super.dispose();
  }

  /// Um canal por vez, enquanto a tela estiver aberta. Cada um destes é
  /// uma conexão no servidor.
  Future<void> _run() async {
    final SnapshotPlayer grabber = SnapshotPlayer();
    _players.add(grabber);
    try {
      // Dá tempo do servidor liberar a conexão do player principal.
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      // Com menos cargas escolhidas, os que sobram saem depois da foto.
      while (!_closed && _workers <= _screens) {
        await _grabNext(grabber);
      }
    } finally {
      _workers--;
      _players.remove(grabber);
      unawaited(grabber.dispose());
    }
  }

  Future<void> _grabNext(SnapshotPlayer grabber) async {
    // Todas as cargas em uso (uma pode ser da prévia): espera a vez.
    if (_grabbing.length >= _limit) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      return;
    }
    final Channel? c = nextSnapshot(
      cards: _order,
      visible: _visible,
      takenAt: _queueTakenAt,
      failedUntil: _failedUntil,
      busy: <String>{
        ..._busy.keys,
        ..._offAir,
        if (_previewing case final Channel p) snapshotKey(p),
      },
      now: DateTime.now(),
    );
    if (c == null) {
      await Future<void>.delayed(const Duration(seconds: 1));
      return;
    }
    final String key = snapshotKey(c);
    setState(() => _busy[key] = c.name);
    _grabbing[grabber] = key;
    List<Uint8List> img = const <Uint8List>[];
    bool aborted = false;
    // A última versão que abriu (ou a do player); se não abrir, a seguinte.
    for (final Channel v in _tries(c).take(2)) {
      await _spaceOpen();
      // Enquanto esperava, a prévia pegou a vez.
      if (_closed) return;
      if (_grabbing.length > _limit) {
        aborted = true;
        break;
      }
      final ({List<Uint8List> shots, bool notFound, bool aborted}) r =
          await grabber.grab(v.url);
      if (_closed) return;
      if (r.aborted) {
        aborted = true;
        break;
      }
      img = r.shots;
      if (img.isNotEmpty) {
        widget.store.markGood(key, v.url);
        break;
      }
      if (r.notFound) widget.store.markDead(v.url);
    }
    _grabbing.remove(grabber);
    if (_closed) return;
    if (aborted) {
      // Deu a vez à prévia: volta para a fila sem contar como falha.
      setState(() => _busy.remove(key));
      return;
    }
    setState(() {
      _busy.remove(key);
      if (_tries(c).isEmpty) _offAir.add(key);
      if (img.isEmpty) {
        _failed.add(key);
        _failedUntil[key] = DateTime.now().add(const Duration(minutes: 10));
      } else {
        widget.store.save(
          key,
          img.first,
          second: img.length > 1 ? img[1] : null,
        );
        _failed.remove(key);
        _version[key] = (_version[key] ?? 0) + 1;
      }
    });
  }

  /// Hora da foto para a fila. Sem foto à mostra (vencida, ou de antes do
  /// Atualizar) conta como sem foto: entra na ordem dos cartões, não na da
  /// foto mais velha.
  DateTime? _queueTakenAt(String key) {
    final DateTime? at = _shownAt(key);
    final DateTime? forced = _forcedAt;
    if (at == null || forced == null || !at.isBefore(forced)) return at;
    return null;
  }

  void _setScreens(int? n) {
    if (n == null || n == _screens) return;
    setState(() => _screens = n);
    widget.onScreens?.call(n);
    _startWorkers();
  }

  /// Espera a vez de abrir uma conexão: [_openGap] depois da anterior.
  Future<void> _spaceOpen() async {
    while (true) {
      final Duration wait = _lastOpen.add(_openGap).difference(DateTime.now());
      if (wait <= Duration.zero) break;
      await Future<void>.delayed(wait);
    }
    _lastOpen = DateTime.now();
  }

  void _setPreview(bool on) {
    setState(() => _preview = on);
    widget.onPreview?.call(on);
    if (!on) {
      _hoverKey = null;
      _hoverTimer?.cancel();
      unawaited(_stopPreview());
    }
  }

  /// Mouse entrou ou saiu de um cartão: parado meio segundo, a prévia
  /// começa; saindo, para.
  void _hover(Channel c, bool inside) {
    if (!_preview || _closed) return;
    final String key = snapshotKey(c);
    if (inside) {
      if (_hoverKey == key) return;
      _hoverKey = key;
      _hoverTimer?.cancel();
      _hoverTimer = Timer(const Duration(milliseconds: 500), () {
        if (_hoverKey == key) unawaited(_startPreview(c));
      });
    } else if (_hoverKey == key) {
      _hoverKey = null;
      _hoverTimer?.cancel();
      unawaited(_stopPreview());
    }
  }

  Future<void> _startPreview(Channel c) async {
    if (_closed) return;
    if (_previewing != null) await _stopPreview();
    if (_closed) return;
    final int token = ++_previewToken;
    final String key = snapshotKey(c);
    _previewHolds++;
    setState(() {
      _previewing = c;
      _previewShown = false;
    });
    // Com todas as cargas ocupadas, a foto que começou por último para, e a
    // prévia só abre depois da conexão dela fechar.
    if (_grabbing.length > _limit) {
      await _grabbing.keys.last.abort();
      await Future<void>.delayed(_releaseGap);
    }
    final Player p = _pv ??= Player();
    _pvc ??= VideoController(p);
    await p.setVolume(widget.volume);
    for (final Channel v in _tries(c).take(2)) {
      if (token != _previewToken || _closed) return;
      await _spaceOpen();
      if (token != _previewToken || _closed) return;
      bool failed = false;
      final StreamSubscription<String> err = p.stream.error.listen(
        (String _) => failed = true,
      );
      try {
        await p.open(Media(v.url));
        final DateTime limit = DateTime.now().add(const Duration(seconds: 12));
        while (token == _previewToken &&
            !_closed &&
            !failed &&
            DateTime.now().isBefore(limit)) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          if ((p.state.width ?? 0) > 0 &&
              p.state.position >= const Duration(milliseconds: 300)) {
            break;
          }
        }
      } on Object {
        failed = true;
      } finally {
        await err.cancel();
      }
      if (token != _previewToken || _closed) return;
      if (failed || (p.state.width ?? 0) == 0) continue;
      setState(() => _previewShown = true);
      widget.store.markGood(key, v.url);
      unawaited(_snapPreview(c, token));
      unawaited(_watchPreview(p, v.url, token));
      return;
    }
    // Nenhuma versão abriu: o cartão fica como estava.
    if (token == _previewToken) unawaited(_stopPreview());
  }

  /// Prévia parada (o servidor derrubou a conexão): reabre o canal, quantas
  /// vezes precisar, enquanto o mouse estiver no cartão.
  Future<void> _watchPreview(Player p, String url, int token) async {
    Duration last = p.state.position;
    int still = 0;
    while (token == _previewToken && !_closed) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (token != _previewToken || _closed) return;
      final Duration now = p.state.position;
      still = now > last ? 0 : still + 1;
      last = now;
      // 2 s parada; depois de reabrir, espera até 10 s pela imagem.
      if (still < (last == Duration.zero ? 20 : 4)) continue;
      still = 0;
      await _spaceOpen();
      if (token != _previewToken || _closed) return;
      await p.open(Media(url));
      last = Duration.zero;
    }
  }

  /// Aproveita a prévia para a foto do cartão (duas, com 1 s entre elas).
  Future<void> _snapPreview(Channel c, int token) async {
    final String key = snapshotKey(c);
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (token != _previewToken || _closed) return;
    final (int, int, Uint8List)? a = await grabFrame(
      _previewFrame,
      _CarouselCard.width,
    );
    if (a == null) return;
    await Future<void>.delayed(const Duration(seconds: 1));
    final (int, int, Uint8List)? b = token == _previewToken && !_closed
        ? await grabFrame(_previewFrame, _CarouselCard.width)
        : null;
    final List<Uint8List> shots = await encodeFrames(<(int, int, Uint8List)>[
      a,
      ?b,
    ]);
    if (_closed || shots.isEmpty) return;
    widget.store.save(
      key,
      shots.first,
      second: shots.length > 1 ? shots[1] : null,
    );
    setState(() {
      _failed.remove(key);
      _failedUntil.remove(key);
      _version[key] = (_version[key] ?? 0) + 1;
    });
  }

  Future<void> _stopPreview() async {
    _previewToken++;
    if (_previewing == null) return;
    if (!_closed) {
      setState(() {
        _previewing = null;
        _previewShown = false;
      });
    }
    await _pv?.stop();
    // As fotos só voltam a usar esta carga depois do servidor liberá-la.
    await Future<void>.delayed(_releaseGap);
    _previewHolds--;
  }

  /// Apaga as fotos: os cartões voltam ao logo e a fila recomeça.
  void _clearAll() => setState(() {
    widget.store.clear();
    _failed.clear();
    _failedUntil.clear();
    _forcedAt = null;
    for (final Channel c in widget.channels) {
      final String key = snapshotKey(c);
      _version[key] = (_version[key] ?? 0) + 1;
    }
  });

  void _refreshAll() => setState(() {
    _forcedAt = DateTime.now();
    _failedUntil.clear();
    // Os fora do ar podem ter voltado.
    widget.store.clearDead();
    _offAir.clear();
  });

  List<Channel> _tries(Channel c) =>
      widget.store.versionsToTry(snapshotKey(c), widget.versionsOf(c));

  /// Hora da foto, se ela ainda vale para aparecer no cartão.
  DateTime? _shownAt(String key) {
    final DateTime? at = widget.store.takenAt(key);
    if (at == null || DateTime.now().difference(at) >= widget.expire) {
      return null;
    }
    return at;
  }

  int get _withImage => widget.channels
      .where((Channel c) => _shownAt(snapshotKey(c)) != null)
      .length;

  Widget _card(Channel c) {
    final String key = snapshotKey(c);
    final bool previewing =
        _previewing != null && snapshotKey(_previewing!) == key;
    return _CarouselCard(
      key: ValueKey<String>(key),
      channel: c,
      file: widget.store.fileFor(key),
      second: widget.store.hasSecond(key) ? widget.store.secondFor(key) : null,
      takenAt: _shownAt(key),
      version: _version[key] ?? 0,
      loading: _busy.containsKey(key) || (previewing && !_previewShown),
      preview: previewing && _previewShown ? _pvc : null,
      previewKey: _previewFrame,
      onHover: (bool inside) => _hover(c, inside),
      failed: _failed.contains(key) || _offAir.contains(key),
      offAir: _offAir.contains(key),
      programme: widget.nowOn(c),
      onShown: () => _visible.add(key),
      onHidden: () {
        _visible.remove(key);
        // Rolou para longe com a prévia tocando: para (depois do quadro, o
        // cartão está saindo da árvore agora).
        if (_hoverKey == key) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_hoverKey == key) _hover(c, false);
          });
        }
      },
      onTap: () => Navigator.pop(context, c),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData t = Theme.of(context);
    // Só rola para baixo: no computador a roda do mouse não rola fileiras
    // para o lado. Uma grade só, em sequência; o nome da categoria vai em
    // cima do primeiro cartão dela (categorias pequenas não deixam buracos).
    final bool titles = _rows.length > 1;
    final double header = titles ? _headerHeight : 0;
    final SliverGridDelegate grid = SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: _CarouselCard.width,
      mainAxisExtent: _CarouselCard.height + header,
      crossAxisSpacing: 12,
      mainAxisSpacing: 12,
    );
    final Widget body = widget.channels.isEmpty
        ? Center(child: Text(tr.carouselEmpty))
        : CustomScrollView(
            controller: _scroll,
            slivers: <Widget>[
              SliverPadding(
                padding: const EdgeInsets.all(16),
                sliver: SliverGrid.builder(
                  gridDelegate: grid,
                  itemCount: _cells.length,
                  itemBuilder: (BuildContext ctx, int i) {
                    final (Channel c, String? group) = _cells[i];
                    if (!titles) return _card(c);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        SizedBox(
                          height: header,
                          child: group == null
                              ? null
                              : Text(
                                  group,
                                  style: t.textTheme.titleSmall,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                        ),
                        Expanded(child: _card(c)),
                      ],
                    );
                  },
                ),
              ),
            ],
          );
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: tr.close,
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(tr.carousel),
        actions: <Widget>[
          Tooltip(
            message: tr.carouselPreviewHint,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => _setPreview(!_preview),
              child: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Checkbox(
                      value: _preview,
                      onChanged: (bool? on) => _setPreview(on ?? false),
                    ),
                    Text(tr.carouselPreview, style: t.textTheme.bodyMedium),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Tooltip(
            message: tr.carouselLoadsHint,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(tr.carouselLoads, style: t.textTheme.bodyMedium),
                const SizedBox(width: 8),
                DropdownButton<int>(
                  value: _screens,
                  underline: const SizedBox.shrink(),
                  items: <DropdownMenuItem<int>>[
                    for (int n = 1; n <= _CarouselPage.maxScreens; n++)
                      DropdownMenuItem<int>(value: n, child: Text('$n')),
                  ],
                  onChanged: _setScreens,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: tr.carouselClear,
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: _clearAll,
          ),
          IconButton(
            tooltip: tr.carouselRefresh,
            icon: const Icon(Icons.refresh),
            onPressed: _refreshAll,
          ),
          const SizedBox(width: 8),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(24),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                <String>[
                  tr.carouselProgress(_withImage, widget.channels.length),
                  if (_busy.isNotEmpty)
                    tr.carouselUpdating(_busy.values.join(', ')),
                ].join(' · '),
                style: t.textTheme.bodySmall?.copyWith(
                  color: t.colorScheme.onSurfaceVariant,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
      ),
      body: body,
    );
  }
}

class _CarouselCard extends StatefulWidget {
  const _CarouselCard({
    required this.channel,
    required this.file,
    required this.takenAt,
    required this.version,
    required this.second,
    required this.loading,
    required this.preview,
    required this.previewKey,
    required this.onHover,
    required this.failed,
    required this.offAir,
    required this.programme,
    required this.onShown,
    required this.onHidden,
    required this.onTap,
    super.key,
  });

  static const double width = 220;
  static const double height = 172;

  final Channel channel;
  final File file;
  final File? second;
  final DateTime? takenAt;
  final int version;
  final bool loading;

  /// Tocando a prévia neste cartão (já com imagem); null sem prévia.
  final VideoController? preview;
  final GlobalKey previewKey;
  final ValueChanged<bool> onHover;
  final bool failed;
  final bool offAir;
  final Programme? programme;
  final VoidCallback onShown;
  final VoidCallback onHidden;
  final VoidCallback onTap;

  @override
  State<_CarouselCard> createState() => _CarouselCardState();
}

class _CarouselCardState extends State<_CarouselCard> {
  static const int _cacheWidth = 440;
  static final Random _rnd = Random();
  // Cada cartão troca de foto no seu ritmo (começo, intervalo e transição
  // sorteados), para a tela não mudar toda de uma vez.
  bool _on = false;
  Timer? _flip;
  late final Duration _fade = Duration(milliseconds: 500 + _rnd.nextInt(900));

  @override
  void initState() {
    super.initState();
    widget.onShown();
    // A foto pode ter mudado com o carrossel fechado (player principal ou
    // segundo plano): não usa a que ficou na memória.
    _evict();
    _flip = Timer(Duration(milliseconds: _rnd.nextInt(3000)), _next);
  }

  void _next() {
    if (!mounted) return;
    if (widget.second != null) setState(() => _on = !_on);
    _flip = Timer(Duration(milliseconds: 1500 + _rnd.nextInt(3000)), _next);
  }

  @override
  void didUpdateWidget(_CarouselCard old) {
    super.didUpdateWidget(old);
    if (old.version != widget.version) _evict();
  }

  /// Tira as fotos da memória de imagens, na chave usada por [Image.file]
  /// com cacheWidth (a do arquivo sozinho não é a mesma).
  void _evict() {
    for (final File f in <File>[widget.file, ?widget.second]) {
      unawaited(ResizeImage(FileImage(f), width: _cacheWidth).evict());
    }
  }

  @override
  void dispose() {
    _flip?.cancel();
    widget.onHidden();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData t = Theme.of(context);
    final DateTime? at = widget.takenAt;
    final Programme? p = widget.programme;
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: widget.onTap,
        onHover: widget.onHover,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  if (at != null) ...<Widget>[
                    Image.file(
                      widget.file,
                      key: ValueKey<int>(widget.version),
                      fit: BoxFit.cover,
                      cacheWidth: _cacheWidth,
                      gaplessPlayback: true,
                    ),
                    if (widget.second case final File b)
                      AnimatedOpacity(
                        opacity: _on ? 1 : 0,
                        duration: _fade,
                        child: Image.file(
                          b,
                          key: ValueKey<int>(widget.version),
                          fit: BoxFit.cover,
                          cacheWidth: _cacheWidth,
                          gaplessPlayback: true,
                        ),
                      ),
                  ] else
                    ColoredBox(
                      color: t.colorScheme.surfaceContainerHighest,
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: CoverImage(
                          url: widget.channel.logo,
                          icon: Icons.tv,
                          fit: BoxFit.contain,
                          cacheWidth: 160,
                        ),
                      ),
                    ),
                  if (widget.preview case final VideoController v)
                    RepaintBoundary(
                      key: widget.previewKey,
                      child: Video(
                        controller: v,
                        controls: null,
                        fit: BoxFit.cover,
                      ),
                    ),
                  if (at != null || widget.loading || widget.failed)
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 3,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              if (widget.loading) ...<Widget>[
                                const SizedBox(
                                  width: 10,
                                  height: 10,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              Text(
                                widget.failed && !widget.loading
                                    ? (widget.offAir
                                          ? tr.carouselOffAir
                                          : tr.carouselNoImage)
                                    : at != null
                                    ? snapshotAge(at, DateTime.now())
                                    : tr.carouselLoading,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
              child: Text(
                widget.channel.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.textTheme.titleSmall,
              ),
            ),
            if (p != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 2, 10, 0),
                child: Text(
                  p.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.textTheme.bodySmall?.copyWith(
                    color: t.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
