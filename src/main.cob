*> Krasnalowe Szachy 2.0: pętla główna.
*> COBOL tylko dyryguje: stan gry trzyma engine.asm, a rysuje shim.c.
identification division.
program-id. Krasnale.

data division.
working-storage section.
01 window-width     usage binary-long value 1280.
01 window-height    usage binary-long value 800.
01 init-status      usage binary-long value 0.
01 window-closing   usage binary-long value 0.
01 was-click        usage binary-long value 0.
01 clicked-cell     usage binary-long value -1.
01 clicked-button   usage binary-long value 0.
   88 left-button   value 1.
01 board-ptr        usage pointer.
01 fx-ptr           usage pointer.
01 state-ptr        usage pointer.

linkage section.
*> Pamięć z sekcji .bss w engine.asm
01 board-view.
   05 board-cell    usage binary-char unsigned occurs 64 times.
01 game-state.
   05 current-turn  usage binary-long.
   05 selected-cell usage binary-long.
   05 king-hp       usage binary-long occurs 2 times.

procedure division.
main-program.
    call static "asm_init_game"
    call static "asm_get_board_ptr" returning board-ptr
    call static "asm_get_fx_ptr" returning fx-ptr
    call static "asm_get_game_state" returning state-ptr
    set address of board-view to board-ptr
    set address of game-state to state-ptr

    call static "gfx_init" using by value window-width window-height
        returning init-status
    if init-status not = 0
        move 1 to return-code
        stop run
    end-if

    *> 60 klatek na sekundę odmierza gfx_end_frame
    call static "gfx_window_should_close" returning window-closing
    perform until window-closing not = 0
        perform handle-click
        call static "gfx_begin_frame"
        call static "gfx_draw_board" using
            by value board-ptr fx-ptr selected-cell
        call static "gfx_end_frame"
        call static "gfx_window_should_close" returning window-closing
    end-perform

    call static "gfx_close"
    move 0 to return-code
    stop run.

*> Lewy przycisk zaznacza figurę, każde inne kliknięcie odznacza
handle-click.
    call static "gfx_get_click" using
        by reference clicked-cell clicked-button
        returning was-click
    if was-click not = 0
        move -1 to selected-cell
        if left-button and clicked-cell >= 0
            if board-cell(clicked-cell + 1) not = 0
                move clicked-cell to selected-cell
            end-if
        end-if
    end-if.
