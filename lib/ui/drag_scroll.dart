import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Faixa horizontal que rola arrastando com o mouse e com a roda (para cima
/// e para baixo), além da barra de rolagem.
class DragScroll extends StatefulWidget {
  const DragScroll({required this.builder, super.key});

  /// Monta a lista horizontal com o controle de rolagem recebido.
  final Widget Function(ScrollController controller) builder;

  @override
  State<DragScroll> createState() => _DragScrollState();
}

class _DragScrollState extends State<DragScroll> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _wheel(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || !_scroll.hasClients) return;
    final double delta = e.scrollDelta.dy != 0
        ? e.scrollDelta.dy
        : e.scrollDelta.dx;
    if (delta == 0) return;
    final ScrollPosition pos = _scroll.position;
    // Pede o evento só para si: a página atrás não rola junto.
    GestureBinding.instance.pointerSignalResolver.register(e, (_) {
      pos.jumpTo((pos.pixels + delta).clamp(0, pos.maxScrollExtent));
    });
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerSignal: _wheel,
    child: ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(
        dragDevices: <PointerDeviceKind>{
          PointerDeviceKind.mouse,
          PointerDeviceKind.touch,
          PointerDeviceKind.trackpad,
          PointerDeviceKind.stylus,
        },
      ),
      child: Scrollbar(controller: _scroll, child: widget.builder(_scroll)),
    ),
  );
}
