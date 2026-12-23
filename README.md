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
| `src/engine.asm` | stan gry: `board`, `tile_fx`, tura, zaznaczenie, HP; tu trafi cała logika |
| `src/main.cob` | pętla 60 FPS i obsługa kliknięcia |
| `src/shim.c` | funkcje `gfx_*`: raylib bez struktur przez wartość, tylko `int` i wskaźniki |
| `tools/prepare_assets.py` | tworzy `assets/*.png` ze sprite'ów, `board_art.py` (plansza, panele) i `materials.py` (filc, drewno) |
| `build.sh` | kompilacja, linkowanie, DLL i assets do `dist/` |

`build.sh` tworzy grafiki tylko wtedy, gdy którejś brakuje. Po podmianie `raw_sprites.png`
uruchom `docker compose run --rm build python3 tools/prepare_assets.py`.

## Figury (kolumny w raw_sprites.png)

1 pion (widły), 2 wieża (górnik), 3 skoczek (konik), 4 goniec (czarodziej), 5 hetman (wiking), 6 król.
Gracz 0 to czerwoni, gracz 1 to niebiescy.

## Dane w pamięci (engine.asm)

- `board[64]`: 0 = puste, inaczej `(gracz << 3) | klasa`; indeks to `wiersz * 8 + kolumna`, wiersz 0 na górze.
- `tile_fx[64]`: 1 = ognisko, 2 = barykada, 3 = magiczny grzyb.
- `asm_get_game_state()` zwraca wskaźnik do czterech `int`: tura, wybrane pole (-1 = brak), HP króla Czerwonych, HP króla Niebieskich.

## Do zrobienia

Zasady gry. Na razie lewy przycisk zaznacza figurę, a prawy ją odznacza.
