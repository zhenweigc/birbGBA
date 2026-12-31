#!/bin/sh
set -eu

workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT;

emibios_url="https://github.com/coolbho3k/emibios/releases/download/0.2.2"
curl -q -fsSL -o "$workdir/bios.bin" "$emibios_url/gba_bios.bin"

gba_tests_rev="a7113b67e63f83a9b321696ddd7042ccfad6c881"
gba_tests_url="https://codeload.github.com/jsmolka/gba-tests/tar.gz/$gba_tests_rev"

curl -q -fsSL -o "$workdir/roms.tar.gz" "$gba_tests_url"

(
    cd "$workdir"
    sha256sum --strict -c -
) < tests/roms.sha256

tar -xzf "$workdir/roms.tar.gz" \
    -C "$workdir" \
    --strip-components=2 \
    --wildcards '*.gba'

mkdir results

for rom in "$workdir"/*.gba; do
    filename=${rom##*/}
    name=${filename%.gba}

    case "$name" in
        flash64|flash128)
            frame=650
            ;;
        *)
            frame=400
            ;;
    esac

    printf 'Running %s with frame target %s...\n' "$filename" "$frame" >&2
    timeout 60s ./runner "$workdir/bios.bin" "$rom" --frame "$frame" --bmp > "results/$name.bmp"
done

sha256sum --strict -c tests/expected.sha256 || {
    echo "Frame regression detected!" >&2
    exit 1
}

rm -f results/*.bmp
rmdir results
