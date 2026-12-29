# Self-hosted LiveSync

Every device, including the server, is a LiveSync client of the same CouchDB database. CouchDB only stores end-to-end encrypted data with obfuscated paths.

## 1. First device (PC)

1. Create an **empty vault** and install *Self-hosted LiveSync*.
2. CouchDB settings: URI `https://couch.example.com`, user/password `COUCHDB_SYNC_USER`/`COUCHDB_SYNC_PASSWORD`, database `COUCHDB_DATABASE`, *Custom headers* `CF-Access-Client-Id: …` and `CF-Access-Client-Secret: …` (one per line).
3. Enable **End-to-End Encryption** (long passphrase) and **Path Obfuscation**.
4. Sync, then *Copy setup URI* (protected by a passphrase) for the other devices.

Plugin/settings sync (Customization Sync / Hidden File Sync): only once note sync is stable, excluding desktop-only plugins on iOS.

## 2. Headless client (server)

The official `ghcr.io/vrtmrz/livesync-cli` image keeps its state in the `livesync-state` volume (`/data`) and keeps the `vault` volume (`/vault`) in sync (`daemon`).

```bash
docker compose stop livesync
docker compose run --rm livesync init-settings /data/.livesync/settings.json
printf '%s\n' "$SETUP_URI_PASSPHRASE" | docker compose run --rm -T livesync setup "$SETUP_URI"
# Direct access on the Docker network, without the tunnel or Access:
docker compose run --rm --entrypoint node livesync -e '
const f="/data/.livesync/settings.json", fs=require("fs"), s=JSON.parse(fs.readFileSync(f));
s.couchDB_URI="http://couchdb:5984"; s.couchDB_CustomHeaders=""; fs.writeFileSync(f, JSON.stringify(s,null,2));'
docker compose run --rm livesync --vault /vault fetch --force
scripts/install-vault-template.sh
docker compose up -d livesync
```

Check `settings.json`: `encrypt: true`, `usePathObfuscation: true`, passphrase present (required by the server to write plain files into `vault/`; accepted risk). `.livesync/ignore` excludes `.git/`.

### Variant: the server initialises the database

When the reference vault is the server's (fresh vault from `scripts/install-vault-template.sh`), the server creates the database with `rebuild`. **`rebuild` deletes and recreates the database, so it needs the CouchDB admin account** (the LiveSync user is only admin of its database). Run `couchdb-init` afterwards to give the LiveSync user its rights on the recreated database, then switch the settings back to the LiveSync user (see the French version for the exact commands). Devices then connect with the same passphrase and path obfuscation and choose to **fetch from the server**. If a `rebuild` is interrupted, the client refuses to start (`Reconstruction recovery is required`): run the same `rebuild --force` again.

## 3. Other devices

Empty vault + plugin + *Use setup URI*. On iOS, check that Access headers are sent (phase 1).

## 4. Fallback: Obsidian in a container

```bash
docker compose stop livesync
docker compose --profile fallback up -d obsidian-fallback
```

Web UI on `http://<host>:3000` (LAN only): open `/vault` as a vault and configure LiveSync with the Setup URI.

## 5. Caveats

- Deletions replicate everywhere: git and Restic are the safety nets.
- Watch CouchDB and vault sizes (attachments).
- After a CouchDB restore, every device must be re-initialised from the server: use the [clean method](#7-re-initialise-a-device-clean-method).

## 6. Plugins, themes and settings (Hidden File Sync)

Hidden File Sync automatically syncs `.obsidian` (plugins, themes, CSS snippets, settings). Enable it only once note sync is stable everywhere, never together with *Customisation Sync* on the same files. The server's headless client disables it: these files stay in CouchDB (encrypted, in the hourly dump), not in the server vault. Syncing plugins distributes code to every device; E2EE prevents injection without the passphrase.

Same patterns on every device (*Selector → Hidden Files*): target `^\.obsidian(?:$|/)`, ignore *Add default patterns → Cross-platform* (excludes `workspace*.json`, `.git`, `node_modules` and LiveSync's own settings), no overwrite pattern. Back up `.obsidian` first; on the reference device *Enable Hidden File Sync* → **Overwrite**; on every other device, one at a time, **Fetch**, restart and check. A Rebuild or Fetch disables the feature again. Details in the French version.

## 7. Re-initialise a device (clean method)

A LiveSync Fetch **keeps local files that no longer exist on the server**: notes moved elsewhere meanwhile come back as duplicates. LiveSync recommends fetching into an empty vault, which `scripts/reinit-appareil.sh` (Linux, macOS, WSL) and `scripts/reinit-appareil.ps1` (Windows) automate:

1. Close Obsidian.
2. `reinit-appareil.sh prepare <vault>`: moves the vault aside (`<vault>.avant-reinit-<date>`), recreates it with `.obsidian` only and drops `flag_fetch.md` (LiveSync rebuilds from the server before touching any file).
3. Open Obsidian, choose **Overwrite all with remote files**.
4. Re-enable *Synchronization Method: LiveSync* (Fetch disables it), and Hidden File Sync (**Fetch**) if used.
5. `reinit-appareil.sh compare <vault>`: classifies every file of the old vault (identical, stale copy moved elsewhere, different, only in the old vault) so that nothing unique is lost.

## 8. Versions and devices

Keep the same LiveSync version everywhere, including the server (`LIVESYNC_CLI_TAG` pinned and updated together with the devices). Give each device a unique *Device name*. `scripts/livesync-appareils.sh` lists the devices known to the database (name, platform, version, last session start, accepted configuration); old entries are harmless and can be removed with *Forget device record*.

