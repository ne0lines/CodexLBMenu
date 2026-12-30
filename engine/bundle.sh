#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dest=${1:?missing bundle destination}
[[ "$dest" == "$PWD/build/CodexLBMenu.app/Contents/Resources/Engine" && ! -e "$dest" ]] || exit 1
version=3.13.14
mkdir -p .build
uv python install --install-dir "$PWD/.build/python" --no-bin "$version"
cp -R .build/python/cpython-"$version"-macos-*-none "$dest"
python="$dest/bin/python3.13"
site="$dest/lib/python3.13/site-packages"
rm -rf "$dest"/{include,share,BUILD} "$site"/pip*
find "$dest/bin" ! -type d ! -name python3.13 -delete
uv pip install --python "$python" --target "$site" --link-mode copy \
    --only-binary=:all: --no-deps -r engine/requirements.txt
rm -rf "$site/app/static" "$site/bin"
(cd "$site" && patch -s -p1 -F0 < "$OLDPWD/engine/local.patch")
cp engine/main_account.py "$site/app/modules/"
cp engine/menu_engine.py "$dest/"
find "$dest" -name __pycache__ -type d -prune -exec rm -rf {} +
# Cache imports before signing. Runtime always starts in isolated, read-only bytecode mode.
"$python" -I -m compileall -q -j 4 -s "$dest" -p /Engine "$dest/lib/python3.13"
"$python" -IB -c 'import certifi, app.modules.local_reserve, app.modules.limit_warmup.local_spacing'
