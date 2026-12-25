#!/bin/zsh
# Draws one picture from the raw pictures that make.sh left in .build/pictures/shots. Its name says which one, for example:
#   ./scripts/pictures/draw.sh guide-disk-en-dark            writes docs/images/guide-disk-en-dark.webp
#   ./scripts/pictures/draw.sh guide-disk-en-dark <folder>   writes it to another folder of the project
#   ./scripts/pictures/draw.sh --names                       lists all pictures
set -euo pipefail
cd "${0:A:h:h:h}"

cards=(menubar converter archives disk duplicates downloads toolbox fans)
# Where a page of the app ends in its picture for the guide, in its own points: between two lines of text in both languages
typeset -A ends=(menu 804 shortcuts 547 archives 686 converter 764 cleanup 725 disk 600 duplicates 764 uninstall 718 downloads 843 toolbox 806 climate 787)
# The heights of all pictures of the guide
typeset -A heights=(ring 400 fanmenu 449)
for page edge in ${(kv)ends}; do heights[$page]=$(( edge * 86 / 100 + 40 )); done

names=(social-preview download-{en,tr} hero-{en,tr}-{light,dark} card-${^cards}-{en,tr}-{light,dark} guide-${^${(k)heights}}-{en,tr}-{light,dark})
name="${1:?name of a picture, for example guide-disk-en-dark}"
[[ "$name" == --names ]] && { print -l $names; exit; }
(( $names[(Ie)$name] )) || { print -u2 "No picture has the name $name. $0 --names lists all of them."; exit 1; }

target="${2:-docs/images}"
chrome="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
[[ -x "$chrome" ]] || { print -u2 "Google Chrome draws the pictures. Install it, or set CHROME to the path of its program."; exit 1; }
command -v cwebp > /dev/null && command -v dwebp > /dev/null || { print -u2 "cwebp packs the pictures: brew install webp"; exit 1; }

# The page, its size in points, its scale and the size of the finished picture in pixels
part=("${(@s:-:)name}")
case "$name" in
    social-preview) page=hero width=900 height=450 scale=1.4222222 cut=(1280 640) ask="lang=en&theme=light&flat" ;;
    hero-*)         page=hero width=900 height=446 scale=2 cut=(1800 892) ask="lang=$part[2]&theme=$part[3]" ;;
    card-*)         page=card width=416 height=318 scale=3 cut=(1248 954) ask="name=$part[2]&lang=$part[3]&theme=$part[4]" ;;
    guide-*)        page=guide width=1000 height=$heights[$part[2]] scale=2 cut=(2000 $(( height * 2 ))) ask="name=$part[2]&lang=$part[3]&theme=$part[4]&height=$height" ;;
    # As wide as its words
    download-en)    page=button width=400 height=52 scale=3 cut=(709 156) ask="lang=en&theme=light" ;;
    download-tr)    page=button width=400 height=52 scale=3 cut=(575 156) ask="lang=tr&theme=light" ;;
esac

work= browser=
clean() {
    # Chrome does not end by itself when the drawing is interrupted.
    [[ -z "$browser" ]] || { kill -9 $browser; wait $browser; } 2> /dev/null || true
    [[ -z "$work" ]] || rm -rf "$work" 2> /dev/null || { sleep 0.5; rm -rf "$work"; }
}
trap clean EXIT
trap 'exit 130' HUP INT TERM
work="$(mktemp -d "${TMPDIR:-/tmp}/bstoeq-picture.XXXXXX")"
# Signs with a meaning of their own in an address
folder="${${${PWD//\%/%25}//\#/%23}//\?/%3F}/scripts/pictures/pages"
# The window is higher than the page, because Chrome keeps a part of it for itself. The rest is cut off below.
"$chrome" --headless=new --user-data-dir="$work/profile" --no-first-run --no-default-browser-check --disable-background-networking \
    --disable-component-update --disable-sync --disable-extensions --hide-scrollbars --allow-file-access-from-files --default-background-color=00000000 \
    --force-color-profile=srgb --force-device-scale-factor=$scale --window-size=$width,$(( height + 200 )) --virtual-time-budget=4000 --enable-logging=stderr \
    --screenshot="$work/page.png" "file://$folder/$page.html?$ask" > "$work/log" 2>&1 &
browser=$!
wait $browser || true
browser=
# Chrome also takes a picture of a page with an error or without its raw pictures.
if [[ ! -s "$work/page.png" ]] || ! grep -q "The page is complete" "$work/log"; then
    print -u2 "$name was not drawn:"
    grep CONSOLE "$work/log" >&2 || tail -3 "$work/log" >&2
    exit 1
fi

if [[ "$name" == social-preview ]]; then
    # GitHub takes no WebP for the picture of shared links.
    cwebp -quiet -lossless -crop 0 0 $cut "$work/page.png" -o "$work/cut.webp"
    dwebp -quiet "$work/cut.webp" -o "$work/$name.png"
    mv "$work/$name.png" "$target/"
else
    cwebp -quiet -q 92 -alpha_q 100 -m 6 -sharp_yuv -crop 0 0 $cut "$work/page.png" -o "$work/$name.webp"
    mv "$work/$name.webp" "$target/"
fi
