from kittens.tui.handler import result_handler
from kitty.boss import Boss
from kitty.fast_data_types import add_timer

ARM_SECONDS = 2.0


def main(args: list[str]) -> str:
    return ''


def _set_armed(boss: Boss, armed: tuple[int] | None) -> None:
    boss.close_armed = armed
    for tm in boss.all_tab_managers:
        tm.mark_tab_bar_dirty()


@result_handler(no_ui=True)
def handle_result(args: list[str], answer: str, target_window_id: int, boss: Boss) -> None:
    tab = boss.active_tab
    if tab is None:
        return

    armed = getattr(boss, 'close_armed', None)
    if armed and armed[0] == tab.id:
        _set_armed(boss, None)
        boss.close_tab_no_confirm(tab)
        return

    armed = (tab.id,)
    _set_armed(boss, armed)

    def disarm(timer_id: int) -> None:
        if boss.close_armed is armed:
            _set_armed(boss, None)

    add_timer(disarm, ARM_SECONDS, False)
