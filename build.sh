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

# --- grafiki, modele i shadery ---------------------------------------------
# Listy plików są w src/render.asm, więc nowa tekstura albo model trafia tam raz.
TEXTURES=($(sed -n 's/^ *TEX //p' src/render.asm | tr -d ','))
MODELS=($(sed -n 's/^ *MODEL //p' src/render.asm | tr -d ','))
SHADERS=($(grep -o 'assets/shaders/[a-z.]*' src/shim.c | sort -u))
stale=0
for name in "${TEXTURES[@]}"; do
  [[ -f assets/$name.png ]] || stale=1
done
if (( stale )); then
  step "Przygotowanie grafik"
  python3 tools/prepare_assets.py
fi
for file in "${SHADERS[@]}"; do
  [[ -f $file ]] || die "brak $file"
done
for name in "${MODELS[@]}"; do
  [[ -f assets/models/$name.glb ]] \
    || die "brak assets/models/$name.glb (tools/generate_3d_models.py robi go w Blenderze)"
done

# --- kompilacja ------------------------------------------------------------
step "NASM: src/engine.asm (z ai.asm, render.asm i sound.asm)"
nasm -f win64 -Wall -i src/ -o build/engine.o src/engine.asm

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
mkdir -p "$DIST/assets/models" "$DIST/assets/shaders"
for name in "${TEXTURES[@]}"; do cp "assets/$name.png" "$DIST/assets/"; done
for name in "${MODELS[@]}"; do cp "assets/models/$name.glb" "$DIST/assets/models/"; done
cp "${SHADERS[@]}" "$DIST/assets/shaders/"
echo "  ${#TEXTURES[@]} tekstur, ${#MODELS[@]} modeli, ${#SHADERS[@]} shadery"

step "Gotowe: $DIST/"
ls -l "$DIST"

# --- udział assemblera -----------------------------------------------------
# "kod" pomija puste linie i linie z samym komentarzem.
step "Linie kodu w src/"
awk '
  FNR == 1 { ext = FILENAME; sub(/.*\./, "", ext); block = 0 }
  { all[ext]++; line = $0; gsub(/^[ \t\r]+/, "", line) }
  ext == "c" && (block || line ~ /^\/\*/) { block = (line !~ /\*\//); next }
  line == "" || (ext == "asm" && line ~ /^;/) || (ext == "cob" && line ~ /^\*>/) { next }
  { code[ext]++ }
  END {
    n = split("asm cob c", order, " ")
    for (i = 1; i <= n; i++) { a += all[order[i]]; c += code[order[i]] }
    printf "  %-6s %8s %8s %8s %8s\n", "", "linie", "udzial", "kod", "udzial"
    for (i = 1; i <= n; i++) { e = order[i]
      printf "  .%-5s %8d %7.1f%% %8d %7.1f%%\n", e, all[e], 100 * all[e] / a, code[e], 100 * code[e] / c }
    printf "  %-6s %8d %8s %8d\n", "razem", a, "", c
  }' src/*.asm src/*.cob src/*.c
echo "  Osobno: shadery GLSL w assets/shaders/ to $(cat "${SHADERS[@]}" | wc -l) linii."
