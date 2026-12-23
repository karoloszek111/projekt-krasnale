# Krasnalowe Szachy 2.0

NASM x64 (silnik), GnuCOBOL (pętla główna), C (nakładka na raylib). Budowane w Dockerze, działa na Windows x64.

## Budowanie

    docker compose run --rm build

Pierwsze uruchomienie buduje obraz z kompilatorami i trwa kilka minut. Wynik to `dist/`:
skopiuj cały folder na Windows i kliknij dwukrotnie `Krasnale.exe`.
Po zmianie w `Dockerfile` użyj `docker compose build`.
`DEBUG_CONSOLE=1` przy budowaniu zostawia okno konsoli z logami.

## Pliki

| Plik | Rola |
|---|---|
| `src/engine.asm` | stan gry, mysz, rysowanie; tu trafia cała logika |
| `src/main.cob` | pętla: `engine_update`, `engine_draw`, aż do zamknięcia okna |
| `src/shim.c` | raylib bez struktur przez wartość, tylko `int` i wskaźniki |
| `tools/prepare_assets.py` | `raw_sprites.png` na `assets/*.png` |
| `build.sh` | kompilacja, linkowanie, DLL i assets do `dist/` |

`build.sh` tworzy grafiki tylko wtedy, gdy którejś brakuje. Po podmianie `raw_sprites.png`
uruchom `docker compose run --rm build python3 tools/prepare_assets.py`.

## Figury (kolumny w raw_sprites.png)

1 pion (widły), 2 wieża (górnik), 3 skoczek (konik), 4 goniec (czarodziej), 5 hetman (wiking), 6 król.
Gracz 0 to czerwoni, gracz 1 to niebiescy.

## Do zrobienia

`move_is_legal` w `engine.asm` przepuszcza na razie każdy ruch.
