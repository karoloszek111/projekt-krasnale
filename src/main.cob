*> Krasnalowe Szachy 2.0: pętla główna.
*> COBOL tylko dyryguje. Stan gry, wejście i rysowanie są w engine.asm.
identification division.
program-id. Krasnale.

data division.
working-storage section.
01 engine-status   usage binary-long value 0.
01 window-closing  usage binary-long value 0.

procedure division.
main-loop.
    call static "engine_init" returning engine-status
    if engine-status not = 0
        *> engine_init pokazał już okno z opisem błędu
        move engine-status to return-code
        stop run
    end-if

    perform until window-closing not = 0
        call static "engine_update"
        call static "engine_draw"
        call static "shim_should_close" returning window-closing
    end-perform

    call static "engine_shutdown"
    move 0 to return-code
    stop run.
