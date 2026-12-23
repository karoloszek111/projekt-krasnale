#!/usr/bin/env bash
# Buduje ./dist/Krasnale.exe z kompletem bibliotek DLL i folderem assets/.
# Uruchamiany w kontenerze: docker compose run --rm build
set -euo pipefail
cd "$(dirname "$0")"

HOST=x86_64-w64-mingw32
CC=$HOST-gcc
WIN64_PREFIX=${WIN64_PREFIX:-/opt/win64}
RAYLIB_PREFIX=${RAYLIB_PREFIX:-/opt/raylib}
DIST=dist
EXE=$DIST/Krasnale.exe

step() { printf '\n==> %s\n' "$*"; }
die()  { printf 'BŁĄD: %s\n' "$*" >&2; exit 1; }

for tool in nasm "$CC" "$HOST-objdump" cobc python3; do
  command -v "$tool" >/dev/null || die "brak programu $tool (uruchom przez docker compose)"
done

rm -rf build "$DIST"
mkdir -p build "$DIST"

# --- grafiki ---------------------------------------------------------------
ASSETS=(background panel_{red,blue} {birch,moss}_{0..3} select turn shadow
        stun win_{red,blue} rune_step_{0..3} rune_capture rune_skill
        frost pip fire_ring
        fire barricade mushroom heart heart_blue gnome_{0,1}_{1..6})
stale=0
for name in "${ASSETS[@]}"; do
  [[ -f assets/$name.png ]] || stale=1
done
if (( stale )); then
  step "Przygotowanie grafik"
  python3 tools/prepare_assets.py
fi

# --- kompilacja ------------------------------------------------------------
step "NASM: src/engine.asm"
nasm -f win64 -Wall -o build/engine.o src/engine.asm

step "C: src/shim.c"
"$CC" -std=c11 -O2 -Wall -Wextra -I"$RAYLIB_PREFIX/include" -c src/shim.c -o build/shim.o

# Natywny cobc tłumaczy COBOL na C, a kompiluje i linkuje już mingw.
step "COBOL i linkowanie: $EXE"
export COB_CC=$CC
export COB_CFLAGS="-O2 -I$WIN64_PREFIX/include"
export COB_LDFLAGS="-L$WIN64_PREFIX/lib -L$RAYLIB_PREFIX/lib"
export COB_LIBS="-lcob -lraylibdll -luser32"
# Bez konsoli przy dwukliku; DEBUG_CONSOLE=1 zostawia ją z logami.
[[ ${DEBUG_CONSOLE:-0} == 1 ]] || COB_LDFLAGS+=" -mwindows"
# Ostrzeżenie ld o --export-dynamic jest nieszkodliwe (opcja dodawana przez cobc dla Linuksa).
cobc -x -free -o "$EXE" src/main.cob build/engine.o build/shim.o

# --- biblioteki DLL --------------------------------------------------------
# Zależności czytamy z nagłówków PE, rekurencyjnie, zamiast trzymać listę nazw.
step "Biblioteki DLL"
DLL_DIRS=("$WIN64_PREFIX/bin" "$RAYLIB_PREFIX/lib" "$(dirname "$("$CC" -print-libgcc-file-name)")" "/usr/$HOST/lib")

imports() { "$HOST-objdump" -p "$1" | sed -n 's/^[[:space:]]*DLL Name: //p'; }

copy_dlls() {
  local dll dir lower
  for dll in $(imports "$1"); do
    [[ -f $DIST/$dll ]] && continue
    for dir in "${DLL_DIRS[@]}"; do
      if [[ -f $dir/$dll ]]; then
        cp "$dir/$dll" "$DIST/"
        echo "  $dll"
        copy_dlls "$DIST/$dll"
        continue 2
      fi
    done
    # Biblioteki systemowe Windows mają w mingw tylko plik importu.
    lower=${dll,,}
    [[ $lower == api-ms-win-* || -f /usr/$HOST/lib/lib${lower%.dll}.a ]] \
      || die "nie znaleziono biblioteki $dll wymaganej przez $1"
  done
}
copy_dlls "$EXE"

# --- assets ----------------------------------------------------------------
step "Folder assets/"
cp -r assets "$DIST/assets"
for name in "${ASSETS[@]}"; do
  [[ -f $DIST/assets/$name.png ]] || die "brak assets/$name.png"
done

step "Gotowe: $DIST/"
ls -l "$DIST"
