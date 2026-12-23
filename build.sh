#!/bin/bash
# Baut dist/CoFinder.app. Mit --run wird die App danach gestartet.
set -euo pipefail
cd "$(dirname "$0")"

if ! xcrun --find swift >/dev/null 2>&1; then
    echo "Swift fehlt. Bitte zuerst ausführen: xcode-select --install" >&2
    exit 1
fi

swift build -c release --product CoFinder
bin="$(swift build -c release --show-bin-path)/CoFinder"
app="dist/CoFinder.app"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/CoFinder"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp -R Resources/Highlight "$app/Contents/Resources/Highlight"
codesign --force --sign - "$app"
echo "Fertig: $PWD/$app"

if [ "${1:-}" = "--run" ]; then
    # "open" holt eine laufende App nur nach vorn. Deshalb die alte Fassung vorher regulär beenden,
    # damit CoFinder bei laufenden Kopiervorgängen noch nachfragen kann.
    if pgrep -x CoFinder >/dev/null; then
        echo "Beende die laufende Fassung ..."
        osascript -e 'tell application id "local.cofinder.app" to quit' >/dev/null 2>&1 || true
        for _ in $(seq 1 20); do
            pgrep -x CoFinder >/dev/null || break
            sleep 0.5
        done
        if pgrep -x CoFinder >/dev/null; then
            echo "CoFinder läuft noch. Bitte mit Cmd+Q beenden und dann starten: open \"$PWD/$app\"" >&2
            exit 1
        fi
    fi
    open "$app"
fi
