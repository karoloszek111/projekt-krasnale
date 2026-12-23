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
01 clicked-cell     usage binary-long value -1.
01 clicked-button   usage binary-long value 0.
   88 left-button   value 1.
    88 clicked       value 1 2.
01 think-frames     usage binary-long value 0.
01 board-ptr        usage pointer.
01 fx-ptr           usage pointer.
01 state-ptr        usage pointer.

linkage section.
*> Pamięć z sekcji .bss w engine.asm
01 game-state.
   05 current-turn  usage binary-long.
   05 selected-cell usage binary-long.
   05 king-hp       usage binary-long occurs 2 times.
   05 winner        usage binary-long.
   05 free-step     usage binary-long.
   05 rally-used    usage binary-long occurs 2 times.
   05 random-seed   usage binary-long.
   05 cpu-mode      usage binary-long.
   05 scene-busy    usage binary-long.

procedure division.
main-program.
    call static "asm_init_game"
    call static "asm_get_board_ptr" returning board-ptr
    call static "asm_get_fx_ptr" returning fx-ptr
    call static "asm_get_game_state" returning state-ptr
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
        perform computer-turn
        call static "gfx_begin_frame"
        call static "gfx_draw_board" using
            by value board-ptr fx-ptr selected-cell
        call static "gfx_end_frame"
        call static "gfx_window_should_close" returning window-closing
    end-perform

    call static "gfx_close"
    move 0 to return-code
    stop run.

*> Od 64 zaczynają się przyciski: nowa partia, tryb gry, tablica zasad
handle-click.
    call static "gfx_get_click" using
        by reference clicked-cell clicked-button
    if clicked
        evaluate true
            when clicked-cell = 64
                call static "asm_reset_game"
            when clicked-cell = 65
                call static "asm_toggle_mode"
            when clicked-cell > 65
                call static "asm_on_button" using by value clicked-cell
            when left-button
                call static "asm_on_left_click" using by value clicked-cell
            when other
                call static "asm_on_right_click" using by value clicked-cell
        end-evaluate
    end-if.

*> Komputer (Niebiescy) czeka na koniec animacji i jeszcze pół sekundy
computer-turn.
    if cpu-mode = 1 and current-turn = 1 and winner = -1 and scene-busy = 0
        add 1 to think-frames
        if think-frames > 30
            call static "asm_ai_move"
            move 0 to think-frames
        end-if
    else
        move 0 to think-frames
    end-if.
