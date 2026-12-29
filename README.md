# dnsmasq-webmin

FastAPI app with a Vue web UI to manage dnsmasq sub config files (DNS entries and DHCP ranges) in `/etc/dnsmasq.d/`.
The main configuration (`/etc/dnsmasq.conf`) is never touched.

## How it works

- Data store: [TinyDB](https://tinydb.readthedocs.io) (JSON documents, a single file). One document per config file.
- Every change writes the affected file immediately and atomically (temp file + rename) to
  `<conf_dir>/<prefix><kind>-<name>.conf`, e.g. `/etc/dnsmasq.d/webmin-dns-home.conf`.
- The app only changes or deletes files that start with the prefix **and** carry the marker
  `# Managed by dnsmasq-webmin ...` in the first line. Other files are left alone.
- All fields that end up in the config are validated with Pydantic patterns (no commas, slashes or line
  breaks), so nothing can be injected into the config.

dnsmasq has to read the directory (default on Debian/Ubuntu), in `/etc/dnsmasq.conf`:

```
conf-dir=/etc/dnsmasq.d/,*.conf
```

dnsmasq has to be restarted after changes. If it runs as a systemd unit (the default), this can be done in the
web UI or with `POST /api/service/restart`, see [Restarting dnsmasq](#restarting-dnsmasq).

## Installation & start

[uv](https://docs.astral.sh/uv/getting-started/installation/) is required.

```bash
# creates .venv with exactly the versions from uv.lock
uv sync --locked --extra dev

# build the web UI (Node.js 20.19+ or 22.12+)
(cd frontend && npm ci && npm run build)

.venv/bin/python -m app.main
```

- Web UI: http://127.0.0.1:5000/
- API docs: http://127.0.0.1:5000/docs

Without `frontend/dist/` only the API is served.

The Python package versions are locked in `uv.lock`, for development, CI, the Docker image and the Debian packages.
After changing the dependencies in `pyproject.toml`, run `uv lock`. To update all versions, run
`uv lock --upgrade` (it only takes versions that are at least 3 days old).

### Configuration (environment variables or `.env`)

| Variable                          | Default                             |
|-----------------------------------|-------------------------------------|
| `DNSMASQ_WEBMIN_CONF_DIR`         | `/etc/dnsmasq.d`                    |
| `DNSMASQ_WEBMIN_DB_PATH`          | `/tmp/dnsmasq-webmin/db.json`       |
| `DNSMASQ_WEBMIN_FILE_PREFIX`      | `webmin-`                           |
| `DNSMASQ_WEBMIN_WRITE_ON_CHANGE`  | `true`                              |
| `APP_DEBUG`                       | `false` (auto-reload, only with `python -m app.main`) |
| `APP_HOST`                        | `0.0.0.0` (only with `python -m app.main`) |
| `APP_PORT`                        | `5000` (only with `python -m app.main`) |
| `DNSMASQ_WEBMIN_FRONTEND_DIR`     | `frontend/dist` in the project      |
| `DNSMASQ_WEBMIN_SYSTEMD_UNIT`     | `dnsmasq.service` (empty = restart disabled) |

For local testing without root:

```bash
DNSMASQ_WEBMIN_CONF_DIR=./data/dnsmasq.d DNSMASQ_WEBMIN_DB_PATH=./data/db.json APP_DEBUG=true .venv/bin/python -m app.main
```

## Web UI

Vue 3 + [Vuetify](https://vuetifyjs.com), built with Vite. Same look as cloudinit-nocloud-configurator: dark theme
by default, mint/salmon accents, fixed sidebar, Inter font (bundled locally), Lucide icons.
Source code in `frontend/src/`:

| File | Content |
|---|---|
| `App.vue` | Layout with the sidebar; the app version at the bottom comes from `frontend/package.json` |
| `views/ConfigFilesView.vue` | Config files and their entries (for DNS and DHCP) |
| `views/RenderView.vue` | Rendered configs, "Sync to disk" |
| `components/*Dialog.vue` | Forms (create/edit/delete) |
| `kinds.js` | Table columns and texts per kind (dns/dhcp) |
| `rules.js` | Client-side validation (the backend stays authoritative) |
| `plugins/vuetify.js` | Color palette (light/dark) and component defaults |
| `styles/app.css` | Global styles (font, page layout, tables) |
| `theme.js` | Theme switch, stored in the browser |
| `api.js` | Fetch wrapper for `/api` |

Development with hot reload: start the backend on port 5000, then

```bash
cd frontend && npm run dev   # http://localhost:5173, /api is forwarded to :5000
```

Different backend: `API_URL=http://127.0.0.1:8080 npm run dev`.

## Endpoints

All API paths are below `/api`. `{kind}` is `dns` or `dhcp`.

| Method  | Path                                   | Description                                 |
|---------|----------------------------------------|---------------------------------------------|
| GET/POST| `/{kind}-files`                        | List / create config files                  |
| GET/PATCH/DELETE | `/{kind}-files/{name}`        | Read / change description, rename / delete  |
| GET     | `/{kind}-files/{name}/render`          | Single file as `text/plain`                 |
| GET/POST| `/{kind}-files/{name}/entries`         | List / add entries                          |
| GET/PUT/DELETE | `/{kind}-files/{name}/entries/{id}` | Read / replace / delete an entry        |
| GET     | `/render[?kind=dns]`                   | All files rendered (JSON)                   |
| GET     | `/render/text[?kind=dns]`              | All files rendered as one text              |
| POST    | `/sync`                                | Rewrite all files, remove orphaned ones     |
| GET     | `/service`                             | systemd status of dnsmasq                   |
| POST    | `/service/restart`                     | `dnsmasq --test`, then `systemctl restart`  |

## Restarting dnsmasq

The restart is only offered if all conditions are met:

1. the system runs systemd (`/run/systemd/system` exists),
2. the unit (`DNSMASQ_WEBMIN_SYSTEMD_UNIT`, default `dnsmasq.service`) is loaded in systemd.

Otherwise `GET /api/service` returns `"available": false` with a reason, and the web UI hides the status and the
restart button.

Before every restart, `dnsmasq --test` checks the complete system configuration. If the test fails, dnsmasq is **not**
restarted (HTTP 422 with the output of dnsmasq), so a broken config does not take down DNS/DHCP.

`systemctl restart` needs root privileges (or a matching polkit rule). Without them, the API returns HTTP 502 with the
message from systemctl; it never asks for a password interactively (`--no-ask-password`).

## Examples

```bash
API=http://127.0.0.1:5000/api

curl -X POST $API/dns-files -H 'content-type: application/json' \
  -d '{"name": "home", "description": "Home network"}'

# A/AAAA + PTR:  host-record=nas.home.lan,nas,192.168.1.10
curl -X POST $API/dns-files/home/entries -H 'content-type: application/json' \
  -d '{"type": "host-record", "names": ["nas.home.lan", "nas"], "ipv4": "192.168.1.10"}'

# Domain including subdomains:  address=/ads.example/0.0.0.0
curl -X POST $API/dns-files/home/entries -H 'content-type: application/json' \
  -d '{"type": "address", "domains": ["ads.example"], "ip": "0.0.0.0"}'

# cname=files.home.lan,nas.home.lan
curl -X POST $API/dns-files/home/entries -H 'content-type: application/json' \
  -d '{"type": "cname", "aliases": ["files.home.lan"], "target": "nas.home.lan"}'

curl -X POST $API/dhcp-files -H 'content-type: application/json' -d '{"name": "lan"}'

# dhcp-range=set:lan,192.168.1.100,192.168.1.200,255.255.255.0,12h
curl -X POST $API/dhcp-files/lan/entries -H 'content-type: application/json' \
  -d '{"start": "192.168.1.100", "end": "192.168.1.200", "netmask": "255.255.255.0", "lease_time": "12h", "set_tag": "lan"}'

curl $API/dns-files/home/render
curl $API/render/text
```

## Debian package (systemd service)

The build needs uv, npm and `dpkg-deb`.

```bash
PY=3.13 packaging/deb/build-deb.sh   # Debian 13 trixie  → dist/dnsmasq-webmin_0.2.0-1+py313_amd64.deb
PY=3.12 packaging/deb/build-deb.sh   # Ubuntu 24.04      → dist/dnsmasq-webmin_0.2.0-1+py312_amd64.deb

sudo apt install ./dist/dnsmasq-webmin_0.2.0-1+py313_amd64.deb
```

- The app is installed in `/opt/dnsmasq-webmin` with its Python dependencies bundled in `/opt/dnsmasq-webmin/lib`,
  and runs with the system `python3`. The native modules are tied to the Python version, so there is a separate
  package per target distribution (`PY`, amd64 only). Debian 12 (Python 3.11) is not supported.
- The service `dnsmasq-webmin.service` is enabled and started during installation.
- Configuration: `/etc/dnsmasq-webmin/dnsmasq-webmin.env` (conffile, kept on updates),
  then `sudo systemctl restart dnsmasq-webmin`.
- Database: `/var/lib/dnsmasq-webmin/db.json`.
- The service runs as root (write access to `/etc/dnsmasq.d`, restart of dnsmasq), but is hardened with systemd:
  read-only file system except `/etc/dnsmasq.d` and the state dir, no home, private `/tmp` and `/dev`,
  `NoNewPrivileges`, `MemoryDenyWriteExecute` and more.
- `apt purge` deletes the database and the configuration; the generated files in `/etc/dnsmasq.d` are kept on purpose.

## Docker

Multi-stage build based on Alpine: Node builds the SPA, uv installs the dependencies from `uv.lock` (prebuilt wheels
only, no compiler), the runtime image contains only Python, the venv, the app and `dist/`. Runs as user `app` (uid 10001).

```bash
docker build -t dnsmasq-webmin .

docker run -d --name dnsmasq-webmin \
  -p 5000:5000 \
  -v /etc/dnsmasq.d:/etc/dnsmasq.d \
  -v dnsmasq-webmin-data:/data \
  dnsmasq-webmin
```

- `/etc/dnsmasq.d`: conf dir of the host. The container user (uid 10001) needs write access, e.g.
  `sudo setfacl -m u:10001:rwx /etc/dnsmasq.d`, or start the container with `--user 0`.
- `/data`: TinyDB (`/data/db.json`). As a named volume it persists across container updates.
- There is no systemd in the container, so the dnsmasq restart is not available there (the button is hidden).
  Restart dnsmasq on the host yourself afterwards: `sudo systemctl restart dnsmasq`.

## CI (GitHub Actions)

Both workflows only run on a push to `main` and run `pytest` first.

| Workflow | Result |
|---|---|
| `.github/workflows/docker.yml` | `ghcr.io/<owner>/dnsmasq-webmin:latest` and `:sha-<commit>` |
| `.github/workflows/deb.yml` | GitHub release `v<version>-<run>` with the `.deb` files for Python 3.12 and 3.13 |

The Debian revision is the workflow run number, so every new version is an upgrade of the previous one.

## Tests

```bash
uv run --locked --extra dev pytest
```

## Secret scan before a push

```bash
scripts/secret-scan.sh
```

Checks the complete git history and the working tree (tracked and new files, without anything in `.gitignore`) with
[gitleaks](https://github.com/gitleaks/gitleaks). Uses an installed `gitleaks`, otherwise the Docker image. The scan
is local only on purpose and not part of the GitHub Actions.

Exit codes: `0` clean, `1` secrets found, `2` scan could not run. False positives go into `.gitleaksignore`.

## License

[Apache License 2.0](LICENSE)
