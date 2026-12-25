#!/bin/zsh
# Draws all pictures of the README and the guide again and puts those that look different now into docs/images.
#   ./scripts/pictures/make.sh           draws the pages of the app with made-up data, then the pictures made from them
#   ./scripts/pictures/make.sh --pages   only the second step, after a change in scripts/pictures/pages
set -euo pipefail
cd "${0:A:h:h:h}"

if [[ $# -gt 1 || ( $# -eq 1 && "$1" != --pages ) ]]; then
    print -u2 "Usage: $0 [--pages]"
    exit 64
fi
drawn=.build/pictures/drawn
rm -rf .build/pictures/drawn
mkdir -p $drawn
# Needs nothing from the app, so that a missing tool shows up at once.
scripts/pictures/draw.sh download-en $drawn

if [[ $# -eq 0 ]]; then
    xcrun --find xctest > /dev/null 2>&1 || { print -u2 "The pages of the app are drawn by a test. That needs a full Xcode installation."; exit 1; }
    # The app is changed for the pictures, therefore only in a copy. Git ignores the build folder.
    mkdir -p .build/pictures/project
    rsync -a --delete Sources Tests Resources Package.swift .build/pictures/project/
    /usr/bin/python3 scripts/pictures/prepare.py
    rm -rf .build/pictures/new
    mkdir .build/pictures/new
    swift scripts/icon.swift .build/pictures
    cp .build/pictures/AppIcon.iconset/icon_512x512@2x.png .build/pictures/new/icon.png
    # The made-up files reserve many gigabytes for a moment. Their folder goes away after an interruption, too.
    stage="$(mktemp -d "${TMPDIR:-/tmp}/bstoeq-stage.XXXXXX")"
    clean() {
        # macOS remembers every app that it has seen, also a made-up one.
        local apps=("$stage"/*/Applications/*.app(N))
        (( ! $#apps )) || /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u $apps > /dev/null 2>&1 || true
        rm -rf "$stage"
    }
    trap clean EXIT
    # The tests end a moment after `swift test`.
    trap 'sleep 1; exit 130' HUP INT TERM
    BSTOEQ_STAGE="$stage" BSTOEQ_PICTURES="$PWD/.build/pictures/new" swift test --package-path .build/pictures/project --disable-swift-testing --parallel --filter 'BStoeqTests\.Stage'
    # Only a complete set takes the place of the last one.
    rm -rf .build/pictures/shots
    mv .build/pictures/new .build/pictures/shots
elif [[ ! -d .build/pictures/shots ]]; then
    print -u2 "The pages of the app are not drawn yet. Start $0 without --pages first."
    exit 1
fi

scripts/pictures/draw.sh --names | xargs -P $(( $(sysctl -n hw.ncpu) / 2 )) -I % scripts/pictures/draw.sh % $drawn
swift -O scripts/pictures/compare.swift $drawn docs/images
