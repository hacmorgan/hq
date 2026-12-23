#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

# Card photos are private, so they live in hq-secret at the same relative path. Without
# it the build still works and the cards show their fallback icons.
secret_assets="${HQ_SECRET:-$HOME/.hq-secret}/hq/gui/dashboard/assets"
rm -rf assets
mkdir assets
if [[ -d "$secret_assets" ]]; then
    cp -r "$secret_assets"/. assets/
else
    echo "warning: $secret_assets not found (sysbs --install-hq-secret); cards will have no photos" >&2
fi

flutter="$(command -v flutter || echo "$HOME/flutter/bin/flutter")"
"$flutter" build web --release

echo "Build complete. Restart dashboard-ui.service to serve the new build."
