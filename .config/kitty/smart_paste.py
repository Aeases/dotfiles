from kittens.tui.handler import result_handler

TEXT_TARGETS = {'UTF8_STRING', 'STRING', 'TEXT'}


def main(args: list[str]) -> str:
    return ''


@result_handler(no_ui=True)
def handle_result(args: list[str], answer: str, target_window_id: int, boss) -> None:
    w = boss.window_id_map.get(target_window_id)
    if w is None:
        return
    mimes = boss.clipboard.get_available_mime_types_for_paste()
    has_text = any(m.startswith('text/') or m in TEXT_TARGETS for m in mimes)
    has_image = any(m.startswith('image/') for m in mimes)
    if has_image and not has_text:
        w.send_key('ctrl+v')
    else:
        boss.paste_from_clipboard()
