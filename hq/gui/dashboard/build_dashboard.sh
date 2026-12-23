#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

# Card photos are private, so they live in hq-secret at the same relative path. Without
# it the build still works and the cards show their fallback icons.
secret_assets="${HQ_SECRET:-$HOME/.hq-secret}/hq/gui/dashboard/assets"
rm -rf assets
mkdir assets
# Every folder pubspec.yaml declares must exist, or the build fails
grep -oE '^ +- assets/[^ ]*/$' pubspec.yaml | sed 's/^ *- //' | xargs mkdir -p
if [[ -d "$secret_assets" ]]; then
    # Images only: the GIMP sources beside them would otherwise ship in the app
    dest="$PWD/assets"
    (cd "$secret_assets" &&
        find . -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' \) \
            -exec cp --parents {} "$dest/" \;)
else
    echo "warning: $secret_assets not found (sysbs --install-hq-secret); cards will have no photos" >&2
fi

flutter="$(command -v flutter || echo "$HOME/flutter/bin/flutter")"
"$flutter" build web --release

echo "Build complete. Restart dashboard-ui.service to serve the new build."
