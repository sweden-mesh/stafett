#!/usr/bin/env python3
"""Copy the documentation screenshots out of the widget tests' golden images.

The screens in docs/screenshots/ are the goldens in test/ui/goldens/, rendered by `flutter test`
with invented names and messages. After `flutter test --update-goldens`, run this again from the
repository root. Needs Pillow. The images are saved without alpha, which Google Play also wants.
"""
import pathlib
from PIL import Image

SHOTS = [
    ("1-welcome", "firstrun_welcome"),
    ("2-find-your-radio", "firstrun_scan"),
    ("3-set-for-your-country", "firstrun_preset"),
    ("4-chats", "list_five"),
    ("5-chat", "chat_direct_states"),
    ("6-join-a-group", "group_code"),
    ("7-new-chat", "new_chat"),
    ("8-settings", "myradio_connected"),
]

out = pathlib.Path("docs/screenshots")
out.mkdir(parents=True, exist_ok=True)
for name, golden in SHOTS:
    for theme in ("light", "dark"):
        src = pathlib.Path("test/ui/goldens") / f"{golden}_{theme}.png"
        Image.open(src).convert("RGB").save(out / f"{name}-{theme}.png", optimize=True)
print(f"{len(SHOTS) * 2} screenshots in {out}")
