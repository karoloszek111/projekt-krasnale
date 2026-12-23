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
| `src/engine.asm` | stan gry i wszystkie zasady; dołącza trzy następne pliki |
| `src/ai.asm` | bot: `asm_ai_move` i ocena planszy |
| `src/render.asm` | scena 3D, kamera, animacje, cząsteczki, HUD i tablica zasad jako gotowe listy do wyświetlenia |
| `src/sound.asm` | synteza dźwięków |
| `src/main.cob` | pętla 60 FPS, kliknięcia, tura komputera |
| `src/shim.c` | funkcje `gfx_*`: okno, mysz, promień z kursora i wyświetlenie list z `render.asm` przez raylib |
| `assets/shaders/` | `model.vs` i `model.fs` (oświetlenie PBR, cienie, lód), `depth.fs` (mapa cieni) |
| `assets/models/` | 17 modeli `.glb` z `tools/generate_3d_models.py` |
| `tools/prepare_assets.py` | tworzy `assets/*.png` ze sprite'ów, `board_art.py` (stół, runy, panele, tablica zasad) i `materials.py` (filc, drewno) |
| `build.sh` | kompilacja, linkowanie, DLL i assets do `dist/` |

Na końcu `build.sh` wypisuje liczbę linii `.asm`, `.cob` i `.c`, a shadery GLSL podaje osobno.

Listy plików z grafiką są tylko w `src/render.asm` (`TEX` i `MODEL`): `build.sh` kopiuje do `dist/` dokładnie to,
co jest na nich. Brakujące PNG tworzy sam, a po podmianie `raw_sprites.png` uruchom
`docker compose run --rm build python3 tools/prepare_assets.py`. Modeli `.glb` obraz Dockera nie robi, do tego potrzebny jest Blender
(`blender --background --python tools/generate_3d_models.py`). Dopisek `-- --texture 512` daje pliki kilka razy mniejsze.

## Sterowanie

| Mysz lub klawisz | Działanie |
|---|---|
| lewy przycisk | zaznacza krasnala i wykonuje ruch |
| prawy przycisk | używa skilla na wskazanym celu |
| przeciągnięcie środkowym lub prawym | obraca kamerę |
| kółko | przybliża i oddala |
| klik środkowym | wraca do widoku początkowego |
| `?` w rogu | tablica zasad; zamyka ją „Graj!” albo Esc |
| Esc | zamyka grę |

Partia zaczyna się od tablicy zasad z wyborem trybu.

## Zasady

Runy na polach: cyjan = ruch, złoto = bicie figury lub barykady, złota runa w cyjanowej ramce = ruch
z umiejętnością klasy. Cel skilla pokazuje zielona butelka, widmowy płot albo róg nad królem; prawy przycisk
w każdym innym miejscu to rezygnacja. Skill zużywa turę.

| Klasa (kolumna w raw_sprites.png) | Ruch i umiejętność |
|---|---|
| 1 Widłowy | 1 w przód, bicie na skos. Szarża w Ciemno: z linii startowej o 2 (oba pola wolne), odpycha figurę stojącą za celem o 1 pole, jeśli jest dokąd. Awans: na ostatnim wierszu (0 dla Czerwonych, 7 dla Niebieskich) od razu staje się Berserkerem z cooldownem 0, także po Zbiórce!; darmowy krok po zbiciu ma dopiero od następnego ruchu |
| 2 Górnik | jak wieża, w każdym kierunku może przeskoczyć jedną przeszkodę i iść lub bić dalej |
| 3 Jeździec na Patyku | jak skoczek; po ruchu na puste pole sąsiedni wrodzy Widłowi tracą następną turę |
| 4 Alchemik | jak goniec |
| 5 Berserker z Wałkiem | jak hetman do 4 pól; po zbiciu darmowy krok o 1 na wolne pole, bez bicia, można zrezygnować |
| 6 Król Piernik | 1 pole w każdą stronę, 2 HP. Pierwsze trafienie zabiera 1 HP i odrzuca atakującego o 1 pole od króla (gdy nie ma dokąd, atakujący zostaje na swoim polu). Drugie kończy grę |

Skille aktywne (prawy przycisk):

