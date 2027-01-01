# ONT+ home sync server

A tiny server for your home network that keeps one copy of your ONT+ diary,
and of everybody else's in the household, each on its own.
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
- **A profile each.** Every ONT+ profile has a diary of its own on the server,
  with its own versions, photos and upload log. They never mix: a phone asks
  before it joins a diary that is already there. Everybody uses the same
  passphrase, so whoever knows it can open every profile.
- **History.** The last 10 versions of every profile are kept in `history/`.
- **Last uploads.** The server notes when each of the last 5 uploads came and
  from which phone, for each profile; ONT+ lists them in
  **Settings → Home server sync**.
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
Don't forward it to the internet; for that there is *Away from home*, below.

Anywhere else, run it in the foreground:
`python3 ont_plus_sync_server.py serve --data ./ont-sync-data`.

## Set up the phones

In ONT+, go to **Settings → Home server sync** and enter:

- **Server address:** the machine's IP address or host name (add `:port`
  if you changed the port).
- **Sync passphrase:** the one you chose at `init`.

Then tap **Sync now**.

- The first phone uploads its diary.
- Each later phone asks whose diary it is. Choose yours, and it merges its own
  entries in; nothing is deleted on that first sync. Or start a new profile
  for somebody else.

On a phone without a diary yet, tap **Use my home server** on the welcome
page instead: it takes over the profile you choose, or adds a new one. On a
phone in use, **Add profile** offers the same.

After that, every phone syncs when ONT+ opens or goes to the background.
Away from home it gives up after a few seconds without bothering you, unless
it knows a way there:

## Away from home (optional)

A phone can also reach the server from anywhere, through a tunnel that runs on
the same machine, such as Cloudflare's. No port is opened to the internet.

1. Update the server (see *Maintenance*) and every phone. The server now also
   listens on port **48474**, 1000 above the other one, for programs on the same
   machine only.
2. In the tunnel, add a public name that leads to `http://localhost:48474`.
   Cloudflare: *Networks → Tunnels → your tunnel → Public hostname*. Put no login
   page (Access) and no bot check in front of it: the app cannot answer them.
3. In ONT+, enter that name under **Settings → Home server sync → Address away
   from home**, on every phone.

Each phone still tries the server at home first and only then that name; there
is nothing to switch. While ONT+ is open it asks for news every 10 seconds at
home and once a minute away from it.

- **What the tunnel sees:** that a phone syncs, when, how much, the version
  numbers, and the names in *Last uploads* ("Anna · Android"). Not the diary,
  the photos or the settings: those are sealed on the phone.
- **Strangers** get nothing but "404 Not Found". The path comes from the
  passphrase, which is then proved as at home. After 10 wrong ones within 10
  minutes nobody gets in that way for a while; at home it goes on.
- **Choose a long passphrase**, several words rather than one. Anyone may now
  knock, and whoever runs the tunnel could try out passphrases at leisure.

**Refresh data** in the same screen is for when you want one side to win
outright:

- **Server ← this phone:** the server becomes exactly this phone's data.
  Other phones follow at their next sync, including deletions.
- **This phone ← server:** this phone becomes exactly the server's data,
  including your profile and settings.

Both touch only the profile in use. Deleting or resetting a profile on a phone
leaves its diary on the server, unless you tick **Also delete it from the home
server**. **Manage profiles** also lists the profiles that are only on the
server and can delete them there. A phone that still has the profile removes it
too, the next time it syncs it. The server keeps a full backup, with the last
versions, the photos and what such a phone had not sent yet, until you remove
it; `restore-profile`, below, brings it back. The very first diary on the
server can only be replaced, not deleted.

## Maintenance

```sh
python3 ont_plus_sync_server.py status --data /var/lib/ont-plus-sync   # every profile: version, last phone, size, photos
sudo -u ont-plus-sync python3 ont_plus_sync_server.py restore-profile <id> --data /var/lib/ont-plus-sync   # a profile deleted from a phone
python3 ont_plus_sync_server.py remove-profile <id> --data /var/lib/ont-plus-sync   # for good, the backup of a deleted one too; asks first
```

- **Backup:** copy `/var/lib/ont-plus-sync`. It is encrypted, but the
  passphrase is still needed to read it, so keep that safe as well.
- **Update the server:** copy the new `ont_plus_sync_server.py` next to
  `install.sh` and run `sudo sh install.sh` again. It keeps your data and
  passphrase.
- **Where a profile is:** the first one in the data folder itself, every other
  in `profiles/<id>/`, with the same files. A server from before 2.8.27 keeps
  its diary where it is; until it is updated it can hold only that one.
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
- The server opens with `{"service":"ont-plus-home-sync","v":1,"nonce":…,"features":["photos","profiles"]}`.
- Through a tunnel the same frames travel within a WebSocket, at the path
  `/` + the first 32 hex digits of HMAC-SHA256(authKey, "web path").
- The phone answers `{"op":…,"proof":HMAC-SHA256(authKey, nonce‖op),…}`, the
  op being `status`, `pull`, `push`, `photos_missing`, `photos_put`,
  `photos_get` or `profiles`.
  - `authKey` is PBKDF2-HMAC-SHA256(passphrase, "ONT+ home sync auth v1", 150000).
  - The encryption key uses the salt "ONT+ home sync key v1" and never
    leaves the phone.
- A request may name a `profile`; without one it means the first. `profiles`
  lists them all with their state. A profile's name travels in its pushes as
  `label`, sealed like the diary.
- A push names the version it was merged with (`baseVersion`, `lineage`).
  If another phone pushed in between, the server answers `conflict` and the
  phone merges again.
- Every answer with the server's state names the last 5 uploads, newest
  first: `"uploads":[[time, device],…]`.
- A push lists the photos the version uses (`photos`). A photo's name is
  HMAC-SHA256 of its bytes, with a key made from the encryption key.
  `photos_missing` says which names the server lacks, `photos_put` takes one
  sealed frame per name, and `photos_get` sends back the ones it has.
