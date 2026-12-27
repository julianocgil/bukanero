#!/usr/bin/env bash
# Gera build/deb/bukanero_<versão>_amd64.deb a partir do build release.
# Instala em /opt/bukanero, com atalho no menu e o comando `bukanero`.
# O pacote leva só o app: nenhuma lista, perfil ou dado do usuário.
set -euo pipefail

cd "$(dirname "$0")/../.."
APP_ID=io.github.julianocgil.Bukanero
VERSION=$(sed -n 's/^version: *\([0-9.]*\).*/\1/p' pubspec.yaml)
ARCH=amd64
OUT=$PWD/build/deb
REF=${REF:-HEAD}
ROOT="$OUT/bukanero_${VERSION}_${ARCH}"

# Compila uma cópia do que está commitado, numa pasta neutra: o Flutter grava o
# caminho do projeto no app, e assim a pasta pessoal não vai junto. Também sai
# sempre do zero (reaproveitando, os ícones novos podem sair em branco).
SRC=$(mktemp -d /tmp/bukanero-build.XXXXXX)
trap 'rm -rf "$SRC"' EXIT
git archive "$REF" | tar x -C "$SRC"
(cd "$SRC" && flutter pub get && flutter build linux --release)
BUNDLE=$SRC/build/linux/x64/release/bundle

rm -rf "$ROOT"
mkdir -p "$ROOT/DEBIAN" "$ROOT/opt/bukanero" "$ROOT/usr/bin" \
  "$ROOT/usr/share/applications"
cp -r "$BUNDLE"/. "$ROOT/opt/bukanero/"
ln -s /opt/bukanero/bukanero "$ROOT/usr/bin/bukanero"
cp "linux/packaging/$APP_ID.desktop" "$ROOT/usr/share/applications/"
# A moeda em cada tamanho padrão (icons/<tamanho>.png; o 1024 é a original).
for s in 16 24 32 48 64 128 256 512; do
  mkdir -p "$ROOT/usr/share/icons/hicolor/${s}x${s}/apps"
  cp "linux/packaging/icons/$s.png" "$ROOT/usr/share/icons/hicolor/${s}x${s}/apps/$APP_ID.png"
done

# Confere antes de empacotar: nada da pasta pessoal, e as bibliotecas só são
# procuradas dentro do próprio app.
if grep -rlaF "$HOME" "$ROOT"; then
  echo "ERRO: a pasta pessoal aparece nos arquivos acima." >&2
  exit 1
fi
for f in "$ROOT"/opt/bukanero/bukanero "$ROOT"/opt/bukanero/lib/*.so; do
  if readelf -d "$f" | grep -E 'R(UN)?PATH' | grep -vE '\[\$ORIGIN(/lib)?\]'; then
    echo "ERRO: $f procura bibliotecas fora do app." >&2
    exit 1
  fi
done

SIZE=$(du -sk "$ROOT" | cut -f1)
cat > "$ROOT/DEBIAN/control" <<EOF
Package: bukanero
Version: $VERSION
Architecture: $ARCH
Maintainer: Juliano <julianocgil@users.noreply.github.com>
Installed-Size: $SIZE
Depends: libc6 (>= 2.34), libstdc++6, libgcc-s1, libglib2.0-0t64 | libglib2.0-0, libgtk-3-0t64 | libgtk-3-0, libepoxy0, libegl1, libgles2, libmpv2
Recommends: mesa-va-drivers, i965-va-driver | intel-media-va-driver
Section: video
Priority: optional
Description: Player IPTV pessoal para Linux
 Assista aos canais ao vivo, filmes e séries da sua lista IPTV,
 com guia de programação. Sem telemetria e sem serviços externos.
EOF

# Atualiza o menu e os ícones depois de instalar ou remover.
for s in postinst postrm; do
  cat > "$ROOT/DEBIAN/$s" <<'EOF'
#!/bin/sh
set -e
command -v update-desktop-database >/dev/null && update-desktop-database -q /usr/share/applications || true
command -v gtk-update-icon-cache >/dev/null && gtk-update-icon-cache -q -t /usr/share/icons/hicolor || true
EOF
  chmod 755 "$ROOT/DEBIAN/$s"
done

dpkg-deb --root-owner-group --build "$ROOT" "$OUT/bukanero_${VERSION}_${ARCH}.deb"
rm -rf "$ROOT"
echo "Pacote: $OUT/bukanero_${VERSION}_${ARCH}.deb"
