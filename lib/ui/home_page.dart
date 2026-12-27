import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../data/bandwidth.dart';
import '../data/catalog_db.dart';
import '../data/download.dart';
import '../data/epg.dart';
import '../data/groups_db.dart';
import '../data/list_builder.dart';
import '../data/metadata.dart';
import '../data/profile_store.dart';
import '../data/series_db.dart';
import '../data/series_info.dart';
import '../data/server_check.dart';
import '../data/surprise.dart';
import '../data/user_data.dart';
import '../domain/channel.dart';
import '../domain/profile.dart';
import '../domain/section.dart';
import '../domain/series.dart';
import '../domain/sort_mode.dart';
import '../domain/stream_id.dart';
import '../domain/version_pref.dart';
import 'category_picker.dart';
import 'drag_scroll.dart';
import 'guide_page.dart';
import 'item_views.dart';
import 'perf_monitor.dart';
import 'movie_panel.dart';
import 'player_view.dart';
import 'review_groups.dart';
import 'section_switch.dart';
import 'settings_dialog.dart';
import 'surprise_bar.dart';
import 'surprise_dialog.dart';
import 'surprise_player.dart';
import 'synopsis_dialog.dart';
import 'video_health.dart';
import 'profile_dialog.dart';
import 'series_dialog.dart';
import '../l10n/tr.dart';
import '../data/account_info.dart';
import '../data/snapshots.dart';
import 'carousel_page.dart';
import 'snapshot_player.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final Player _player = Player();
  late final VideoController _video = VideoController(_player);
  late final PerfMonitor _perf = PerfMonitor(_player);
  // Mede a reserva do vídeo para os downloads darem a vez a ele.
  late final VideoHealth _health = VideoHealth(_player);
  // Downloads grandes (lista, notas, guia), um de cada vez.
  final SerialJobs _jobs = SerialJobs();
  // Muda a cada troca ou exclusão de perfil: cancela o que era do anterior.
  int _gen = 0;
  // Atualizações automáticas adiadas porque havia vídeo tocando.
  final List<VoidCallback> _deferred = <VoidCallback>[];
  StreamSubscription<bool>? _videoWatch;

  List<Profile> _profiles = <Profile>[];
  Profile? _profile;
  Future<CatalogDb>? _future;
  CatalogDb? _db;
  UserData? _user;
  SeriesDb? _series;
  EpgDb? _epg;
  bool _epgBusy = false;
  bool _metaBusy = false;
  bool _listBusy = false;
  // Confere de tempos em tempos se a lista passou do intervalo do perfil.
  Timer? _autoRefresh;
  DateTime? _autoFailedAt;
  // Progresso do download da lista (tela de carregamento e barra de cima).
  final ValueNotifier<String?> _listProgress = ValueNotifier<String?>(null);
  String? _epgStatus;
  final Map<Section, Map<String, int>> _counts = <Section, Map<String, int>>{};
  Section _section = Section.live;
  String? _group;
  String _query = '';
  Timer? _debounce;
  final TextEditingController _searchCtl = TextEditingController();
  // Nome do que está tocando. Avisa sozinho: em tela cheia o vídeo fica em
  // outra rota, que não se redesenha com esta.
  final ValueNotifier<String?> _title = ValueNotifier<String?>(null);
  // O cartão (canal, filme ou série) que está tocando, para o coração.
  final ValueNotifier<(Section, Channel)?> _card =
      ValueNotifier<(Section, Channel)?>(null);
  // Muda a cada favorito posto ou tirado: a tela cheia não se redesenha com
  // a tela principal.
  final ValueNotifier<int> _favChanged = ValueNotifier<int>(0);
  String? _playingUrl;
  bool _showHidden = false;
  // Lista ampliada sobre o espaço do vídeo.
  bool _wide = false;
  // Versões do mesmo canal/filme num cartão só (preferência por perfil).
  GroupIndex? _groups;
  bool _grouping = true;
  Set<String> _separated = <String>{};

  // Última lista montada e o que ela levou em conta (ver _buildList).
  List<Object?>? _listKey;
  List<Channel>? _listCache;
  Section? _listSection;
  String? _listGroup;

  // Lista sendo montada noutro isolate, e a última que falhou (não insiste).
  List<Object?>? _listPending;
  List<Object?>? _listFailed;
  Future<void> _groupsTask = Future<void>.value();
  // Muda a cada play: uma tentativa antiga de outra versão para sozinha.
  int _playToken = 0;

  // Vigia de travadas do canal ao vivo: o que está tocando, as versões que
  // ainda dá para tentar e há quanto tempo a imagem não anda.
  ({
    Channel card,
    String url,
    String label,
    List<ChannelVersion> left,
    Set<ChannelVersion> tried,
  })?
  _live;
  static const Duration _stallLimit = Duration(seconds: 10);
  Timer? _stallTimer;
  Duration _lastPos = Duration.zero;
  DateTime _lastMove = DateTime.now();
  DateTime _liveOkSince = DateTime.now();
  int _liveRetries = 0;
  // Servidor fora do ar (ou recusando a lista): espera, em vez de rodar as versões. Vale
  // enquanto o [_playToken] for o mesmo (nada mais foi escolhido).
  ({int token, bool refused})? _down;
  bool _downChecking = false;
  Completer<void>? _downWake;
  bool _recovering = false;
  // Fotos do carrossel: uma pasta por perfil, a mesma para o carrossel, o
  // player principal e o segundo plano (que leem a hora das fotos dela).
  SnapshotStore? _snapStore;
  bool _snapping = false;
  bool _snapAgain = false;
  // Cópia pequena do vídeo atrás do player, só para a foto do carrossel: com
  // a placa de vídeo decodificando, o mpv não tira foto (medido: volta vazia).
  final GlobalKey _snapFrame = GlobalKey();
  // Lista do ao vivo: rolar até o canal escolhido no carrossel ou no guia.
  final ScrollController _liveScroll = ScrollController();
  final GlobalKey _playingTile = GlobalKey();
  static const Size _snapFrameSize = Size(160, 90);
  // Onde o carrossel estava rolado, e em qual lista (categoria e busca).
  String? _carouselListKey;
  double _carouselOffset = 0;
  // Episódio de série tocando: permite anterior/próximo e o "próximo
  // episódio em 15 s" no fim.
  ({Channel series, List<Episode> eps, int i})? _episode;
  int? _nextIn;
  Timer? _nextTimer;
  StreamSubscription<bool>? _completedSub;
  // Tela cheia automática: 2 min de mouse parado com vídeo tocando. Se o
  // usuário sair, não volta sozinha até tocar outro vídeo.
  final GlobalKey<VideoState> _videoKey = GlobalKey<VideoState>();
  DateTime _lastMouse = DateTime.now();
  bool _autoFsOff = false;
  bool _autoFsOn = false;
  Timer? _autoFsTimer;
  static const Duration _idleForFullscreen = Duration(minutes: 2);
  // "Me surpreenda": trechos sorteados enquanto nada foi escolhido.
  late final SurprisePlayer _surprise = SurprisePlayer(
    player: _player,
    draw: () => _surpriseSource()?.draw(_surprise.only.value),
    allowed: (SurprisePick p) => _surpriseSource()?.stillAllowed(p) ?? false,
    lastActivity: () => _lastInput,
    onEnd: _onSurpriseEnd,
    clip: () => Duration(seconds: _surpriseSeconds()),
  );
  SurpriseSource? _surpriseSrc;
  DateTime _lastInput = DateTime.now();
  // Filme ou episódio tocando: os endereços (o dele e o do cartão) em que
  // fica guardado onde parou, e desde quando.
  Set<String>? _vod;
  DateTime _vodSince = DateTime.now();
  Timer? _vodTimer;
  // Aviso "Retomado em 43:10", por alguns segundos.
  Duration? _resumedAt;
  Timer? _resumedTimer;
  // Filme aberto no painel de detalhes (no lugar da grade).
  Channel? _detail;
  // Sinopse da sugestão, aberta no lugar da grade em qualquer seção.
  ({
    SurprisePick pick,
    Future<MovieExtra?>? movie,
    String? plot,
    Future<SeriesExtra?>? series,
    Future<Synopsis>? live,
  })?
  _pickOpen;
  // Série aberta no painel (no lugar da grade).
  ({
    Channel series,
    List<Episode> eps,
    String? plot,
    Future<SeriesExtra?>? extra,
  })?
  _seriesOpen;
  Future<MovieExtra?>? _detailExtra;
  // Ordem padrão até o usuário escolher a dele (guardada por perfil).
  // Sem notas e datas carregadas, "recentes" cai para a ordem da lista.
  static const Map<Section, SortMode> _defaultSorts = <Section, SortMode>{
    Section.live: SortMode.listOrder,
    Section.movies: SortMode.recent,
    Section.series: SortMode.recent,
  };
  final Map<Section, SortMode> _sorts = Map<Section, SortMode>.of(
    _defaultSorts,
  );

  static String _sortPrefKey(Section s) => 'sort.${s.name}';

  void _loadSorts(UserData user) {
    _sorts
      ..clear()
      ..addAll(_defaultSorts);
    for (final Section s in Section.values) {
      final SortMode? m = SortMode.values
          .asNameMap()[user.pref(_sortPrefKey(s))];
      if (m != null) _sorts[s] = m;
    }
  }

  void _loadGroupPrefs(UserData user) {
    _grouping = user.pref('group.on') != 'off';
    _separated = user.separatedGroups();
  }

  /// Recalcula os grupos (só se a lista, o guia ou as notas mudaram).
  void _reloadGroups() {
    final Profile? p = _profile;
    if (p == null) return;
    final int gen = _gen;
    _groupsTask = _groupsTask.then((_) async {
      try {
        await ensureGroups(
          catalogDbPath(p),
          groupsDbPath(p),
          epgPath: epgDbPath(p),
          metaPath: metaDbPath(p),
        );
      } on Object {
        return; // sem grupos, a lista aparece como sempre
      }
      if (!mounted || gen != _gen) return;
      setState(() => _groups = GroupIndex.tryOpen(groupsDbPath(p)));
    });
  }

  void _toggleGrouping() {
    setState(() => _grouping = !_grouping);
    _user?.setPref('group.on', _grouping ? 'on' : 'off');
  }

  void _separate(Channel c) {
    final String? key = c.groupKey;
    if (key == null) return;
    _user?.setSeparated(key, separated: true);
    setState(() => _separated = <String>{..._separated, key});
    _toast(tr.groupSeparated(c.name));
  }

  /// Chave do grupo separado de onde [c] veio, se o agrupamento está ligado.
  String? _separatedKeyOf(Channel c) =>
      (_grouping && !c.isGroup) ? _groups?.separatedKey(c, _separated) : null;

  void _regroup(String key) {
    _user?.setSeparated(key, separated: false);
    setState(() => _separated = <String>{..._separated}..remove(key));
    final String? name = _groups?.nameOfKey(key);
    _toast(name == null ? tr.versionsRegrouped : tr.versionsOfRegrouped(name));
  }

  /// Lista os grupos separados, para juntar de novo um a um ou todos.
  Future<void> _showSeparated() async {
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, StateSetter refresh) {
          final List<String> keys = _separated.toList()
            ..sort(
              (String a, String b) => (_groups?.nameOfKey(a) ?? a).compareTo(
                _groups?.nameOfKey(b) ?? b,
              ),
            );
          return AlertDialog(
            title: Text(tr.separatedGroups(keys.length)),
            content: SizedBox(
              width: 460,
              child: keys.isEmpty
                  ? Text(tr.noSeparatedGroups)
                  : ListView(
                      shrinkWrap: true,
                      children: <Widget>[
                        for (final String k in keys)
                          ListTile(
                            dense: true,
                            leading: const Icon(Icons.call_split),
                            // Sem o cartão (lista mudou), mostra as versões.
                            title: Text(
                              _groups?.nameOfKey(k) ??
                                  k.split('\u0001').join(' · '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: TextButton.icon(
                              icon: const Icon(Icons.merge_type),
                              label: Text(tr.regroup),
                              onPressed: () {
                                _regroup(k);
                                refresh(() {});
                              },
                            ),
                          ),
                      ],
                    ),
            ),
            actions: <Widget>[
              if (keys.length > 1)
                TextButton(
                  onPressed: () {
                    for (final String k in keys) {
                      _user?.setSeparated(k, separated: false);
                    }
                    setState(() => _separated = <String>{});
                    Navigator.pop(ctx);
                    _toast(tr.allRegrouped);
                  },
                  child: Text(tr.regroupAll),
                ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(tr.close),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _reviewGroups() async {
    final GroupIndex? gi = _groups;
    if (gi == null) return;
    await showReviewGroups(
      context,
      groups: gi.toReview(_section),
      isSeparated: _separated.contains,
      onSet: (String key, {required bool separated}) {
        _user?.setSeparated(key, separated: separated);
        setState(() {
          _separated = separated
              ? <String>{..._separated, key}
              : (<String>{..._separated}..remove(key));
        });
      },
    );
  }

  /// Ctrl+Shift+F: liga o monitor de FPS (diagnóstico, fora das telas).
  bool _onKey(KeyEvent e) {
    _lastInput = DateTime.now();
    final HardwareKeyboard k = HardwareKeyboard.instance;
    if (e is! KeyDownEvent ||
        e.logicalKey != LogicalKeyboardKey.keyF ||
        !k.isControlPressed ||
        !k.isShiftPressed) {
      return false;
    }
    _togglePerf();
    return true;
  }

  void _togglePerf() {
    setState(_perf.toggle);
    final String? path = _perf.logPath;
    if (path != null) _toast(tr.perfLogAt(path));
  }

  void _setRefreshHours(int h) {
    final Profile? cur = _profile;
    if (cur == null) return;
    final Profile p = Profile(
      id: cur.id,
      name: cur.name,
      url: cur.url,
      epgUrl: cur.epgUrl,
      allowInsecure: cur.allowInsecure,
      refreshHours: h,
    );
    setState(() {
      _profile = p;
      _profiles = <Profile>[
        for (final Profile x in _profiles) x.id == p.id ? p : x,
      ];
    });
    saveProfiles(_profiles);
    _maybeAutoRefresh();
  }

  Future<void> _openSettings() => showSettings(
    context,
    SettingsActions(
      grouping: () => _grouping,
      onGrouping: _toggleGrouping,
      showHidden: () => _showHidden,
      onShowHidden: () => setState(() {
        _showHidden = !_showHidden;
        _group = null;
      }),
      refreshHours: () => _profile?.refreshHours ?? Profile.defaultRefreshHours,
      onRefreshHours: _setRefreshHours,
      onRefreshList: () => unawaited(_refreshList()),
      onRefreshGuide: () => unawaited(_refreshEpg(force: true)),
      onReview: () => unawaited(_reviewGroups()),
      separatedCount: () => _separated.length,
      onSeparated: () => unawaited(_showSeparated()),
      onResetVersions: () {
        for (final Section s in Section.values) {
          _user?.setPref('ver.choices.${s.name}', '');
        }
        setState(() {});
        _toast(tr.preferredForgotten);
      },
      onEditProfile: () => unawaited(_editProfile()),
      accountInfo: _accountInfo,
      carouselExpire: _carouselExpire,
      onCarouselExpire: (int m) => _user?.setPref('carousel.expire', '$m'),
      surpriseSeconds: _surpriseSeconds,
      onSurpriseSeconds: (int s) => _user?.setPref('surprise.seconds', '$s'),
    ),
  );

  /// Segundos em cada sorteado do "Me surpreenda" (padrão 1 minuto).
  int _surpriseSeconds() =>
      int.tryParse(_user?.pref('surprise.seconds') ?? '') ?? 60;

  /// Minutos sem atualizar até a foto sumir do carrossel (padrão 30).
  int _carouselExpire() =>
      int.tryParse(_user?.pref('carousel.expire') ?? '') ?? 30;

  SnapshotStore? _snaps() {
    final Profile? p = _profile;
    if (p == null) return null;
    return _snapStore ??= SnapshotStore.forProfile(p)..prune();
  }

  /// Troca ou apagamento de perfil: as fotos e a rolagem do carrossel eram
  /// do anterior.
  void _forgetSnapshots() {
    _snapStore = null;
    _carouselListKey = null;
    _carouselOffset = 0;
  }

  /// Versões na ordem do player: a foto é da que você costuma ver.
  List<Channel> _snapVersions(Channel card) => card.isGroup
      ? <Channel>[for (final ChannelVersion v in _playOrder(card)) v.channel]
      : <Channel>[card];

  /// O canal ao vivo tocando: tira as fotos dele para o carrossel, sem outra
  /// conexão. [fresh]: acabou de começar (você abriu ou trocou de canal), tira
  /// na hora; senão, no máximo a cada 5 min.
  Future<void> _snapLive({bool fresh = false}) async {
    final ({
      Channel card,
      String url,
      String label,
      List<ChannelVersion> left,
      Set<ChannelVersion> tried,
    })?
    live = _live;
    final SnapshotStore? store = _snaps();
    if (live == null || store == null) return;
    if (_snapping) {
      // Ainda na foto do canal anterior: esta sai logo depois.
      if (fresh) _snapAgain = true;
      return;
    }
    final String key = snapshotKey(live.card);
    // Abriu: é a versão que funciona, e a que o carrossel tenta primeiro.
    if (fresh) store.markGood(key, live.url);
    final DateTime? at = store.takenAt(key);
    if (!fresh &&
        at != null &&
        DateTime.now().difference(at) < const Duration(minutes: 5)) {
      return;
    }
    _snapping = true;
    try {
      final (int, int, Uint8List)? a = await _grabFrame();
      if (!identical(live, _live) || a == null) return;
      await Future<void>.delayed(const Duration(seconds: 1));
      // Trocou de canal no meio: fica só a primeira.
      final (int, int, Uint8List)? b = identical(live, _live)
          ? await _grabFrame()
          : null;
      final List<Uint8List> shots = await encodeFrames(<(int, int, Uint8List)>[
        a,
        ?b,
      ]);
      if (shots.isEmpty || !identical(store, _snapStore)) return;
      store.save(key, shots.first, second: shots.length > 1 ? shots[1] : null);
    } on Object {
      return; // sem foto desta vez
    } finally {
      _snapping = false;
      if (_snapAgain) {
        _snapAgain = false;
        unawaited(_snapLive(fresh: true));
      }
    }
  }

  /// O quadro do vídeo na cópia atrás do player; null se ainda não há
  /// imagem ou a cópia não está desenhada (tela cheia).
  Future<(int, int, Uint8List)?> _grabFrame() =>
      grabFrame(_snapFrame, _snapFrameSize.width);

  /// Canal escolhido fora da lista (carrossel, guia): rola a lista do ao vivo
  /// até ele. Os cartões têm alturas diferentes e só existem os da tela, por
  /// isso pula para perto pela altura média e depois acerta pelo cartão.
  void _revealPlaying(Channel c) {
    final List<Channel>? list = _listCache;
    if (list == null || _listSection != Section.live) return;
    final int i = list.indexWhere((Channel x) => x.url == c.url);
    if (i < 0) return;
    // A altura total também é estimada pela lista: depois de cada pulo ela
    // melhora, então tenta algumas vezes antes de desistir.
    void step(int tries) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final BuildContext? tile = _playingTile.currentContext;
        if (tile != null) {
          unawaited(
            Scrollable.ensureVisible(
              tile,
              alignment: 0.5,
              duration: const Duration(milliseconds: 200),
            ),
          );
          return;
        }
        if (tries == 0 || !_liveScroll.hasClients) return;
        final ScrollPosition pos = _liveScroll.position;
        final double average =
            (pos.maxScrollExtent + pos.viewportDimension) / list.length;
        _liveScroll.jumpTo(
          (i * average - pos.viewportDimension / 2).clamp(
            0,
            pos.maxScrollExtent,
          ),
        );
        step(tries - 1);
      });
    }

    step(4);
  }

  /// Canais que o carrossel abre ao mesmo tempo (1 a 5, padrão 1).
  int _carouselScreens() =>
      int.tryParse(_user?.pref('carousel.screens') ?? '') ?? 1;

  /// Prévia ao passar o mouse nos cartões do carrossel (padrão desligada).
  bool _carouselPreview() => _user?.pref('carousel.preview') == '1';

  /// Plano no servidor da lista (telas e validade), para as Configurações.
  Future<AccountInfo?> _accountInfo() async {
    final Profile? p = _profile;
    final CatalogDb? db = _db;
    if (p == null || db == null) return null;
    final ApiAccess? api = deriveApiAccess(p.url, db.sampleItemUrl());
    if (api == null) return null;
    return fetchAccountInfo(api, allowInsecure: p.allowInsecure);
  }

  void _setSort(SortMode m) {
    setState(() => _sorts[_section] = m);
    _user?.setPref(_sortPrefKey(_section), m.name);
  }

  @override
  void initState() {
    super.initState();
    _health; // começa a medir já
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    HardwareKeyboard.instance.addHandler(_onKey);
    _surprise.idleLeft.addListener(_onIdleWarning);
    _surprise.now.addListener(_onPickChanged);
    _vodTimer = Timer.periodic(const Duration(seconds: 10), (_) => _saveVod());
    _autoFsTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _checkAutoFullscreen(),
    );
    _completedSub = _player.stream.completed.listen((bool done) {
      if (!done || _surprise.active) return;
      _saveVod();
      // Canal ao vivo não "acaba": o servidor derrubou a transmissão.
      if (_live != null) {
        unawaited(_recoverLive());
      } else {
        _onVideoEnded();
      }
    });
    _stallTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _checkStall(),
    );
    _videoWatch = VideoPriority.activeChanges.listen((bool active) {
      if (!active) _runDeferred();
    });
    _autoRefresh = Timer.periodic(
      const Duration(minutes: 10),
      (_) => _maybeAutoRefresh(),
    );
    _profiles = loadProfiles();
    if (_profiles.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _addProfile());
    } else {
      final String? last = loadLastProfileId();
      _apply(
        _profiles.firstWhere(
          (Profile p) => p.id == last,
          orElse: () => _profiles.first,
        ),
        refresh: false,
      );
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _autoRefresh?.cancel();
    _videoWatch?.cancel();
    _completedSub?.cancel();
    _autoFsTimer?.cancel();
    _stallTimer?.cancel();
    _nextTimer?.cancel();
    _saveVod();
    _vodTimer?.cancel();
    _resumedTimer?.cancel();
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    HardwareKeyboard.instance.removeHandler(_onKey);
    _surprise.dispose();
    _surprise.idleLeft.removeListener(_onIdleWarning);
    _surprise.now.removeListener(_onPickChanged);
    _idleEntry?.remove();
    _title.dispose();
    _card.dispose();
    _favChanged.dispose();
    _health.dispose();
    _searchCtl.dispose();
    _liveScroll.dispose();
    _closeData();
    _listProgress.dispose();
    _perf.dispose();
    _player.dispose();
    super.dispose();
  }

  void _closeData() {
    _surpriseSrc = null;
    _db?.close();
    _db = null;
    _user?.close();
    _user = null;
    _series?.close();
    _series = null;
    _epg?.close();
    _epg = null;
  }

  // ---- perfis e dados -----------------------------------------------------

  /// Espera o vídeo ter reserva antes de cada pedaço; lança
  /// [DownloadCancelled] se o perfil mudou desde [gen].
  DownloadGate _gate(int gen) =>
      () => VideoPriority.waitTurn(cancelled: () => !mounted || gen != _gen);

  /// Com vídeo tocando, guarda [job] para quando ele parar.
  bool _deferWhilePlaying(VoidCallback job) {
    // O sorteio não acaba nunca: esperar por ele deixaria guia e notas velhos.
    if (!VideoPriority.videoActive || _surprise.active) return false;
    _deferred.add(job);
    return true;
  }

  void _runDeferred() {
    if (!mounted) return;
    final List<VoidCallback> jobs = List<VoidCallback>.of(_deferred);
    _deferred.clear();
    for (final VoidCallback j in jobs) {
      j();
    }
    _maybeAutoRefresh();
  }

  void _apply(Profile p, {required bool refresh}) {
    _gen++;
    _saveVod();
    _vod = null;
    _surprise.stop();
    _surprise.forget();
    _forgetSnapshots();
    _deferred.clear();
    saveLastProfileId(p.id);
    _player.stop();
    _closeData();
    _counts.clear();
    _profile = p;
    _group = null;
    _setQuery('');
    _title.value = null;
    _card.value = null;
    _playingUrl = null;
    _epgStatus = null;
    _epgBusy = false;
    _future = _prepare(p, refresh: refresh);
  }

  void _select(Profile p, {bool refresh = false}) {
    setState(() => _apply(p, refresh: refresh));
  }

  Future<CatalogDb> _prepare(Profile p, {required bool refresh}) async {
    final int gen = _gen;
    final String src = p.url.trim();
    final bool remote = src.startsWith('http://') || src.startsWith('https://');
    String m3u = src;
    if (remote) {
      final File cache = playlistCacheFile(p);
      if (refresh || !cache.existsSync()) {
        try {
          await _downloadList(p, cache);
        } on DownloadCancelled {
          rethrow;
        } on DownloadException catch (e) {
          // Sem lista nova, mas com a anterior guardada: segue com ela.
          if (!cache.existsSync()) rethrow;
          _toast(tr.listDownloadFailedUsingOld('$e'));
        } finally {
          _listProgress.value = null;
        }
      }
      m3u = cache.path;
    }
    final String dbPath = catalogDbPath(p);
    if (!catalogIsFresh(dbPath, m3u)) await importCatalog(m3u, dbPath);
    await ensureSeriesIndex(dbPath, seriesDbPath(p));
    final CatalogDb db = CatalogDb.open(dbPath);
    _closeData();
    _db = db;
    _user = UserData.open(userDataPath(p));
    _loadSorts(_user!);
    _loadGroupPrefs(_user!);
    _groups = GroupIndex.tryOpen(groupsDbPath(p));
    unawaited(Future<void>.microtask(_reloadGroups));
    _series = SeriesDb.open(seriesDbPath(p));
    final String metaPath = metaDbPath(p);
    db.attachMeta(metaPath);
    _series?.attachMeta(metaPath);
    unawaited(Future<void>.microtask(() => _refreshMeta(force: refresh)));
    _epg = EpgDb.tryOpen(epgDbPath(p));
    unawaited(Future<void>.microtask(() => _refreshEpg()));
    unawaited(Future<void>.microtask(_maybeAutoRefresh));
    WidgetsBinding.instance.addPostFrameCallback((_) => _autoSurprise(gen));
    return db;
  }

  static String _mb(int bytes) =>
      (bytes / (1024 * 1024)).toStringAsFixed(1).replaceAll('.', ',');

  Future<void> _downloadList(Profile p, File cache) {
    int shown = -1;
    return downloadFile(
      p.url.trim(),
      cache,
      allowInsecure: p.allowInsecure,
      gate: _gate(_gen),
      onProgress: (int received, int? total) {
        // Atualiza o texto a cada 0,1 MB, não a cada pedaço recebido.
        final int step = received ~/ (100 * 1024);
        if (step == shown) return;
        shown = step;
        _listProgress.value = total == null
            ? tr.mbDownloaded(_mb(received))
            : tr.mbOf(_mb(received), _mb(total));
      },
    );
  }

  /// Atualiza sozinho quando a lista baixada passou do intervalo do perfil.
  /// Depois de uma falha, espera uma hora antes de tentar de novo.
  void _maybeAutoRefresh() {
    final Profile? p = _profile;
    if (!mounted || p == null || _db == null || _listBusy) return;
    // Com vídeo tocando, espera: o timer e o fim do vídeo chamam de novo.
    if (VideoPriority.videoActive && !_surprise.active) return;
    final String src = p.url.trim();
    if (!(src.startsWith('http://') || src.startsWith('https://'))) return;
    final DateTime now = DateTime.now();
    final DateTime? failed = _autoFailedAt;
    if (failed != null && now.difference(failed) < const Duration(hours: 1)) {
      return;
    }
    final File cache = playlistCacheFile(p);
    if (!cache.existsSync()) return;
    if (!p.listRefreshDue(cache.lastModifiedSync(), now)) return;
    unawaited(_refreshList(auto: true));
  }

  /// Baixa e prepara a lista nova por trás; a atual continua na tela (e o
  /// vídeo, tocando) até a nova ficar pronta. Se falhar, nada muda.
  Future<void> _refreshList({bool auto = false}) async {
    final Profile? p = _profile;
    if (p == null || _listBusy) return;
    if (_db == null) {
      _select(p, refresh: true);
      return;
    }
    final String src = p.url.trim();
    final bool remote = src.startsWith('http://') || src.startsWith('https://');
    final int gen = _gen;
    setState(() => _listBusy = true);
    _listProgress.value = tr.queued;
    await _jobs.run(() => _doRefreshList(p, src, remote, gen, auto: auto));
  }

  Future<void> _doRefreshList(
    Profile p,
    String src,
    bool remote,
    int gen, {
    required bool auto,
  }) async {
    _listProgress.value = tr.connecting;
    try {
      if (gen != _gen) throw const DownloadCancelled();
      String m3u = src;
      if (remote) {
        final File cache = playlistCacheFile(p);
        await _downloadList(p, cache);
        m3u = cache.path;
      }
      _listProgress.value = tr.preparingList;
      final String dbPath = catalogDbPath(p);
      if (!catalogIsFresh(dbPath, m3u)) await importCatalog(m3u, dbPath);
      await ensureSeriesIndex(dbPath, seriesDbPath(p));
      if (!mounted || _profile?.id != p.id) return;
      _swapCatalog(p, dbPath);
      _reloadGroups();
      _autoFailedAt = null;
      _toast(auto ? tr.listUpdatedAuto : tr.listUpdated);
      unawaited(_refreshMeta(force: true));
    } on DownloadCancelled {
      // Perfil trocado ou apagado: nada a avisar.
    } on Object catch (e) {
      if (auto) _autoFailedAt = DateTime.now();
      _toast(auto ? tr.listUpdateFailedRetry('$e') : tr.listUpdateFailed('$e'));
    } finally {
      _listProgress.value = null;
      if (mounted) setState(() => _listBusy = false);
    }
  }

  /// Troca o catálogo aberto pelo recém-importado, sem parar o vídeo.
  void _swapCatalog(Profile p, String dbPath) {
    final CatalogDb db = CatalogDb.open(dbPath);
    final SeriesDb series = SeriesDb.open(seriesDbPath(p));
    final String metaPath = metaDbPath(p);
    db.attachMeta(metaPath);
    series.attachMeta(metaPath);
    setState(() {
      _surpriseSrc = null;
      _db?.close();
      _series?.close();
      _db = db;
      _series = series;
      _counts.clear();
    });
  }

  Future<void> _refreshEpg({bool force = false}) async {
    final Profile? p = _profile;
    final CatalogDb? db = _db;
    if (!mounted || p == null || db == null || _epgBusy) return;
    final String path = epgDbPath(p);
    if (!force && epgIsFresh(path) && (_epg?.hasNames ?? false)) return;

    List<String> urls;
    final String? manual = p.epgUrl;
    if (manual != null && manual.isNotEmpty) {
      urls = <String>[manual];
    } else {
      urls = db.epgUrls();
    }
    if (urls.isEmpty) {
      // A lista não informa o guia: usa o do próprio servidor da lista.
      final ApiAccess? api = deriveApiAccess(p.url, db.sampleItemUrl());
      if (api != null) urls = <String>[xmltvUrl(api)];
    }
    if (urls.isEmpty) {
      setState(() => _epgStatus = tr.guideNotFound);
      return;
    }

    if (!force && _deferWhilePlaying(() => _refreshEpg())) {
      setState(() => _epgStatus = tr.guideDeferred);
      return;
    }
    final int gen = _gen;
    setState(() {
      _epgBusy = true;
      _epgStatus = tr.guideDownloading;
    });
    try {
      final int n = await _jobs.run(
        () => importEpg(
          urls,
          path,
          allowInsecure: p.allowInsecure,
          gate: _gate(gen),
        ),
      );
      final CatalogDb? cur = _db;
      if (!mounted || cur == null || _profile?.id != p.id) {
        _epgBusy = false;
        return;
      }
      _epg?.close();
      final EpgDb? e = EpgDb.tryOpen(path);
      final int matched = e?.matchCount(cur.liveChannels()) ?? 0;
      setState(() {
        _epg = e;
        _epgBusy = false;
        _epgStatus = tr.guideStatus(n, matched);
      });
      _reloadGroups(); // o guia ajuda a confirmar canais iguais
    } on DownloadCancelled {
      _epgBusy = false;
    } on Object catch (err) {
      if (!mounted) return;
      setState(() {
        _epgBusy = false;
        _epgStatus = tr.guideError('$err');
      });
    }
  }

  bool get _hasMeta => _db?.hasMeta ?? false;

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 6)),
    );
  }

  Future<void> _refreshMeta({bool force = false}) async {
    final Profile? p = _profile;
    final CatalogDb? db = _db;
    if (!mounted || p == null || db == null || _metaBusy) return;
    final String path = metaDbPath(p);
    if (!force && metaIsFresh(path)) return;
    final ApiAccess? api = deriveApiAccess(p.url, db.sampleItemUrl());
    if (api == null) {
      _toast(tr.metaNoServer);
      return;
    }
    if (!force && _deferWhilePlaying(() => _refreshMeta())) return;
    final int gen = _gen;
    setState(() => _metaBusy = true);
    try {
      await _jobs.run(
        () => importMetadata(
          api,
          path,
          allowInsecure: p.allowInsecure,
          gate: _gate(gen),
        ),
      );
      // O catálogo pode ter sido trocado por uma atualização da lista.
      final CatalogDb? cur = _db;
      if (!mounted || cur == null || _profile?.id != p.id) {
        _metaBusy = false;
        return;
      }
      cur.attachMeta(path);
      _series?.attachMeta(path);
      // Notas e capas novas no mesmo catálogo: a lista guardada ficou velha.
      _listKey = null;
      _reloadGroups();
      final (int, int) m = cur.metaCoverage();
      final (int, int) sr = _series?.metaCoverage() ?? (0, 0);
      setState(() => _metaBusy = false);
      _toast(tr.metaLoaded(m.$2, m.$1, sr.$2, sr.$1));
    } on DownloadCancelled {
      _metaBusy = false;
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _metaBusy = false);
      _toast(tr.metaError('$e'));
    }
  }

  Future<void> _addProfile() async {
    final Profile? p = await showProfileDialog(context);
    if (p == null || !mounted) return;
    setState(() => _profiles = <Profile>[..._profiles, p]);
    saveProfiles(_profiles);
    _select(p);
  }

  Future<void> _editProfile() async {
    final Profile? cur = _profile;
    if (cur == null) return;
    final Profile? p = await showProfileDialog(context, initial: cur);
    if (p == null || !mounted) return;
    setState(() {
      _profiles = <Profile>[
        for (final Profile x in _profiles) x.id == p.id ? p : x,
      ];
    });
    saveProfiles(_profiles);
    if (p.url == cur.url &&
        p.epgUrl == cur.epgUrl &&
        p.allowInsecure == cur.allowInsecure) {
      // Só nome ou intervalo de atualização: não precisa recarregar nem
      // parar o vídeo.
      setState(() => _profile = p);
      _maybeAutoRefresh();
      return;
    }
    if (p.epgUrl != cur.epgUrl || p.url != cur.url) deleteEpg(cur);
    _select(p, refresh: p.url != cur.url);
  }

  Future<void> _deleteProfile() async {
    final Profile? cur = _profile;
    if (cur == null) return;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(tr.deleteProfileTitle(cur.name)),
        content: Text(tr.deleteProfileBody),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr.delete),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    _gen++; // cancela downloads deste perfil
    _forgetSnapshots();
    _deferred.clear();
    await _player.stop();
    _closeData();
    deleteProfileData(cur);
    deleteCatalog(cur);
    deleteSeries(cur);
    deleteMeta(cur);
    deleteGroups(cur);
    deleteEpg(cur);
    deleteUserData(cur);
    deleteSnapshots(cur);
    final List<Profile> rest = _profiles
        .where((Profile p) => p.id != cur.id)
        .toList();
    saveProfiles(rest);
    if (!mounted) return;
    setState(() {
      _profiles = rest;
      _profile = null;
      _future = null;
      _title.value = null;
      _card.value = null;
      _playingUrl = null;
      _group = null;
      _epgStatus = null;
      _counts.clear();
    });
    if (rest.isNotEmpty) {
      _select(rest.first);
    } else {
      await _addProfile();
    }
  }

  Future<void> _onMenu(String v) async {
    if (v.startsWith('p:')) {
      _select(_profiles.firstWhere((Profile p) => p.id == v.substring(2)));
    } else if (v == 'new') {
      await _addProfile();
    } else if (v == 'edit') {
      await _editProfile();
    } else if (v == 'delete') {
      await _deleteProfile();
    }
  }

  // ---- ações --------------------------------------------------------------

  /// Abre a série no espaço da lista (no lugar da grade).
  Future<void> _openSeries(Channel c) async {
    final SeriesDb? sdb = _series;
    if (sdb == null) return;
    // Imagens e sinopses dos episódios vêm do próprio servidor da lista.
    final (int? sid, String? plot) = sdb.seriesInfo(c.name);
    final ApiAccess? api = _api();
    setState(() {
      _seriesOpen = (
        series: c,
        eps: sdb.episodes(c.name),
        plot: plot,
        extra: (sid == null || api == null)
            ? null
            : fetchSeriesInfo(api, sid, allowInsecure: _profile!.allowInsecure),
      );
    });
  }

  void _onEpisodePicked(Channel ep) {
    final ({
      Channel series,
      List<Episode> eps,
      String? plot,
      Future<SeriesExtra?>? extra,
    })?
    open = _seriesOpen;
    if (open == null) return;
    final int i = open.eps.indexWhere((Episode e) => e.url == ep.url);
    if (i < 0) {
      _play(ep);
      return;
    }
    _playEpisode(open.series, open.eps, i);
  }

  /// Toca o episódio [i] da série; ele vira o "último assistido".
  void _playEpisode(Channel series, List<Episode> eps, int i) {
    final Episode e = eps[i];
    String two(int n) => n.toString().padLeft(2, '0');
    _user?.addRecent(Section.series, series);
    _user?.setPref('last.${series.name}', e.url);
    _play(
      Channel(
        name: '${series.name} S${two(e.season)}E${two(e.episode)}',
        url: e.url,
        logo: e.logo,
      ),
      episode: true,
    );
    _card.value = (Section.series, series);
    setState(() => _episode = (series: series, eps: eps, i: i));
  }

  void _stepEpisode(int delta) {
    final ({Channel series, List<Episode> eps, int i})? ep = _episode;
    if (ep == null) return;
    final int j = ep.i + delta;
    if (j < 0 || j >= ep.eps.length) return;
    _playEpisode(ep.series, ep.eps, j);
  }

  /// Vídeo novo: a contagem da tela cheia automática recomeça.
  void _newVideo() {
    _lastMouse = DateTime.now();
    _autoFsOff = false;
  }

  void _checkAutoFullscreen() {
    final VideoState? v = _videoKey.currentState;
    if (!mounted || v == null) return;
    final bool full = v.isFullscreen();
    if (_autoFsOn && !full) {
      // Entrou sozinha e o usuário saiu: não volta neste vídeo.
      _autoFsOn = false;
      _autoFsOff = true;
      return;
    }
    // No sorteio não: a ideia é escolher algo na lista enquanto isso.
    if (_surprise.active) return;
    if (full || _autoFsOff || !_player.state.playing) return;
    if (DateTime.now().difference(_lastMouse) < _idleForFullscreen) return;
    _autoFsOn = true;
    unawaited(v.enterFullscreen());
  }

  void _cancelNext() {
    _nextTimer?.cancel();
    _nextTimer = null;
    if (_nextIn != null && mounted) setState(() => _nextIn = null);
  }

  /// Fim do vídeo: se for episódio com próximo, conta 15 s e toca sozinho.
  void _onVideoEnded() {
    final ({Channel series, List<Episode> eps, int i})? ep = _episode;
    if (!mounted || ep == null || ep.i + 1 >= ep.eps.length) return;
    _nextTimer?.cancel();
    setState(() => _nextIn = 15);
    _nextTimer = Timer.periodic(const Duration(seconds: 1), (Timer t) {
      if (!mounted) return t.cancel();
      final int left = (_nextIn ?? 0) - 1;
      if (left <= 0) {
        t.cancel();
        _cancelNext();
        _stepEpisode(1);
      } else {
        setState(() => _nextIn = left);
      }
    });
  }

  /// Aviso "Próximo episódio em N s" no canto do vídeo.
  Widget _nextEpisodeCard() {
    final ({Channel series, List<Episode> eps, int i}) ep = _episode!;
    final Episode next = ep.eps[ep.i + 1];
    final ThemeData t = Theme.of(context);
    String two(int n) => n.toString().padLeft(2, '0');
    return Card(
      color: t.colorScheme.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              tr.nextEpisodeIn(_nextIn ?? 0),
              style: t.textTheme.labelLarge?.copyWith(
                color: t.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 4),
            SizedBox(
              width: 280,
              child: Text(
                '${tr.seasonEpisodeShort(two(next.season), two(next.episode))}'
                ' · ${episodeLabel(next)}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                FilledButton.icon(
                  icon: const Icon(Icons.skip_next),
                  label: Text(tr.watchNow),
                  onPressed: () {
                    _cancelNext();
                    _stepEpisode(1);
                  },
                ),
                const SizedBox(width: 8),
                TextButton(onPressed: _cancelNext, child: Text(tr.cancel)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Carrossel do ao vivo com os canais da lista ao lado. O player principal
  /// para (pausado, a conexão continuaria ocupando uma tela do plano) e
  /// volta ao fechar, se nada for escolhido.
  Future<void> _openCarousel() async {
    final List<Channel>? list = _listCache;
    final SnapshotStore? store = _snaps();
    if (store == null || list == null || _listSection != Section.live) return;
    // Mesma categoria e busca: volta rolado onde estava.
    final String listKey = '$_group\u0000$_query';
    if (listKey != _carouselListKey) _carouselOffset = 0;
    _carouselListKey = listKey;
    final ({
      Channel card,
      String url,
      String label,
      List<ChannelVersion> left,
      Set<ChannelVersion> tried,
    })?
    live = _live;
    final Playlist pl = _player.state.playlist;
    final String? url = (pl.medias.isEmpty || pl.index >= pl.medias.length)
        ? null
        : pl.medias[pl.index].uri;
    final bool surprise = _surprise.active;
    final bool wasPlaying = _player.state.playing && !surprise;
    final Duration pos = _player.state.position;
    _saveVod();
    final Set<String>? vod = _vod;
    _vod = null;
    _surprise.stop();
    _playToken++;
    _watchLive(null);
    await _player.stop();
    if (!mounted) return;
    final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final int screens = _carouselScreens();
    final Channel? c = await showCarousel(
      context,
      channels: List<Channel>.of(list),
      store: store,
      versionsOf: _snapVersions,
      nowOn: (Channel card) => _nowOn(card, now),
      screens: screens,
      offset: _carouselOffset,
      onOffset: (double o) => _carouselOffset = o,
      expire: Duration(minutes: _carouselExpire()),
      onScreens: (int n) => _user?.setPref('carousel.screens', '$n'),
      preview: _carouselPreview(),
      volume: _player.state.volume,
      onPreview: (bool on) =>
          _user?.setPref('carousel.preview', on ? '1' : '0'),
    );
    if (!mounted) return;
    if (c != null) {
      _play(c);
      _revealPlaying(c);
    } else if (live != null) {
      // Volta o canal que estava tocando, com o vigia de travadas.
      final int token = ++_playToken;
      _watchLive(
        live.card,
        url: live.url,
        label: live.label,
        left: live.left,
        tried: live.tried,
      );
      if (token == _playToken) unawaited(_player.open(Media(live.url)));
    } else if (surprise) {
      unawaited(_startSurprise());
    } else if (wasPlaying && url != null) {
      // Filme ou episódio: volta no mesmo ponto.
      _vod = vod;
      _vodSince = DateTime.now();
      await _player.open(Media(url));
      if (pos > Duration.zero) {
        await _player.stream.duration
            .firstWhere((Duration d) => d > Duration.zero)
            .timeout(const Duration(seconds: 15), onTimeout: () => pos);
        await _player.seek(pos);
      }
    }
  }

  Future<void> _openGuide() async {
    final CatalogDb? db = _db;
    final UserData? user = _user;
    final EpgDb? epg = _epg;
    if (db == null || user == null || epg == null) return;
    final Set<String> groups = user.hiddenGroups(Section.live);
    final Set<String> keys = user.hiddenItemKeys(Section.live);
    List<Channel> channels = db.search(
      Section.live,
      '',
      isHidden: _showHidden
          ? null
          : (String g, String n) =>
                groups.contains(g) || keys.contains(hiddenKey(g, n)),
    );
    final GroupIndex? gi = _groups;
    if (_grouping && gi != null) {
      channels = gi.collapse(channels, separated: _separated);
    }
    final Channel? c = await showGuide(
      context,
      channels: channels,
      epg: epg,
      // O mesmo filtro da lista ao lado, quando ela é a dos canais.
      group: _section == Section.live ? _group : null,
      query: _section == Section.live ? _query : '',
      playingUrl: _playingUrl,
      favoriteUrls: (_section == Section.live && _group == favoritesGroup)
          ? user.favorites(Section.live)
          : null,
      isFavorite: (Channel c) => _isFavoriteIn(Section.live, c),
      onFavorite: (Channel c) => _flipFavorite(Section.live, c),
    );
    if (c != null && mounted) {
      _play(c);
      _revealPlaying(c);
    }
  }

  void _onItemTap(Channel c) {
    if (_section == Section.series && c.url.startsWith(seriesUrlPrefix)) {
      unawaited(_openSeries(c));
    } else {
      if (_section != Section.live) _user?.addRecent(_section, c);
      _play(c);
    }
  }

  /// Programa atual: pelo cartão e, se não achar, por cada versão.
  Programme? _nowOn(Channel c, int now) {
    final EpgDb? epg = _epg;
    if (epg == null) return null;
    Programme? p = epg.nowNext(c.tvgId, now, name: c.name).$1;
    for (final ChannelVersion v in c.versions) {
      if (p != null) break;
      p = epg.nowNext(v.channel.tvgId, now, name: v.channel.name).$1;
    }
    return p;
  }

  bool _isFavorite(Channel c, Set<String> favs) =>
      favs.contains(c.url) ||
      c.versions.any((ChannelVersion v) => favs.contains(v.channel.url));

  bool _isFavoriteIn(Section s, Channel c) =>
      _isFavorite(c, _user?.favorites(s) ?? const <String>{});

  void _toggleFavorite(Channel c, bool favorite, {Section? section}) {
    final UserData? u = _user;
    if (u == null) return;
    final Section s = section ?? _section;
    if (favorite) {
      // Tira o cartão e qualquer versão dele que tenha sido marcada.
      u.setFavorite(s, c, favorite: false);
      for (final ChannelVersion v in c.versions) {
        u.setFavorite(s, v.channel, favorite: false);
      }
    } else {
      u.setFavorite(s, c, favorite: true);
    }
    _favChanged.value++;
    setState(() {});
  }

  void _flipFavorite(Section s, Channel c) =>
      _toggleFavorite(c, _isFavoriteIn(s, c), section: s);

  /// Coração do que está tocando, nos controles do player. No sorteio ele
  /// fica na faixa.
  Widget _playerFavorite() => ListenableBuilder(
    listenable: Listenable.merge(<Listenable>[_card, _favChanged]),
    builder: (BuildContext context, Widget? _) {
      final (Section, Channel)? c = _card.value;
      if (c == null) return const SizedBox.shrink();
      final bool fav = _isFavoriteIn(c.$1, c.$2);
      return IconButton(
        tooltip: fav ? tr.removeFavorite : tr.addFavorite,
        color: fav ? Colors.redAccent : Colors.white,
        icon: Icon(fav ? Icons.favorite : Icons.favorite_border),
        onPressed: () => _flipFavorite(c.$1, c.$2),
      );
    },
  );

  /// Clique num filme: abre os detalhes no espaço da lista. Nas séries e
  /// nos canais, o clique continua como antes.
  void _onPosterTap(Channel c) {
    if (_section != Section.movies) {
      _onItemTap(c);
      return;
    }
    setState(() {
      _detail = c;
      _detailExtra = _movieExtra(c);
    });
  }

  ApiAccess? _api() {
    final Profile? p = _profile;
    final CatalogDb? db = _db;
    return (p == null || db == null)
        ? null
        : deriveApiAccess(p.url, db.sampleItemUrl());
  }

  Future<MovieExtra?>? _movieExtra(Channel c) {
    final ApiAccess? api = _api();
    final int? sid = streamIdFromUrl(c.url);
    return (api == null || sid == null)
        ? null
        : fetchVodInfo(api, sid, allowInsecure: _profile!.allowInsecure);
  }

  /// Fecha a sinopse da sugestão, e o tempo dela volta a correr.
  void _closePick() {
    if (_pickOpen == null) return;
    _surprise.held = false;
    if (mounted) setState(() => _pickOpen = null);
  }

  /// Trocou de sugestão, escolheu algo ou parou: a sinopse era da outra.
  void _onPickChanged() {
    if (!identical(_pickOpen?.pick, _surprise.now.value)) _closePick();
  }

  void _closeDetail() {
    _closePick();
    if (_detail != null || _seriesOpen != null) {
      setState(() {
        _detail = null;
        _seriesOpen = null;
      });
    }
  }

  void _removeRecent(Channel c) {
    _user?.removeRecent(_section, c.url);
    setState(() {});
  }

  /// Faixa "Continuar assistindo" no topo de filmes e séries.
  Widget _recentRow(List<Channel> recent) {
    final ThemeData t = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
          child: Row(
            children: <Widget>[
              Icon(Icons.history, size: 18, color: t.colorScheme.primary),
              const SizedBox(width: 6),
              Text(tr.continueWatching, style: t.textTheme.titleSmall),
            ],
          ),
        ),
        SizedBox(
          height: 200,
          child: DragScroll(
            builder: (ScrollController scroll) => ListView.separated(
              controller: scroll,
              scrollDirection: Axis.horizontal,
              itemCount: recent.length,
              separatorBuilder: (BuildContext context, int i) =>
                  const SizedBox(width: 8),
              itemBuilder: (BuildContext context, int i) {
                final Channel c = recent[i];
                return SizedBox(
                  width: 116,
                  child: PosterCard(
                    key: ValueKey<String>('recent:${c.url}'),
                    channel: c,
                    selected: c.url == _playingUrl,
                    hidden: false,
                    onTap: () => _onPosterTap(c),
                    onDoubleTap: _section == Section.movies
                        ? () => _onItemTap(c)
                        : null,
                    onToggleHidden: () {},
                    onRemove: () => _removeRecent(c),
                  ),
                );
              },
            ),
          ),
        ),
        const Divider(height: 20),
      ],
    );
  }

  void _play(Channel c, {bool episode = false}) {
    _surprise.stop();
    _cancelNext();
    _newVideo();
    // Tocar outra coisa sai do modo "episódio de série".
    if (!episode) {
      _episode = null;
      _card.value = (_section, c);
    }
    if (c.isGroup) {
      unawaited(_playGroup(c, _playOrder(c), 0));
      return;
    }
    final int token = ++_playToken;
    // Episódio pode vir da sugestão, com a lista nos canais.
    final bool live = !episode && _section == Section.live;
    _watchLive(live ? c : null, url: c.url, label: c.name);
    setState(() {
      _title.value = c.name;
      _playingUrl = c.url;
    });
    if (live) {
      // Começou a tocar: foto do cartão na hora (zapear também atualiza).
      unawaited(
        _waitStart().then((bool ok) {
          if (ok && token == _playToken && mounted) {
            unawaited(_snapLive(fresh: true));
          }
        }),
      );
      _forgetVod();
      _player.open(Media(c.url));
      return;
    }
    unawaited(_openVod(c.url, <String>{c.url}));
    unawaited(
      _waitStart().then((bool ok) async {
        if (ok || token != _playToken || !mounted) return;
        await _serverAtFault(
          c.url,
          token,
          () {
            _playToken++;
            unawaited(_openVod(c.url, <String>{c.url}));
          },
          // Só estava demorando, e começou.
          cancel: () => _player.state.position > const Duration(seconds: 1),
        );
      }),
    );
  }

  // ---- retomar de onde parou ----------------------------------------------

  /// Abre filme ou episódio, do ponto em que parou se já foi visto. [keys]:
  /// os endereços do cartão (as versões do mesmo filme retomam juntas).
  Future<void> _openVod(String url, Set<String> keys, {String? card}) {
    _forgetVod();
    final Duration? at = _user?.position(keys);
    _vod = <String>{url, ?card};
    _vodSince = DateTime.now();
    if (at != null) {
      setState(() => _resumedAt = at);
      _resumedTimer = Timer(const Duration(seconds: 20), _hideResumed);
    }
    return _player.open(Media(url, start: at ?? Duration.zero));
  }

  /// Guarda o ponto do vídeo que sai e para de acompanhá-lo.
  void _forgetVod() {
    _saveVod();
    _vod = null;
    _hideResumed();
  }

  void _hideResumed() {
    _resumedTimer?.cancel();
    _resumedTimer = null;
    if (_resumedAt != null && mounted) setState(() => _resumedAt = null);
  }

  void _saveVod() {
    final Set<String>? keys = _vod;
    // Recém-aberto: a posição do player ainda pode ser a do vídeo anterior.
    if (keys == null ||
        DateTime.now().difference(_vodSince) < const Duration(seconds: 8)) {
      return;
    }
    _user?.savePosition(keys, _player.state.position, _player.state.duration);
  }

  void _restartVod() {
    _hideResumed();
    final Set<String>? keys = _vod;
    if (keys != null) _user?.clearPosition(keys);
    unawaited(_player.seek(Duration.zero));
  }

  Widget _resumedCard(Duration at) {
    String two(int n) => n.toString().padLeft(2, '0');
    final String mmss = '${two(at.inMinutes % 60)}:${two(at.inSeconds % 60)}';
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(tr.resumedAt(at.inHours > 0 ? '${at.inHours}:$mmss' : mmss)),
            const SizedBox(width: 12),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.replay),
              label: Text(tr.watchFromStart),
              onPressed: _restartVod,
            ),
            IconButton(
              tooltip: tr.close,
              icon: const Icon(Icons.close),
              onPressed: _hideResumed,
            ),
          ],
        ),
      ),
    );
  }

  // ---- me surpreenda ------------------------------------------------------

  void _onPointer(PointerEvent _) => _lastInput = DateTime.now();

  SurpriseSource? _surpriseSource() {
    final CatalogDb? db = _db;
    final UserData? user = _user;
    if (db == null || user == null) return null;
    return _surpriseSrc ??= SurpriseSource(
      catalog: db,
      series: _series,
      user: user,
      nowOn: (Channel c) =>
          _nowOn(c, DateTime.now().millisecondsSinceEpoch ~/ 1000)?.title,
    );
  }

  /// Ao abrir a lista, começa sozinho (se o usuário não desligou no botão).
  void _autoSurprise(int gen) {
    if (!mounted || gen != _gen || _player.state.playing) return;
    if (_user?.pref('surprise.auto') == '0') return;
    unawaited(_startSurprise());
  }

  /// Pergunta as categorias; false se o usuário fechou sem responder.
  Future<bool> _askSurprise() async {
    final SurpriseSource? src = _surpriseSource();
    final UserData? user = _user;
    if (src == null || user == null) return false;
    final int gen = _gen;
    final Map<Section, Set<String>>? r = await showSurpriseCategories(
      context,
      groups: <Section, List<String>>{
        for (final Section s in Section.values) s: src.allowed(s),
      },
      chosen: <Section, Set<String>>{
        for (final Section s in Section.values)
          s: user.surpriseGroups(s) ?? const <String>{},
      },
      sectionName: _sectionName,
    );
    if (r == null || !mounted || gen != _gen) return false;
    r.forEach(user.setSurpriseGroups);
    return true;
  }

  Future<void> _startSurprise() async {
    final UserData? user = _user;
    if (user == null) return;
    if (user.surpriseGroups(Section.live) == null) {
      final int token = _playToken;
      // Fechou sem responder, ou já escolheu algo para ver: não começa.
      if (!await _askSurprise() || token != _playToken) return;
    }
    if (!mounted) return;
    _cancelNext();
    _forgetVod();
    _playToken++;
    _watchLive(null);
    _lastInput = DateTime.now();
    _surprise.only.value = Section.values
        .where((Section s) => s.name == user.pref('surprise.only'))
        .firstOrNull;
    setState(() {
      _episode = null;
      _title.value = null;
      _card.value = null;
      _playingUrl = null;
      _surprise.start();
    });
  }

  void _toggleSurprise() {
    if (!_surprise.active) {
      _user?.setPref('surprise.auto', '1');
      unawaited(_startSurprise());
      return;
    }
    _user?.setPref('surprise.auto', '0');
    setState(_surprise.stop);
    unawaited(_player.stop());
  }

  /// Só canais, só filmes, só séries ou tudo. O que está tocando só é
  /// trocado se não for da seção escolhida.
  void _setSurpriseOnly(Section? s) {
    _surprise.only.value = s;
    _user?.setPref('surprise.only', s?.name ?? '');
    if (s != null && _surprise.now.value?.section != s) _surprise.start();
  }

  void _onSurpriseEnd(SurpriseEnd why) {
    if (!mounted) return;
    setState(_surprise.stop);
    if (why == SurpriseEnd.failing) {
      unawaited(_surpriseFailed());
      return;
    }
    if (why == SurpriseEnd.nothing) {
      _toast(tr.surpriseNothing);
      return;
    }
    // Não há mais o que ver em tela cheia, e o aviso fica na principal.
    final VideoState? v = _videoKey.currentState;
    if (v != null && v.isFullscreen()) unawaited(v.exitFullscreen());
    setState(() => _idleToken = _playToken);
  }

  // Aviso de que vai parar por falta de uso: por cima de tudo, para aparecer
  // também em tela cheia.
  OverlayEntry? _idleEntry;
  // Parou por falta de uso: fica escrito até o usuário voltar.
  int? _idleToken;

  void _onIdleWarning() {
    if (_surprise.idleLeft.value == null) {
      _idleEntry?.remove();
      _idleEntry = null;
      return;
    }
    if (_idleEntry != null || !mounted) return;
    _idleEntry = OverlayEntry(
      builder: (BuildContext context) => Positioned(
        left: 0,
        right: 0,
        bottom: 90,
        child: Center(
          child: ValueListenableBuilder<int?>(
            valueListenable: _surprise.idleLeft,
            builder: (BuildContext context, int? left, Widget? _) =>
                _idleCard(tr.stillThere(left ?? 0), tr.stillThereYes, () {
                  _lastInput = DateTime.now();
                  _surprise.idleLeft.value = null;
                }),
          ),
        ),
      ),
    );
    Overlay.of(context, rootOverlay: true).insert(_idleEntry!);
  }

  Widget _idleCard(String text, String action, VoidCallback onPressed) => Card(
    elevation: 8,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 12, 12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.bedtime_outlined),
          const SizedBox(width: 12),
          Flexible(child: Text(text)),
          const SizedBox(width: 16),
          FilledButton(onPressed: onPressed, child: Text(action)),
        ],
      ),
    ),
  );

  Future<Synopsis> _synopsisOf(SurprisePick p) async {
    final Channel c = p.item;
    switch (p.section) {
      case Section.live:
        final Programme? now = _nowOn(
          c,
          DateTime.now().millisecondsSinceEpoch ~/ 1000,
        );
        String hhmm(int secs) {
          final DateTime d = DateTime.fromMillisecondsSinceEpoch(secs * 1000);
          return '${d.hour.toString().padLeft(2, '0')}:'
              '${d.minute.toString().padLeft(2, '0')}';
        }
        return now == null
            ? const Synopsis()
            : Synopsis(
                facts: <String>[
                  now.title,
                  '${hhmm(now.start)}–${hhmm(now.stop)}',
                ],
                text: now.descr,
              );
      case Section.movies:
        final MovieExtra? x = await _movieExtra(c);
        return Synopsis(
          facts: <String>[
            if (c.year ?? yearFromName(c.name) case final int y) '$y',
            if (x?.durationSecs case final int d) durationText(d),
            ?x?.genre,
          ],
          text: x?.plot,
        );
      case Section.series:
        final Episode e = p.episode!;
        final (int? sid, String? plot) =
            _series?.seriesInfo(c.name) ?? (null, null);
        final ApiAccess? api = _api();
        final SeriesExtra? x = (sid == null || api == null)
            ? null
            : await fetchSeriesInfo(
                api,
                sid,
                allowInsecure: _profile!.allowInsecure,
              );
        final EpisodeExtra? ex = x?.of(e.season, e.episode);
        final String text = <String>[
          ?(x?.plot ?? plot),
          if (ex?.plot case final String t) '${episodeLabel(e)}: $t',
        ].join('\n\n');
        return Synopsis(
          facts: <String>[
            tr.seasonN(e.season),
            tr.episodeN(e.episode),
            if (ex?.durationSecs case final int d) durationText(d),
          ],
          text: text.isEmpty ? null : text,
        );
    }
  }

  /// Sinopse do sorteado, no lado esquerdo como as outras. Enquanto ela está
  /// aberta, ele não é trocado.
  void _togglePick(SurprisePick p) {
    if (_pickOpen != null) {
      _closePick();
      return;
    }
    final Channel c = p.item;
    final (int? sid, String? plot) = p.section == Section.series
        ? (_series?.seriesInfo(c.name) ?? (null, null))
        : (null, null);
    final ApiAccess? api = _api();
    _surprise.held = true;
    setState(
      () => _pickOpen = (
        pick: p,
        movie: p.section == Section.movies ? _movieExtra(c) : null,
        plot: plot,
        series: (sid == null || api == null)
            ? null
            : fetchSeriesInfo(api, sid, allowInsecure: _profile!.allowInsecure),
        live: p.section == Section.live ? _synopsisOf(p) : null,
      ),
    );
  }

  Widget _pickPanel() {
    final (
      :SurprisePick pick,
      :Future<MovieExtra?>? movie,
      :String? plot,
      :Future<SeriesExtra?>? series,
      :Future<Synopsis>? live,
    ) = _pickOpen!;
    final Channel c = pick.item;
    final Key key = ValueKey<String>('pick:${pick.url}');
    final bool fav = _isFavoriteIn(pick.section, c);
    void flip() => _flipFavorite(pick.section, c);
    void keep() => _keepSurprise(fromStart: false);
    switch (pick.section) {
      case Section.live:
        return ChannelPanel(
          key: key,
          name: c.name,
          logo: c.logo,
          synopsis: live!,
          favorite: fav,
          onBack: _closePick,
          onWatch: keep,
          onToggleFavorite: flip,
        );
      case Section.movies:
        return MoviePanel(
          key: key,
          movie: c,
          extra: movie,
          preferred: c,
          favorite: fav,
          onBack: _closePick,
          onPlay: (_) => keep(),
          onToggleFavorite: flip,
        );
      case Section.series:
        return SeriesPanel(
          key: key,
          title: c.name,
          cover: c.logo,
          episodes: pick.episodes,
          plot: plot,
          extra: series,
          lastUrl: pick.url,
          favorite: fav,
          onBack: _closePick,
          onToggleFavorite: flip,
          onPick: (Channel ep) {
            final int i = pick.episodes.indexWhere(
              (Episode e) => e.url == ep.url,
            );
            if (i == pick.index) {
              keep();
            } else if (i >= 0) {
              _playEpisode(c, pick.episodes, i);
            }
          },
        );
    }
  }

  /// A sinopse em tela cheia, onde não há lado esquerdo: janela sobre o vídeo.
  Future<void> _showSynopsis(BuildContext context, SurprisePick p) async {
    _surprise.held = true;
    final bool keep = await showSynopsis(
      context,
      title: p.item.name,
      cover: p.item.logo,
      icon: p.section == Section.live
          ? Icons.live_tv_outlined
          : Icons.movie_outlined,
      synopsis: _synopsisOf(p),
      favorites: _favChanged,
      isFavorite: () => _isFavoriteIn(p.section, p.item),
      onFavorite: () => _flipFavorite(p.section, p.item),
    );
    _surprise.held = false;
    if (keep && mounted && identical(_surprise.now.value, p)) {
      _keepSurprise(fromStart: false);
    }
  }

  Future<void> _surpriseFailed() async {
    final String? url = _db?.sampleItemUrl();
    final int token = _playToken;
    if (url != null && await _serverAtFault(url, token, _startSurprise)) return;
    if (token == _playToken) _toast(tr.surpriseFailing);
  }

  /// Fica com o sorteado: segue tocando sem abrir de novo, e passa a valer
  /// como escolha do usuário (histórico, próximo episódio, vigia do canal).
  void _keepSurprise({required bool fromStart}) {
    final SurprisePick? p = _surprise.stop();
    if (p == null) return;
    _cancelNext();
    _newVideo();
    _playToken++;
    final Episode? e = p.episode;
    String two(int n) => n.toString().padLeft(2, '0');
    final String name = e == null
        ? p.item.name
        : '${p.item.name} S${two(e.season)}E${two(e.episode)}';
    _card.value = (p.section, p.item);
    setState(() {
      _title.value = name;
      _playingUrl = p.url;
      _episode = e == null
          ? null
          : (series: p.item, eps: p.episodes, i: p.index);
    });
    if (p.section == Section.live) {
      _watchLive(p.item, url: p.url, label: name);
      unawaited(_snapLive(fresh: true));
      return;
    }
    _user?.addRecent(p.section, p.item);
    if (e != null) _user?.setPref('last.${p.item.name}', e.url);
    _vod = <String>{p.url};
    _vodSince = DateTime.now();
    if (fromStart) _restartVod();
  }

  /// Nome do que está tocando, no alto do vídeo; no sorteio quem mostra é a
  /// faixa dele ([surprise]).
  Widget _titleBar({Widget? surprise}) => ListenableBuilder(
    listenable: Listenable.merge(<Listenable>[_title, _surprise.now]),
    builder: (BuildContext context, Widget? _) {
      if (_surprise.now.value != null) {
        return surprise == null ? const SizedBox.shrink() : FitBar(surprise);
      }
      return Text(
        _title.value ?? '',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
          color: Colors.white,
          shadows: const <Shadow>[Shadow(blurRadius: 6)],
        ),
      );
    },
  );

  Widget _surpriseBar({bool fullscreen = false}) => SurpriseBar(
    surprise: _surprise,
    onKeep: _keepSurprise,
    onOnly: _setSurpriseOnly,
    onCategories: fullscreen ? null : () => unawaited(_askSurprise()),
    favorites: _favChanged,
    isFavorite: (SurprisePick p) => _isFavoriteIn(p.section, p.item),
    onFavorite: (SurprisePick p) => _flipFavorite(p.section, p.item),
    onSynopsis: (BuildContext c, SurprisePick p) =>
        fullscreen ? unawaited(_showSynopsis(c, p)) : _togglePick(p),
    seconds: _surpriseSeconds,
    onSeconds: (int s) => _user?.setPref('surprise.seconds', '$s'),
  );

  /// Passa a vigiar [card] (ao vivo) ou, com null, para de vigiar.
  void _watchLive(
    Channel? card, {
    String url = '',
    String label = '',
    List<ChannelVersion> left = const <ChannelVersion>[],
    Set<ChannelVersion> tried = const <ChannelVersion>{},
  }) {
    _live = card == null
        ? null
        : (card: card, url: url, label: label, left: left, tried: tried);
    _liveRetries = 0;
    _liveOkSince = _lastMove = DateTime.now();
  }

  /// A cada 2 s: se o canal ao vivo está "tocando" mas a imagem não anda há
  /// [_stallLimit], tenta recuperar. Pausa sua não conta.
  void _checkStall() {
    if (_live == null || _recovering) return;
    final DateTime now = DateTime.now();
    final Duration pos = _player.state.position;
    if (pos != _lastPos) {
      _lastPos = pos;
      _lastMove = now;
      // Um minuto sem travar: a próxima travada começa reconectando de novo.
      if (now.difference(_liveOkSince) > const Duration(minutes: 1)) {
        _liveRetries = 0;
      }
      if (now.difference(_liveOkSince) > const Duration(seconds: 5)) {
        unawaited(_snapLive());
      }
      return;
    }
    if (!_player.state.playing) {
      _lastMove = now;
      return;
    }
    // Ainda abrindo (nada tocou): dá mais tempo antes de chamar de travada.
    final Duration limit = pos == Duration.zero
        ? const Duration(seconds: 20)
        : _stallLimit;
    if (now.difference(_lastMove) >= limit) unawaited(_recoverLive());
  }

  /// Canal travado: reconecta (1 vez se há outras versões, até 3 se não há);
  /// se não voltar, ou travar de novo no primeiro minuto, troca de versão.
  Future<void> _recoverLive() async {
    final ({
      Channel card,
      String url,
      String label,
      List<ChannelVersion> left,
      Set<ChannelVersion> tried,
    })?
    live = _live;
    if (live == null || _recovering || !mounted) return;
    _recovering = true;
    try {
      final int max = live.left.isEmpty ? 3 : 1;
      while (_liveRetries < max) {
        _liveRetries++;
        _toast(tr.liveStalledReconnecting(live.card.name));
        final int token = ++_playToken;
        final Future<bool> started = _waitStart();
        await _player.open(Media(live.url));
        final bool ok = await started;
        if (token != _playToken || !mounted || !identical(live, _live)) {
          return;
        }
        if (ok) {
          _liveOkSince = DateTime.now();
          return;
        }
      }
      if (live.left.isEmpty) {
        final int token = _playToken;
        if (await _serverAtFault(live.url, token, () => _reopenLive(live))) {
          return;
        }
        _toast(tr.liveNotBack(live.card.name));
        _live = null;
        return;
      }
      _toast(
        tr.liveSwitching(
          versionName(live.label),
          versionName(live.left.first.label),
        ),
      );
      unawaited(
        _playGroup(live.card, live.left, 0, tried: live.tried, live: true),
      );
    } finally {
      _recovering = false;
      _lastMove = DateTime.now();
    }
  }

  // As escolhas de versão feitas à mão valem para TODOS os cartões da
  // seção: guarda as últimas 10 marcas ("4K", "L", "FHD"...), e as duas mais
  // escolhidas abrem primeiro.
  String get _choicesKey => 'ver.choices.${_section.name}';

  List<String> get _prefMarks =>
      topMarks(decodeChoices(_user?.pref(_choicesKey)));

  /// Versão que abre primeiro neste cartão (para marcar no menu).
  String? _chosenName(Channel card) =>
      _prefMarks.isEmpty ? null : _playOrder(card).first.channel.name;

  /// Ordem de tentativa: 1ª e 2ª marcas preferidas; depois a automática.
  List<ChannelVersion> _playOrder(Channel card) => orderByPreference(
    card.versions,
    (ChannelVersion v) => v.mark,
    _prefMarks,
  );

  /// Abre de novo o canal que tocava, na mesma versão.
  void _reopenLive(
    ({
      Channel card,
      String url,
      String label,
      List<ChannelVersion> left,
      Set<ChannelVersion> tried,
    })
    live,
  ) {
    if (live.card.isGroup) {
      bool same(ChannelVersion v) => v.channel.url == live.url;
      final List<ChannelVersion> all = _playOrder(live.card);
      unawaited(
        _playGroup(
          live.card,
          <ChannelVersion>[
            ...all.where(same),
            ...all.where((ChannelVersion v) => !same(v)),
          ],
          0,
          live: true,
        ),
      );
      return;
    }
    _playToken++;
    _watchLive(live.card, url: live.url, label: live.label);
    setState(() {
      _title.value = live.card.name;
      _playingUrl = live.url;
    });
    unawaited(_player.open(Media(live.url)));
  }

  /// Vê se a culpa é do servidor, e não do canal ou filme de [url]. Caiu:
  /// para tudo, avisa e, quando ele voltar, chama [resume]. Não entrega nem a
  /// lista: avisa, e [resume] fica no "Tentar agora". False se
  /// está tudo bem com ele, ou se [cancel] diz que não precisa mais.
  Future<bool> _serverAtFault(
    String url,
    int token,
    VoidCallback resume, {
    bool Function()? cancel,
  }) async {
    final Profile? p = _profile;
    final (bool up, bool refused) = await (
      serverUp(url),
      p != null
          ? listRefused(p.url, allowInsecure: p.allowInsecure)
          : Future<bool>.value(false),
    ).wait;
    if (token != _playToken || !mounted) return true;
    if (up && !refused || (cancel?.call() ?? false)) return false;
    if (up) {
      _showRefused(token, resume);
    } else {
      unawaited(_waitServer(url, token, resume));
    }
    return true;
  }

  void _showRefused(int token, VoidCallback resume) {
    _stopForOutage();
    final Completer<void> wake = _downWake = Completer<void>();
    setState(() {
      _down = (token: token, refused: true);
      _downChecking = false;
    });
    unawaited(
      wake.future.then((_) {
        if (token != _playToken || !mounted) return;
        setState(() => _down = null);
        resume();
      }),
    );
  }

  void _stopForOutage() {
    // O aviso toma o lugar do "tentando a versão tal".
    ScaffoldMessenger.of(context).clearSnackBars();
    _watchLive(null);
    _forgetVod();
    unawaited(_player.stop());
  }

  Future<void> _waitServer(String url, int token, VoidCallback resume) async {
    _stopForOutage();
    // Depois de meia hora desiste: não volta a tocar sozinho de madrugada.
    final DateTime end = DateTime.now().add(const Duration(minutes: 30));
    int secs = 10;
    while (DateTime.now().isBefore(end)) {
      setState(() {
        _down = (token: token, refused: false);
        _downChecking = false;
      });
      final Completer<void> wake = _downWake = Completer<void>();
      await Future.any(<Future<void>>[
        wake.future,
        Future<void>.delayed(Duration(seconds: secs)),
      ]);
      if (token != _playToken || !mounted) return;
      setState(() => _downChecking = true);
      final bool up = await serverUp(url);
      if (token != _playToken || !mounted) return;
      if (up) {
        setState(() => _down = null);
        resume();
        return;
      }
      secs = min(60, secs * 2);
    }
    _giveUpServer();
  }

  void _giveUpServer() {
    _playToken++;
    setState(() {
      _down = null;
      _title.value = null;
      _card.value = null;
      _playingUrl = null;
    });
  }

  Widget _outageCard({required bool refused}) => Card(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              refused ? Icons.lock_outline : Icons.cloud_off_outlined,
              size: 36,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 8),
            Text(
              refused ? tr.accessOff : tr.serverDown,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              refused
                  ? tr.accessOffText
                  : tr.serverDownText(_title.value ?? tr.surprise),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: <Widget>[
                FilledButton.icon(
                  icon: const Icon(Icons.refresh),
                  label: Text(tr.serverTryNow),
                  onPressed: _downChecking
                      ? null
                      : () {
                          final Completer<void>? w = _downWake;
                          if (w != null && !w.isCompleted) w.complete();
                        },
                ),
                TextButton(onPressed: _giveUpServer, child: Text(tr.cancel)),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  // Quantas versões seguidas pode tentar sozinho sem nenhuma abrir.
  static const int _maxVersionFailures = 3;

  /// Toca a versão [i] de [order]; se ela não começar, tenta a próxima
  /// sozinha, até [_maxVersionFailures] seguidas ([failures]).
  Future<void> _playGroup(
    Channel card,
    List<ChannelVersion> order,
    int i, {
    Set<ChannelVersion> tried = const <ChannelVersion>{},
    int failures = 0,
    bool? live,
  }) async {
    final int token = ++_playToken;
    final ChannelVersion v = order[i];
    _live = null;
    // Filmes: trocar sozinho poderia mudar de dublado para legendado; o app
    // pergunta. Canais ao vivo: as versões são o mesmo sinal, troca sozinho.
    final bool ask = !(live ?? _section == Section.live);
    setState(() {
      _title.value = '${card.name} · ${versionName(v.label)}';
      _playingUrl = card.url;
    });
    final Future<bool> started = _waitStart();
    if (ask) {
      await _openVod(v.channel.url, <String>{
        card.url,
        for (final ChannelVersion x in card.versions) x.channel.url,
      }, card: card.url);
    } else {
      _forgetVod();
      await _player.open(Media(v.channel.url));
    }
    final bool ok = await started;
    final Set<ChannelVersion> done = <ChannelVersion>{...tried, v};
    if (ok && token == _playToken && mounted && !ask) {
      _watchLive(
        card,
        url: v.channel.url,
        label: v.label,
        left: <ChannelVersion>[
          for (final ChannelVersion x in order)
            if (!done.contains(x)) x,
        ],
        tried: done,
      );
      unawaited(_snapLive(fresh: true));
    }
    if (ok || token != _playToken || !mounted) return;
    final List<ChannelVersion> left = <ChannelVersion>[
      for (final ChannelVersion x in order)
        if (!done.contains(x)) x,
    ];
    if (left.isEmpty || !ask && failures + 1 >= _maxVersionFailures) {
      // Versão que falha é comum. Só quando nenhuma abre vale perguntar se o
      // problema é o servidor.
      if (await _serverAtFault(
        v.channel.url,
        token,
        () => unawaited(_playGroup(card, _playOrder(card), 0, live: !ask)),
      )) {
        return;
      }
      unawaited(_player.stop());
      _toast(
        left.isEmpty
            ? tr.noVersionOpened(card.name)
            : tr.liveNotBack(card.name),
      );
      return;
    }
    if (!ask) {
      _toast(
        tr.versionFailedTrying(
          versionName(v.label),
          versionName(left.first.label),
        ),
      );
      await _playGroup(
        card,
        left,
        0,
        tried: done,
        failures: failures + 1,
        live: true,
      );
      return;
    }
    final ChannelVersion? next = await showDialog<ChannelVersion>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(tr.versionFailedTitle(versionName(v.label))),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(tr.tryAnotherVersion(card.name)),
            const SizedBox(height: 8),
            for (final ChannelVersion x in left)
              ListTile(
                dense: true,
                leading: const Icon(Icons.play_arrow),
                title: Text(versionName(x.label)),
                onTap: () => Navigator.pop(ctx, x),
              ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(tr.cancel),
          ),
        ],
      ),
    );
    if (next == null || !mounted || token != _playToken) return;
    await _playGroup(
      card,
      <ChannelVersion>[next, ...left.where((ChannelVersion x) => x != next)],
      0,
      tried: done,
      live: false,
    );
  }

  /// Versão escolhida à mão: fica guardada como a preferida deste cartão
  /// e toca (se não abrir, tenta as outras).
  void _playVersion(Channel card, Channel version) {
    _surprise.stop();
    _cancelNext();
    _newVideo();
    _episode = null;
    _card.value = (_section, card);
    final ChannelVersion v = card.versions.firstWhere(
      (ChannelVersion x) => x.channel.url == version.url,
    );
    _user?.setPref(
      _choicesKey,
      encodeChoices(
        pushChoice(decodeChoices(_user?.pref(_choicesKey)), v.mark),
      ),
    );
    setState(() {}); // os outros cartões passam a marcar a nova preferência
    // Esta escolhida primeiro; se não abrir, as outras.
    final List<ChannelVersion> order = <ChannelVersion>[
      v,
      ..._playOrder(card).where((ChannelVersion x) => x != v),
    ];
    unawaited(_playGroup(card, order, 0));
  }

  /// True quando o vídeo começa a andar; false se der erro ou passar 12 s.
  Future<bool> _waitStart() {
    final Completer<bool> done = Completer<bool>();
    late final StreamSubscription<Duration> pos;
    late final StreamSubscription<String> err;
    final Timer limit = Timer(const Duration(seconds: 12), () {
      if (!done.isCompleted) done.complete(false);
    });
    pos = _player.stream.position.listen((Duration d) {
      if (d > const Duration(seconds: 1) && !done.isCompleted) {
        done.complete(true);
      }
    });
    err = _player.stream.error.listen((String _) {
      if (!done.isCompleted) done.complete(false);
    });
    return done.future.whenComplete(() {
      limit.cancel();
      pos.cancel();
      err.cancel();
    });
  }

  void _toggleGroup(String g, bool hidden) {
    _user?.setGroupHidden(_section, g, hidden: !hidden);
    setState(() {
      if (_group == g && !hidden && !_showHidden) _group = null;
    });
  }

  void _toggleItem(Channel c, bool hidden) {
    // Um cartão agrupado oculta (ou mostra) todas as versões.
    final List<Channel> all = c.isGroup
        ? <Channel>[for (final ChannelVersion v in c.versions) v.channel]
        : <Channel>[c];
    for (final Channel x in all) {
      final String? g = (_group == null || _group == favoritesGroup)
          ? x.group
          : _group;
      if (g == null) continue;
      _user?.setItemHidden(_section, g, x.name, hidden: !hidden);
    }
    setState(() {});
  }

  // ---- interface ----------------------------------------------------------

  void _setQuery(String v) {
    _debounce?.cancel();
    _query = v;
    if (_searchCtl.text != v) _searchCtl.text = v;
  }

  void _onQuery(String v) {
    _closeDetail();
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _query = v);
    });
  }

  bool _isHidden(Channel c, Set<String> hidden) => c.isGroup
      ? c.versions.every((ChannelVersion v) => _isHidden(v.channel, hidden))
      : ((_group != null && _group != favoritesGroup)
            ? hidden.contains(c.name)
            : hidden.contains(hiddenKey(c.group ?? '', c.name)));

  @override
  Widget build(BuildContext context) {
    final Profile? cur = _profile;
    // Qualquer movimento ou clique do mouse zera a contagem da tela cheia.
    return Listener(
      onPointerHover: (_) => _lastMouse = DateTime.now(),
      onPointerMove: (_) => _lastMouse = DateTime.now(),
      onPointerDown: (_) => _lastMouse = DateTime.now(),
      onPointerSignal: (_) => _lastMouse = DateTime.now(),
      child: Scaffold(
        appBar: AppBar(
          bottom: _listBusy
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(24),
                  child: ValueListenableBuilder<String?>(
                    valueListenable: _listProgress,
                    builder: (BuildContext context, String? v, Widget? _) =>
                        Column(
                          children: <Widget>[
                            const LinearProgressIndicator(minHeight: 2),
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Text(
                                tr.updatingListProgress(v ?? ''),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                  ),
                )
              : null,
          title: Text('Bukanero${cur == null ? '' : ' · ${cur.name}'}'),
          actions: <Widget>[
            IconButton(
              tooltip: _listBusy ? tr.updatingList : tr.refreshListBackground,
              icon: const Icon(Icons.refresh),
              onPressed: (cur == null || _listBusy) ? null : _refreshList,
            ),
            PopupMenuButton<String>(
              tooltip: tr.profiles,
              icon: const Icon(Icons.account_circle),
              onSelected: _onMenu,
              itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
                for (final Profile p in _profiles)
                  CheckedPopupMenuItem<String>(
                    value: 'p:${p.id}',
                    checked: p.id == cur?.id,
                    child: Text(p.name),
                  ),
                const PopupMenuDivider(),
                PopupMenuItem<String>(
                  value: 'new',
                  child: Text(tr.newProfileMenu),
                ),
                if (cur != null)
                  PopupMenuItem<String>(
                    value: 'edit',
                    child: Text(tr.editProfileMenu),
                  ),
                if (cur != null)
                  PopupMenuItem<String>(
                    value: 'delete',
                    child: Text(tr.deleteProfileMenu),
                  ),
              ],
            ),
            IconButton(
              tooltip: tr.settings,
              icon: const Icon(Icons.settings_outlined),
              onPressed: _openSettings,
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: _future == null
            ? Center(
                child: FilledButton(
                  onPressed: _addProfile,
                  child: Text(tr.createProfile),
                ),
              )
            : FutureBuilder<CatalogDb>(future: _future, builder: _content),
      ),
    );
  }

  Widget _content(BuildContext context, AsyncSnapshot<CatalogDb> snap) {
    if (snap.connectionState != ConnectionState.done) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const CircularProgressIndicator(),
            const SizedBox(height: 12),
            Text(tr.firstDownload),
            ValueListenableBuilder<String?>(
              valueListenable: _listProgress,
              builder: (BuildContext context, String? v, Widget? _) =>
                  Text(v ?? '', style: Theme.of(context).textTheme.bodySmall),
            ),
          ],
        ),
      );
    }
    if (snap.hasError) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                tr.errorPrefix('${snap.error}'),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => _select(_profile!, refresh: true),
                child: Text(tr.tryAgain),
              ),
            ],
          ),
        ),
      );
    }

    // Redesenha a tela quando o idioma muda (os textos vêm de `tr`).
    Localizations.localeOf(context);
    // Depois de uma atualização em segundo plano, _db é o catálogo novo.
    final CatalogDb db = _db ?? snap.data!;
    final SortMode curSort = _sorts[_section] ?? SortMode.listOrder;
    db.sort = curSort;
    _series?.sort = curSort;
    final UserData? user = _user;
    if (user == null) return const SizedBox.shrink();

    final Map<String, int> counts = _counts[_section] ??=
        _section == Section.series
        ? (_series?.groupCounts() ?? db.groupCounts(_section))
        : db.groupCounts(_section);
    final Set<String> hiddenGroups = user.hiddenGroups(_section);
    final List<String> groups =
        counts.keys
            .where((String g) => _showHidden || !hiddenGroups.contains(g))
            .toList()
          ..sort();

    final Profile? p = _profile;
    if (p == null) return const SizedBox.shrink();
    final Section section = _section;
    final String? group = _group;
    final bool favMode = group == favoritesGroup;
    final Set<String> allHidden = user.hiddenItemKeys(section);
    final Set<String> hiddenItems = (group != null && !favMode)
        ? user.hiddenItems(section, group)
        : allHidden;

    // A lista só é refeita quando muda algo que entra nela, e é montada
    // noutro isolate (todos os filmes levam ~150 ms; num PC lento, bem mais):
    // a tela troca na hora. Numa seção ou categoria nova aparece o
    // carregando; na mesma (busca, ocultar...), a anterior até a nova chegar.
    final List<Object?> listKey = <Object?>[
      db,
      _series,
      _groups,
      user,
      user.revision,
      section,
      group,
      _query,
      curSort,
      _showHidden,
      _grouping,
      _separated,
    ];
    final bool fresh = _listCache != null && _sameKey(listKey, _listKey);
    if (!fresh) {
      _requestList(
        listKey,
        ListRequest(
          catalogPath: catalogDbPath(p),
          seriesPath: _series == null ? null : seriesDbPath(p),
          metaPath: db.hasMeta ? metaDbPath(p) : null,
          groupsPath: (_grouping && _groups != null) ? groupsDbPath(p) : null,
          section: section,
          group: favMode ? null : group,
          query: _query,
          sort: curSort,
          showHidden: _showHidden,
          hiddenGroups: hiddenGroups,
          hiddenItems: hiddenItems,
          allHidden: allHidden,
          separated: _separated,
          favorites: favMode ? user.favoriteList(section) : null,
        ),
        group,
      );
    }
    final bool loading =
        !fresh && (_listSection != section || _listGroup != group);
    final List<Channel> items = loading
        ? const <Channel>[]
        : (_listCache ?? const <Channel>[]);

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        // Normal: grade e vídeo lado a lado. Ampliada: a grade toma o lugar
        // do vídeo, que continua tocando numa coluna estreita.
        final double normal = _section == Section.live ? 440 : 640;
        final double width = _wide
            ? (box.maxWidth - _miniVideoWidth).clamp(normal, box.maxWidth)
            : normal;
        return Row(
          children: <Widget>[
            AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
              width: width,
              child: _itemColumn(
                items,
                hiddenItems,
                loading: loading,
                groups: groups,
                counts: counts,
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: Stack(
                children: <Widget>[
                  // Coberta pelo player: só para a foto do carrossel.
                  Positioned(
                    left: 0,
                    top: 0,
                    width: _snapFrameSize.width,
                    height: _snapFrameSize.height,
                    child: RepaintBoundary(
                      key: _snapFrame,
                      child: Video(controller: _video, controls: null),
                    ),
                  ),
                  Positioned.fill(
                    child: PlayerView(
                      controller: _video,
                      videoKey: _videoKey,
                      topBar: _titleBar(),
                      fullscreenBar: _titleBar(
                        surprise: _surpriseBar(fullscreen: true),
                      ),
                      favoriteButton: _playerFavorite(),
                      episodeMode: _episode != null,
                      onPrevious: (_episode != null && _episode!.i > 0)
                          ? () => _stepEpisode(-1)
                          : null,
                      onNext:
                          (_episode != null &&
                              _episode!.i + 1 < _episode!.eps.length)
                          ? () => _stepEpisode(1)
                          : null,
                    ),
                  ),
                  if (_nextIn != null && _episode != null)
                    Positioned(
                      right: 16,
                      bottom: 80,
                      child: _nextEpisodeCard(),
                    ),
                  if (_resumedAt case final Duration at when _nextIn == null)
                    Positioned(right: 16, bottom: 80, child: _resumedCard(at)),
                  Positioned(
                    top: 12,
                    left: 12,
                    right: 12,
                    child: _surpriseBar(),
                  ),
                  if (_idleToken == _playToken && !_surprise.active)
                    Center(
                      child: _idleCard(
                        tr.surpriseIdle,
                        tr.surpriseResume,
                        () => unawaited(_startSurprise()),
                      ),
                    ),
                  if (_down case final ({int token, bool refused}) d
                      when d.token == _playToken)
                    Center(child: _outageCard(refused: d.refused)),
                  if (_perf.running)
                    Positioned(
                      top: 56,
                      left: 8,
                      child: PerfOverlay(monitor: _perf),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  /// Pede a lista de [key] ao isolate. Uma de cada vez: quando a atual
  /// termina, a tela se redesenha e pede a mais nova, se ainda faltar.
  void _requestList(List<Object?> key, ListRequest req, String? group) {
    if (_listPending != null) return;
    if (_listFailed != null && _sameKey(key, _listFailed)) return;
    _listPending = key;
    buildListInBackground(req).then(
      (List<Channel> items) {
        if (!mounted) return;
        setState(() {
          _listPending = null;
          _listCache = items;
          _listKey = key;
          _listSection = req.section;
          _listGroup = group;
        });
      },
      onError: (Object _) {
        if (!mounted) return;
        setState(() {
          _listPending = null;
          _listFailed = key;
        });
      },
    );
  }

  static bool _sameKey(List<Object?> a, List<Object?>? b) {
    if (b == null || a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static const double _miniVideoWidth = 360;

  static String _sectionName(Section s) => switch (s) {
    Section.live => tr.liveChannels,
    Section.movies => tr.movies,
    Section.series => tr.series,
  };

  Future<void> _pickCategory(
    List<String> groups,
    Map<String, int> counts,
  ) async {
    final UserData? user = _user;
    if (user == null) return;
    bool isHidden(String g) => user.hiddenGroups(_section).contains(g);
    final CategoryChoice? c = await showCategoryPicker(
      context,
      title: tr.categoriesOf(_sectionName(_section)),
      groups: groups,
      counts: counts,
      selected: _group,
      isHidden: isHidden,
      onToggleHidden: (String g) => _toggleGroup(g, isHidden(g)),
      favorites: user.favoriteList(_section).length,
    );
    if (c == null || !mounted) return;
    _closePick();
    setState(() {
      _group = c.group;
      _detail = null;
      _seriesOpen = null;
      _setQuery('');
    });
  }

  /// Nome da ordem na seção atual ("recentes" quer dizer coisas diferentes
  /// em filmes e séries).
  String _sortLabel(SortMode m) => switch ((m, _section)) {
    (SortMode.recent, Section.series) => tr.sortRecentSeries,
    (SortMode.recent, _) => tr.sortRecent,
    (SortMode.listOrder, _) => tr.sortListOrder,
    (SortMode.listOrderReverse, _) => tr.sortListOrderReverse,
    (SortMode.rating, _) => tr.sortRating,
    (SortMode.year, _) => tr.sortYear,
    _ => m.label,
  };

  Widget _sortMenu() {
    final ThemeData t = Theme.of(context);
    final SortMode cur = _sorts[_section] ?? SortMode.listOrder;
    return PopupMenuButton<Object>(
      tooltip: tr.sortBy(_sortLabel(cur)),
      icon: const Icon(Icons.sort),
      style: IconButton.styleFrom(
        backgroundColor: t.colorScheme.secondaryContainer,
        foregroundColor: t.colorScheme.onSecondaryContainer,
      ),
      onSelected: (Object v) => v is SortMode
          ? _setSort(v)
          : switch (v) {
              'separated' => _showSeparated(),
              'review' => _reviewGroups(),
              _ => _toggleGrouping(),
            },
      itemBuilder: (BuildContext context) => <PopupMenuEntry<Object>>[
        if (_section != Section.series) ...<PopupMenuEntry<Object>>[
          CheckedPopupMenuItem<Object>(
            value: 'group',
            checked: _grouping,
            child: Text(tr.groupRepeatedVersions),
          ),
          if (_grouping && _groups != null)
            PopupMenuItem<Object>(
              value: 'review',
              child: Text(tr.reviewGroupsMenu),
            ),
          if (_separated.isNotEmpty)
            PopupMenuItem<Object>(
              value: 'separated',
              child: Text(tr.separatedGroupsMenu(_separated.length)),
            ),
          const PopupMenuDivider(),
        ],
        for (final SortMode m in SortMode.values)
          if (!m.needsMeta || _section != Section.live)
            CheckedPopupMenuItem<Object>(
              value: m,
              enabled: !m.needsMeta || _hasMeta,
              checked: cur == m,
              child: Text(
                (m.needsMeta && !_hasMeta)
                    ? (_metaBusy
                          ? tr.sortModeLoading(_sortLabel(m))
                          : tr.sortModeUnavailable(_sortLabel(m)))
                    : _sortLabel(m),
              ),
            ),
      ],
    );
  }

  Widget _sectionPicker({bool expanded = false}) {
    return SectionSwitch(
      expanded: expanded,
      selected: _section,
      onChanged: (Section s) => setState(() {
        _section = s;
        _pickOpen = null;
        _surprise.held = false;
        _detail = null;
        _seriesOpen = null;
        _group = null;
        _setQuery('');
      }),
    );
  }

  Widget _itemColumn(
    List<Channel> items,
    Set<String> hiddenItems, {
    required List<String> groups,
    required Map<String, int> counts,
    bool loading = false,
  }) {
    final ThemeData t = Theme.of(context);
    final bool live = _section == Section.live;
    final int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final Set<String> favs = _user?.favorites(_section) ?? const <String>{};
    // Trocar de seção ou categoria cria uma lista nova: a rolagem volta ao
    // começo em vez de continuar no fim da categoria anterior.
    final Key listKey = ValueKey<String>('${_section.name}|$_group');
    Widget liveTile(BuildContext context, int i) {
      final Channel c = items[i];
      final bool hidden = _isHidden(c, hiddenItems);
      final Widget tile = LiveTile(
        key: ValueKey<String>(c.url),
        channel: c,
        selected: c.url == _playingUrl,
        hidden: hidden,
        nowSecs: now,
        current: _nowOn(c, now),
        onTap: () => _play(c),
        onToggleHidden: () => _toggleItem(c, hidden),
        onPickVersion: (Channel v) => _playVersion(c, v),
        onSeparate: () => _separate(c),
        chosenVersion: c.isGroup ? _chosenName(c) : null,
        favorite: _isFavorite(c, favs),
        onToggleFavorite: () => _toggleFavorite(c, _isFavorite(c, favs)),
        onRegroup: _separatedKeyOf(c) == null
            ? null
            : () => _regroup(_separatedKeyOf(c)!),
      );
      return c.url == _playingUrl
          ? KeyedSubtree(key: _playingTile, child: tile)
          : tile;
    }

    Widget body;
    if (loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (items.isEmpty) {
      body = Center(child: Text(tr.nothingHere));
    } else if (live && !_wide) {
      body = ListView.builder(
        key: listKey,
        controller: _liveScroll,
        itemCount: items.length,
        itemBuilder: liveTile,
      );
    } else if (live) {
      // Ampliada: canais em colunas.
      body = GridView.builder(
        key: listKey,
        controller: _liveScroll,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 420,
          mainAxisExtent: 84,
        ),
        itemCount: items.length,
        itemBuilder: liveTile,
      );
    } else {
      final List<Channel> recent = _query.isEmpty
          ? (_user?.recent(_section) ?? const <Channel>[])
          : const <Channel>[];
      body = CustomScrollView(
        key: listKey,
        slivers: <Widget>[
          if (recent.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
              sliver: SliverToBoxAdapter(child: _recentRow(recent)),
            ),
          SliverPadding(
            padding: const EdgeInsets.all(8),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 150,
                childAspectRatio: 0.58,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
              ),
              itemCount: items.length,
              itemBuilder: (BuildContext context, int i) {
                final Channel c = items[i];
                final bool hidden = _isHidden(c, hiddenItems);
                return PosterCard(
                  key: ValueKey<String>(c.url),
                  channel: c,
                  selected: c.url == _playingUrl,
                  hidden: hidden,
                  onTap: () => _onPosterTap(c),
                  onDoubleTap: _section == Section.movies
                      ? () => _onItemTap(c)
                      : null,
                  onToggleHidden: () => _toggleItem(c, hidden),
                  onPickVersion: (Channel v) {
                    _user?.addRecent(_section, c);
                    _playVersion(c, v);
                  },
                  onSeparate: () => _separate(c),
                  chosenVersion: c.isGroup ? _chosenName(c) : null,
                  favorite: _isFavorite(c, favs),
                  onToggleFavorite: () =>
                      _toggleFavorite(c, _isFavorite(c, favs)),
                  onRegroup: _separatedKeyOf(c) == null
                      ? null
                      : () => _regroup(_separatedKeyOf(c)!),
                );
              },
            ),
          ),
        ],
      );
    }

    final ({
      Channel series,
      List<Episode> eps,
      String? plot,
      Future<SeriesExtra?>? extra,
    })?
    open = _seriesOpen;
    // O painel abre por cima da grade, que continua montada e escondida:
    // a árvore é a mesma com ou sem painel, e ao voltar a rolagem está onde
    // estava.
    Widget? panel;
    if (open != null && _section == Section.series) {
      panel = SeriesPanel(
        key: ValueKey<String>('series:${open.series.url}'),
        title: open.series.name,
        cover: open.series.logo,
        episodes: open.eps,
        plot: open.plot,
        extra: open.extra,
        lastUrl: _user?.pref('last.${open.series.name}'),
        onPick: _onEpisodePicked,
        onBack: _closeDetail,
        favorite: _isFavorite(open.series, favs),
        onToggleFavorite: () =>
            _toggleFavorite(open.series, _isFavorite(open.series, favs)),
      );
    }

    final Channel? detail = _detail;
    if (detail != null && _section == Section.movies) {
      panel = MoviePanel(
        key: ValueKey<String>('detail:${detail.url}'),
        movie: detail,
        extra: _detailExtra,
        preferred: detail.isGroup ? _playOrder(detail).first.channel : detail,
        favorite: _isFavorite(detail, favs),
        onBack: _closeDetail,
        onToggleFavorite: () =>
            _toggleFavorite(detail, _isFavorite(detail, favs)),
        onPlay: (Channel? version) {
          _user?.addRecent(_section, detail);
          if (version == null) {
            _play(detail);
          } else {
            _playVersion(detail, version);
          }
        },
      );
    }
    if (_pickOpen != null) panel = _pickPanel();
    // StackFit.expand: a grade escondida mede zero; sem isso o painel
    // ficava com largura zero e não aparecia.
    body = Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Offstage(offstage: panel != null, child: body),
        if (panel != null) Positioned.fill(child: panel),
      ],
    );

    final String? group = _group;
    final Widget category = CategoryButton(
      label: group == favoritesGroup
          ? tr.favorites
          : (group ?? tr.allCategories),
      count: group == favoritesGroup
          ? items.length
          : (group == null
                ? counts.values.fold<int>(0, (int a, int b) => a + b)
                : counts[group]),
      onPressed: () => _pickCategory(groups, counts),
    );
    final Widget expand = IconButton.filledTonal(
      tooltip: _wide ? tr.shrinkList : tr.expandList,
      icon: Icon(_wide ? Icons.close_fullscreen : Icons.open_in_full),
      onPressed: () => setState(() => _wide = !_wide),
    );
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints c) {
              const Widget gap = SizedBox(width: 4);
              // Lista ao lado do vídeo: seções e categoria têm uma linha cada,
              // senão os nomes não cabem. Ampliada, tudo numa só.
              return c.maxWidth < 680
                  ? Column(
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Expanded(child: _sectionPicker(expanded: true)),
                            gap,
                            expand,
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: <Widget>[
                            Expanded(child: category),
                            gap,
                            _sortMenu(),
                          ],
                        ),
                      ],
                    )
                  : Row(
                      children: <Widget>[
                        _sectionPicker(),
                        const SizedBox(width: 8),
                        Expanded(child: category),
                        gap,
                        _sortMenu(),
                        gap,
                        expand,
                      ],
                    );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: <Widget>[
              Expanded(
                // O X aparece só quando há texto, e limpa a busca.
                child: ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _searchCtl,
                  builder:
                      (BuildContext context, TextEditingValue v, Widget? _) =>
                          TextField(
                            controller: _searchCtl,
                            decoration: InputDecoration(
                              prefixIcon: const Icon(Icons.search),
                              hintText: tr.searchByName,
                              isDense: true,
                              suffixIcon: v.text.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: tr.clearSearch,
                                      icon: const Icon(Icons.close),
                                      onPressed: () =>
                                          setState(() => _setQuery('')),
                                    ),
                            ),
                            onChanged: _onQuery,
                          ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                isSelected: _surprise.active,
                tooltip: _surprise.active ? tr.surpriseOff : tr.surpriseOn,
                icon: const Icon(Icons.auto_awesome_outlined),
                selectedIcon: const Icon(Icons.auto_awesome),
                onPressed: _toggleSurprise,
              ),
              // O guia fica junto dos canais.
              if (live) ...<Widget>[
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: tr.programGuide,
                  icon: const Icon(Icons.view_timeline_outlined),
                  onPressed: _epg == null ? null : _openGuide,
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: tr.carousel,
                  icon: const Icon(Icons.view_carousel_outlined),
                  onPressed: () => unawaited(_openCarousel()),
                ),
              ],
            ],
          ),
        ),
        Expanded(child: body),
        if (_epgStatus != null && live)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Row(
              children: <Widget>[
                if (_epgBusy) ...<Widget>[
                  const SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Text(_epgStatus!, style: t.textTheme.bodySmall),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
