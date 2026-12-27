# ONT+ home sync server

A tiny server for your home network that keeps one copy of your ONT+ diary.
Every phone with ONT+ syncs with it when the app opens on that network, and a
few seconds after something is changed, so all of them always show the same diary. It works like an account
with a sync server, but without the account and without the internet.

- **One file, no dependencies.** Python 3.8 or newer, standard library only.
- **Your diary stays private.** Phones encrypt everything with a key made
  from your sync passphrase (AES-256-GCM) before sending. The server stores
  only that ciphertext and can neither read nor change it unnoticed.
  It checks that a phone knows the passphrase without ever learning the key.
- **Merging happens on the phones.** It uses the same three-way merge as
  *Sync with another phone*: additions, edits and deletions from every phone
  are carried over, and nothing is lost when two phones change things
  between syncs.
- **History.** The last 10 versions are kept in `history/`.
- **Last uploads.** The server notes when each of the last 5 uploads came and
  from which phone; ONT+ lists them in **Settings → Home server sync**.
- **Photos travel once.** Each photo is encrypted on its own and stored in
  `photos/` under a name the phones derive from it with their key, so the
  server can't tell what it shows. A sync sends only the diary and a list of
  the photos it uses, so it stays small however many photos you take. Photos
  that no kept version lists are deleted an hour later. A phone on ONT+
  2.8.7 or older still puts its photos inside the diary; update every phone.

## Install (Linux with systemd)

```sh
sudo useradd --system --home /var/lib/ont-plus-sync --shell /usr/sbin/nologin ont-plus-sync
sudo install -d -o ont-plus-sync -g ont-plus-sync -m 700 /var/lib/ont-plus-sync
sudo install -D -m 755 ont_plus_sync_server.py /opt/ont-plus-sync/ont_plus_sync_server.py

# Choose the sync passphrase (8+ characters); you type the same one into ONT+.
sudo -u ont-plus-sync python3 /opt/ont-plus-sync/ont_plus_sync_server.py init --data /var/lib/ont-plus-sync

sudo install -m 644 ont-plus-sync.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now ont-plus-sync
journalctl -u ont-plus-sync -f
```

The server listens on TCP port **47474**. If the machine has a firewall,
allow that port from your LAN only, for example
`sudo ufw allow from 192.168.0.0/16 to any port 47474 proto tcp`.
Don't forward it to the internet.

Anywhere else, run it in the foreground:
`python3 ont_plus_sync_server.py serve --data ./ont-sync-data`.

## Set up the phones

In ONT+, go to **Settings → Home server sync** and enter:

- **Server address:** the machine's IP address or host name (add `:port`
  if you changed the port).
- **Sync passphrase:** the one you chose at `init`.

Then tap **Sync now**.

- The first phone uploads its diary.
- Each later phone merges its own entries in on its first sync; nothing is
  deleted on that first sync.

After that, every phone syncs when ONT+ opens or goes to the background.
Away from home it gives up after a few seconds without bothering you.

**Refresh data** in the same screen is for when you want one side to win
outright:

- **Server ← this phone:** the server becomes exactly this phone's data.
  Other phones follow at their next sync, including deletions.
- **This phone ← server:** this phone becomes exactly the server's data,
  including your profile and settings.

Home sync covers the profile that was active when you saved the settings.
Other profiles on the phone are left alone.

## Maintenance

```sh
python3 ont_plus_sync_server.py status --data /var/lib/ont-plus-sync   # version, last phone, size, photos
```

- **Backup:** copy `/var/lib/ont-plus-sync`. It is encrypted, but the
  passphrase is still needed to read it, so keep that safe as well.
- **Update the server:** copy the new `ont_plus_sync_server.py` next to
  `install.sh` and run `sudo sh install.sh` again. It keeps your data and
  passphrase.
- **Restore an older version:** stop the service, copy a file from
  `history/` over `bundle.bin` (and its `.photos.json` over `photos.json`), then on one phone use **Server ← this phone**
  or **This phone ← server**, as needed.
- **Look up an old setting:** copy a file from `history/` to a computer with
  this repository and run
  `fvm dart run tools/home_sync_server/peek_versions.dart <file>`. It asks for
  the passphrase and prints that version's goals, profile and app settings.
  It changes nothing.
- **Change the passphrase:** run `init --force`, then enter the new
  passphrase on every phone and use **Server ← this phone** once. Data
  sealed with the old passphrase can't be read with the new one.

## Protocol

This section is for the curious.

- Every message is a frame: `ONTS`, version byte `1`, an 8-byte big-endian
  length, then the payload.
- The server opens with `{"service":"ont-plus-home-sync","v":1,"nonce":…,"features":["photos"]}`.
- The phone answers `{"op":…,"proof":HMAC-SHA256(authKey, nonce‖op),…}`, the
  op being `status`, `pull`, `push`, `photos_missing`, `photos_put` or
  `photos_get`.
  - `authKey` is PBKDF2-HMAC-SHA256(passphrase, "ONT+ home sync auth v1", 150000).
  - The encryption key uses the salt "ONT+ home sync key v1" and never
    leaves the phone.
- A push names the version it was merged with (`baseVersion`, `lineage`).
  If another phone pushed in between, the server answers `conflict` and the
  phone merges again.
- Every answer with the server's state names the last 5 uploads, newest
  first: `"uploads":[[time, device],…]`.
- A push lists the photos the version uses (`photos`). A photo's name is
  HMAC-SHA256 of its bytes, with a key made from the encryption key.
  `photos_missing` says which names the server lacks, `photos_put` takes one
  sealed frame per name, and `photos_get` sends back the ones it has.