| Klasa | Skill |
|---|---|
| Górnik | barykada na sąsiednim pustym polu, potem 3 własne tury przerwy. Stoi, aż ktoś ją zaatakuje; atak niszczy ją zamiast ruchu |
| Alchemik | płomień do 3 pól (skos liczy się jak 1), potem 3 własne tury przerwy. Leci nad figurami, ale nie przez barykadę. Nie można celować w swoich, w grzyb ani w barykadę. Trafiony traci 1 HP; tylko król ma 2 |
| Król | raz na partię Zbiórka!: sąsiedni sojusznicy idą o 1 pole do przodu, jeśli jest wolne |

Płomień trwa 2 tury przeciwnika i blokuje tylko jego figury (nie wejdą, nie przejdą i nie zbiją przez niego);
pierścień ma kolor właściciela. Guziki przy figurze pokazują, ile tur zostało do skilla.
Wejście na magiczny grzyb zeruje cooldown figury, a grzyb przeskakuje na losowe puste pole.

Nie ma szacha ani mata: gra kończy się zbiciem króla. Gracz 0 to Czerwoni, gracz 1 to Niebiescy.

## Tryby gry

Przycisk pod planszą przełącza „2 graczy” i „1 gracz vs CPU”, także w trakcie partii. Komputer gra Niebieskimi.
Bot sprawdza każdy swój ruch i skill, a potem ocenia planszę: wartość figur, premia za bicie, kara za figury,
które przeciwnik może zaraz zbić lub podpalić, i kara za stanie obok wrogiego ognia. Widłowy zyskuje na wartości z każdym wierszem bliżej awansu, a możliwy awans
Widłowego gracza bot traktuje jak stratę figury. Wagi są na początku `src/ai.asm`.

## Scena 3D (render.asm)

Pole ma bok 1, plansza leży na `y = 0`, kolumna rośnie z `x`, wiersz z `z`. Co klatkę `asm_build_scene` układa:

- `asm_items`: modele z gotową macierzą 4x4, kolorem i parametrami shadera (wygięcie czapki, lód, blask),
- `asm_quads`: runy, płomienie, dym i iskry jako cztery rogi w 3D,
- `asm_sprites`: HUD w układzie 1280x800,
- `asm_boxes`: pudełka, w które trafia promień myszy (po trzy na pole: płytka, tułów, czapka),
- `asm_camera`, `asm_light` i `asm_fires`: kamera ze wstrząsami, słońce i światło ognisk.

Zasady nie znają animacji: `engine.asm` dopisuje do kolejki `events` zdarzenia (skok, trafienie, ogień...),
a `render.asm` zamienia je na ruchy i efekty rozłożone w czasie. Tabela `cue_table` łączy każdy efekt z dźwiękiem,
hitstopem (45 ms), wstrząsem kamery i cząsteczkami, a `class_shape` trzyma skalę figur (Jeździec 0,82, reszta 0,92).

## Dane w pamięci (engine.asm)

Tablice po 64 bajty, indeks to `wiersz * 8 + kolumna`, wiersz 0 na górze:

- `board`: 0 = puste, inaczej `(gracz << 3) | klasa`.
- `tile_fx`: 1 = płomień, 2 = barykada, 3 = magiczny grzyb.
- `valid_moves` (lewy przycisk): 0 = niedostępne, 1 = ruch, 2 = bicie, 3 = umiejętność.
- `skill_moves` (prawy przycisk): 1 = cel skilla zaznaczonej figury.
- `stun`, `cooldown`: liczniki figury, maleją na koniec tury jej właściciela.
- `fx_time`: ile tur przeciwnika potrwa efekt; 0 = bezterminowy.
- `fx_owner`: 0 = Czerwoni, 8 = Niebiescy, czyj jest płomień.

`asm_get_game_state()` zwraca wskaźnik do liczb `int`: tura, wybrane pole (-1 = brak), HP Czerwonych,
HP Niebieskich, zwycięzca (-1 = gra trwa), czy trwa darmowy krok Berserkera, użyta Zbiórka! Czerwonych i Niebieskich, stan generatora LCG, tryb gry (1 = CPU),
czy scena jeszcze się rusza (wtedy komputer czeka).
