#!/bin/zsh
# Finder opens this in Terminal; export.dart does the rest.
cd -- "${0:A:h}" || exit 1
if ! command -v dart >/dev/null; then
    /usr/bin/osascript -e 'display alert "Dart is required" message "Install the Dart SDK 3.14 or newer and try again."'
    exit 1
fi
exec dart export.dart --dialogs
