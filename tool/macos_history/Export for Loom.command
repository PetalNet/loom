#!/bin/zsh
set -u
cd -- "${0:A:h}" || exit 1
export PYTHONDONTWRITEBYTECODE=1
if ! command -v python3 >/dev/null; then
    /usr/bin/osascript -e 'display alert "Python 3 is required" message "Install Python 3.9 or newer and try again."'
    exit 1
fi
python3 - <<'PY'
import subprocess
import sys
from pathlib import Path


def dialog(script, *values):
    result = subprocess.run(["/usr/bin/osascript", "-", *values], input=script,
                            text=True, capture_output=True)
    if result.returncode:
        sys.exit(1)
    return result.stdout.removesuffix("\n")


def alert(title, detail):
    dialog("""on run argv
        display alert (item 1 of argv) message (item 2 of argv)
    end run""", title, detail)


if sys.version_info < (3, 9):
    alert("Python update needed", "Install Python 3.9 or newer and try again.")
    sys.exit(1)
import export
choice = dialog("""
    display dialog "This reads iMessage text and attachment indicators on this Mac. The new file is unencrypted. Choose a private folder outside iCloud Drive and other sync services." with title "Export for Loom" buttons {"Cancel", "Choose database…", "Use Messages"} default button "Use Messages" cancel button "Cancel"
    return button returned of result
""")
if choice == "Use Messages":
    source = Path.home() / "Library/Messages/chat.db"
else:
    source = Path(dialog('return POSIX path of (choose file with prompt "Select a Messages chat.db")'))
since = 0
before = export.MAX_MS + 1
while True:
    destination = Path(dialog('return POSIX path of (choose file name with prompt "Choose a new local file. Existing files will never be replaced." default name "Loom-history.json" default location (path to downloads folder))'))
    try:
        chats, messages, skipped, unsupported = export.export(source, destination, since, before)
    except FileExistsError:
        alert("Choose a different name", "This file already exists.")
        continue
    except export.ExportError as error:
        if not str(error).startswith("Import too large"):
            alert("No export created", str(error))
            sys.exit(1)
        try:
            since = export.midnight(dialog('return text returned of (display dialog "This history exceeds Loom’s limit. Start date in UTC (YYYY-MM-DD)" default answer "")'))
            before = export.midnight(dialog('return text returned of (display dialog "End date in UTC, not included (YYYY-MM-DD)" default answer "")'))
        except ValueError:
            alert("Invalid date", "Enter dates as YYYY-MM-DD.")
            sys.exit(1)
        continue
    except (OSError, export.sqlite3.Error, UnicodeError):
        alert("Could not create the export", "Check the database and destination. For live Messages, macOS may require Full Disk Access for Terminal. See the included guide.")
        sys.exit(1)
    alert("Export saved", f"{messages} messages in {chats} chats. {skipped} skipped rows. {unsupported} unsupported bodies.\n\nTransfer the file locally to your phone, import it in Loom’s iMessage settings and delete both plaintext copies after checking your chats.")
    break
PY
