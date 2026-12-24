# Dashboard

A general dashboard for life

## Setup

To set up the dashboard from scratch on a new machine, run:

```bash
sysbs --install-hq-secret --setup-dashboard
```

This will:
1. Clone hq-secret to `~/.hq-secret` (skip `--install-hq-secret` if it's already there)
2. Build the Flutter web app (`build_dashboard.sh`), copying the card photos in from hq-secret
3. Symlink `dashboard-api.service` and `dashboard-ui.service` from `hq/etc/systemd/` to `/etc/systemd/system/`
4. Run `systemctl daemon-reload`
5. Enable and start both services
6. Print the address to open, e.g. `http://192.168.1.23:10499`

Nothing in it is tied to one machine's IP: both services listen on every interface, and the
UI calls the API on whichever host it was loaded from. So on a different laptop or network
it's just setup, then open `http://<LAN IP>:10499` (`ip -4 route get 1.1.1.1` prints the
LAN IP as `src`). To listen on one address only, set `DASHBOARD_HOST` in the services
(`sudo systemctl edit dashboard-api.service`).

The services assume the same layout as here: user `hamish`, hq at `~/hq`, a Python env at
`~/venvs/current` with `fastapi`, `uvicorn`, `pyyaml` and hq installed, and Flutter on
`PATH` or at `~/flutter`. The API accepts recipe edits from anyone who can reach it, so
only leave it up on a network you trust. If another device can't connect, check the
laptop's firewall allows ports 10498 and 10499.

### Card photos

The cards' photos are private, so they live in hq-secret under the same path
(`~/.hq-secret/hq/gui/dashboard/assets/`, or `$HQ_SECRET/...`). `build_dashboard.sh`
copies the images (not the `.xcf` sources beside them) into `assets/` here (gitignored)
before building. Add a photo by committing it to hq-secret and referencing it as
`assets/<name>` in `lib/main.dart`, then rebuild. A new subfolder also needs its own line
under `assets:` in `pubspec.yaml`; Flutter doesn't recurse into them. Without
hq-secret the build still works and the cards show fallback icons.

## Rebuilding after changes

When you change the Flutter app, rebuild and restart the UI service:

```bash
hq/gui/dashboard/build_dashboard.sh
sudo systemctl restart dashboard-ui.service
```

The API service (`server.py`) does not need a rebuild — restart it directly if you change it:

```bash
sudo systemctl restart dashboard-api.service
```

## Services

| Service | File | Purpose |
|---|---|---|
| `dashboard-api.service` | `lib/server.py` | FastAPI backend (port 10498) |
| `dashboard-ui.service` | `lib/serve_dashboard.py` | Static file server for the built Flutter app (port 10499) |

The UI service serves the pre-built output from `build/web/` using Python's `http.server`. It registers the `application/wasm` MIME type before starting so Flutter's WASM files load correctly in the browser.

## Running manually for debugging

### API
```bash
hq/gui/dashboard/lib/server.py
```

### UI (Flutter dev server, hot reload)
```bash
cd hq/gui/dashboard
flutter run -d chrome --debug
```

Or as a remote web server:
```bash
cd hq/gui/dashboard
flutter run -d web-server --debug --web-hostname 0.0.0.0 --web-port 10499
```

### UI (static server, same as service)
```bash
cd hq/gui/dashboard
flutter build web --release
lib/serve_dashboard.py
```
