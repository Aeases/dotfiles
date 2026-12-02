from kitty.fast_data_types import Screen, get_boss, wcswidth
from kitty.tab_bar import DrawData, ExtraData, TabBarData, as_rgb, draw_tab_with_powerline as draw

RED = dict(active_bg=0xAF3029, inactive_bg=0xAF3029, active_fg=0xFFFCF0, inactive_fg=0xFFFCF0)
_full_width: dict[int, int] = {}


def _fits(tab: TabBarData, columns: int, grow: int = 0) -> bool:
    tm = get_boss().os_window_map.get(tab.os_window_id)
    widths = [_full_width.get(t.id, 0) + (grow if t.id == tab.tab_id else 0) for t in tm.tabs] if tm else []
    share = max(1, columns // max(1, len(widths)) - 1)
    return sum(widths) + sum(w > share for w in widths) <= columns


def draw_tab(
    draw_data: DrawData, screen: Screen, tab: TabBarData, before: int, max_tab_length: int,
    index: int, is_last: bool, extra_data: ExtraData,
) -> int:
    rest = (before, max_tab_length, index, is_last, extra_data)
    armed = getattr(get_boss(), 'close_armed', None)
    armed_id = armed[0] if armed else None

    if extra_data.for_layout:
        end = draw(draw_data, screen, tab, *rest)
        if max_tab_length >= max(1, screen.columns - 2):
            _full_width[tab.tab_id] = screen.cursor.x - before
        if tab.tab_id != armed_id:
            return end
        screen.cursor.x = before

    compact = not _fits(tab, screen.columns)
    if compact:
        tab = tab._replace(title=str(index))
    if extra_data.next_tab is not None and extra_data.next_tab.tab_id == armed_id:
        extra_data.next_tab = extra_data.next_tab._replace(**RED)
    if tab.tab_id == armed_id:
        width = wcswidth(tab.title)
        grow = wcswidth('✕ close?') - width
        fits = not compact and (grow <= 0 or _fits(tab, screen.columns, grow))
        tab = tab._replace(title=('✕ close?' if fits else '✕').center(width), **RED)
        screen.cursor.bg, screen.cursor.fg = as_rgb(RED['active_bg']), as_rgb(RED['active_fg'])
    return draw(draw_data, screen, tab, *rest)
