#!/bin/bash
set -euo pipefail
contents=$1
arch=$(uname -m)
case "$arch" in
    arm64) cpu=aarch64; hash=fc033ff8bcac2d58601590d86883d681631f3482132c143672e7fc3179954c47 ;;
    x86_64) cpu=x86_64; hash=5b311f2a30a753001da0a43c004c54e11045fc94784a92cc2eb71c4b432d4ee7 ;;
    *) echo "Unsupported architecture: $arch" >&2; exit 1 ;;
esac
mkdir -p build "$contents/Frameworks"
archive="cpython-3.14.11+20261211-$cpu-apple-darwin-install_only_stripped.tar.gz"
stage=$(mktemp -d build/runtime.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
if [[ ! -f build/$archive ]]; then
    curl --fail --silent --show-error --location --proto '=https' --max-time 180 --retry 2 \
        "https://github.com/astral-sh/python-build-standalone/releases/download/20261211/${archive/+/%2B}" -o "$stage/download"
    echo "$hash  $stage/download" | shasum -a 256 -c -
    mv "$stage/download" "build/$archive"
fi
echo "$hash  build/$archive" | shasum -a 256 -c -
tar -xzf "build/$archive" -C "$stage"
root="$stage/python"
stdlib="$root/lib/python3.14"
cp "$root/lib/libpython3.14.dylib" "$contents/Frameworks/"
cp -R Runtime/Notices "$contents/Resources/"
cp "$stdlib/LICENSE.txt" "$contents/Resources/Python-LICENSE.txt"
# Include only extension modules used by the collectors and their stdlib imports.
for module in _bisect _blake2 _bz2 _heapq _json _lzma _posixsubprocess _queue _random _struct _zstd _sha2 _sha3 _sha1 _md5 fcntl grp math select zlib binascii unicodedata; do
    cp "$stdlib/lib-dynload/$module".cpython-314-darwin.so "$contents/Frameworks/$module.so"
done
/usr/bin/python3 -I -S - "$stdlib" "$contents/Resources/stdlib.zip" <<'PY'
from pathlib import Path
import sys, zipfile
root = Path(sys.argv[1])
with zipfile.ZipFile(sys.argv[2], 'w', zipfile.ZIP_DEFLATED) as archive:
    for source in sorted(root.rglob('*.py')):
        relative = source.relative_to(root)
        if relative.parts[0] not in {'site-packages', 'test', 'idlelib', 'ensurepip', 'tkinter'}:
            archive.write(source, str(relative))
PY
clang -arch "$arch" -mmacosx-version-min=14.0 -framework Foundation \
    -I"$root/include/python3.14" Runtime/MeterHelper.m -L"$contents/Frameworks" \
    -lpython3.14 -Wl,-rpath,@executable_path/../Frameworks -o "$contents/MacOS/MeterHelper"
