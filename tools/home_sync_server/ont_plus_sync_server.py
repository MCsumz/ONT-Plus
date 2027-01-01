#!/usr/bin/env python3
"""ONT+ home sync server.

Keeps one copy of an ONT+ diary on a machine in your home network, so every
phone running ONT+ syncs with it whenever it is on that network - like an
account with a sync server, without the account or the internet.

The server never sees the diary: phones encrypt the whole backup with a key
derived from a passphrase only they know (AES-256-GCM), and the server keeps
that ciphertext, a version number and a little bookkeeping. Merging happens
on the phones, with the same three-way merge as the phone-to-phone sync.

Several people can use one server: every profile has a diary of its own, with
its own versions and photos, in profiles/<id>. The one from before profiles
stays where it always was, in the data folder itself, and has the empty id.

Photos are kept apart, each encrypted on its own under a name the phones
derive from its content with their key: a phone sends a photo once, and
every version of the diary only lists the photos it uses. Photos no kept
version lists any more are deleted.

Standard library only (Python 3.8+). Usage:

    python3 ont_plus_sync_server.py init  --data /var/lib/ont-plus-sync
    python3 ont_plus_sync_server.py serve --data /var/lib/ont-plus-sync [--port 47474]
    python3 ont_plus_sync_server.py status --data /var/lib/ont-plus-sync
    python3 ont_plus_sync_server.py remove-profile <id> --data /var/lib/ont-plus-sync
    python3 ont_plus_sync_server.py restore-profile <id> --data /var/lib/ont-plus-sync

`init` asks for the sync passphrase (the same one you type into ONT+) and
stores only a key derived from it that proves a phone knows it; the key that
decrypts the diary is derived differently and never reaches the server.

Wire format: every message is a frame - b"ONTS", a version byte (1), an
8-byte big-endian length and the payload. The server opens with a hello
holding a random nonce; the phone answers with its request, proving it knows
the passphrase with an HMAC over that nonce.

Away from home: on a second port, 1000 above the first, the server takes the
same frames within a WebSocket, for a tunnel such as Cloudflare's that runs on
this computer. Only this computer reaches that port. Whoever does not know the
path, which comes from the passphrase, gets nothing but 404.
"""

import argparse
import asyncio
import base64
import datetime
import getpass
import hashlib
import hmac
import json
import os
import re
import secrets
import shutil
import struct
import sys
import tempfile
import time

MAGIC = b"ONTS"
FRAME_VERSION = 1
HEADER = struct.Struct(">4sBQ")
PROTOCOL = 1
DEFAULT_PORT = 47474
AUTH_SALT = b"ONT+ home sync auth v1"
KDF_ITERATIONS = 150_000
KEEP_HISTORY = 10
KEEP_UPLOADS = 5
MAX_JSON = 4 * 1024 * 1024
MAX_PHOTO = 32 * 1024 * 1024
# For each piece of a message, not for all of it: over mobile data a diary can
# take minutes.
IDLE_TIMEOUT = 60
PIECE = 64 * 1024

WEB_OFFSET = 1000
WEB_TIMEOUT = 15
MAX_WEB_PIECE = 1024 * 1024
MAX_WEB_CONNECTIONS = 20
# After so many wrong paths or passphrases through the tunnel within so many
# seconds nobody gets in that way for a while. At home it goes on.
MAX_WRONG = 10
WRONG_WINDOW = 600

# What this server can do beyond pull and push; phones without it in the
# hello keep the photos inside the diary, as before.
# "trash": a deleted profile is kept as a backup, and phones that still have
# it are told instead of bringing it back.
FEATURES = ["photos", "profiles", "delete", "trash"]
# A photo sent for a push that has not arrived yet must not be taken for
# an unused one.
PHOTO_GRACE_SECONDS = int(os.environ.get("ONT_PLUS_PHOTO_GRACE_SECONDS", "3600"))


MAX_PROFILES = 50
MAX_LABEL = 4096
PROFILE_ID = re.compile(r"[A-Za-z0-9_-]{1,64}")


def profile_id(value):
    """The profile in a request: letters, digits, - and _ only, as it names
    a folder. Empty for the diary from before profiles."""
    if value is None or value == "":
        return ""
    if not isinstance(value, str) or not PROFILE_ID.fullmatch(value):
        raise ValueError("bad profile id")
    return value


def photo_ids(value):
    """The photo names in a request: 64 hex digits each, nothing else."""
    if not isinstance(value, list) or len(value) > 50_000:
        raise ValueError("bad photo list")
    ids = []
    for item in value:
        if not isinstance(item, str) or len(item) != 64:
            raise ValueError("bad photo id")
        int(item, 16)
        ids.append(item.lower())
    return ids


def derive_auth_key(passphrase):
    """The key a phone proves it holds; the same derivation as in ONT+."""
    return hashlib.pbkdf2_hmac(
        "sha256", passphrase.encode("utf-8"), AUTH_SALT, KDF_ITERATIONS, 32
    )


def now_iso():
    return datetime.datetime.now(datetime.timezone.utc).isoformat(
        timespec="seconds"
    )


class Store:
    """The diary copy on disk: state.json, bundle.bin, history/ and
    photos/. Each version's photo list is kept beside it (photos.json, and
    history/%08d.photos.json)."""

    def __init__(self, data_dir):
        self.data_dir = data_dir
        self.history_dir = os.path.join(data_dir, "history")
        self.photos_dir = os.path.join(data_dir, "photos")
        self.photo_list_path = os.path.join(data_dir, "photos.json")
        self.state_path = os.path.join(data_dir, "state.json")
        self.bundle_path = os.path.join(data_dir, "bundle.bin")
        self.config_path = os.path.join(data_dir, "config.json")

    def config(self):
        with open(self.config_path, "r", encoding="utf-8") as f:
            return json.load(f)

    def write_config(self, config):
        os.makedirs(self.data_dir, exist_ok=True)
        self._write_atomic(self.config_path, json.dumps(config).encode())
        os.chmod(self.config_path, 0o600)

    def state(self):
        try:
            with open(self.state_path, "r", encoding="utf-8") as f:
                state = json.load(f)
        except FileNotFoundError:
            state = {
                "version": 0,
                "lineage": None,
                "updatedAt": None,
                "updatedBy": None,
                "size": 0,
            }
        # Written by an older version: only the last upload is known.
        if "uploads" not in state:
            state["uploads"] = (
                [[state["updatedAt"], state["updatedBy"]]]
                if state["version"] > 0
                else []
            )
        return state

    def bundle(self):
        with open(self.bundle_path, "rb") as f:
            return f.read()

    def save(self, payload, *, lineage, updated_by, photos=None, label=None):
        """Stores [payload] as the next version, using [photos]; the
        previous one goes to history, of which the newest KEEP_HISTORY are
        kept. Then deletes the photos no kept version uses."""
        current = self.state()
        os.makedirs(self.history_dir, mode=0o700, exist_ok=True)
        if current["version"] > 0 and os.path.exists(self.bundle_path):
            kept = os.path.join(self.history_dir, "%08d" % current["version"])
            shutil.copyfile(self.bundle_path, kept + ".bin")
            if os.path.exists(self.photo_list_path):
                shutil.copyfile(self.photo_list_path, kept + ".photos.json")
            versions = sorted(
                name[:-4]
                for name in os.listdir(self.history_dir)
                if name.endswith(".bin")
            )
            for version in versions[:-KEEP_HISTORY]:
                for suffix in (".bin", ".photos.json"):
                    path = os.path.join(self.history_dir, version + suffix)
                    if os.path.exists(path):
                        os.remove(path)
        at = now_iso()
        state = {
            "version": current["version"] + 1,
            "lineage": lineage,
            "updatedAt": at,
            "updatedBy": updated_by,
            "size": len(payload),
            # The last uploads, newest first: [time, device].
            "uploads": ([[at, updated_by]] + current["uploads"])[:KEEP_UPLOADS],
        }
        # The profile's name, sealed by the phone. A phone too old to send
        # one leaves the last.
        label = label or current.get("label")
        if label:
            state["label"] = label
        self._write_atomic(self.bundle_path, payload)
        self._write_atomic(
            self.photo_list_path, json.dumps(photos or []).encode()
        )
        self._write_atomic(self.state_path, json.dumps(state).encode())
        self.delete_unused_photos()
        return state

    def photo_path(self, photo_id):
        return os.path.join(self.photos_dir, photo_id + ".bin")

    def has_photo(self, photo_id):
        return os.path.exists(self.photo_path(photo_id))

    def save_photo(self, photo_id, payload):
        os.makedirs(self.photos_dir, exist_ok=True)
        self._write_atomic(self.photo_path(photo_id), payload)

    def photo(self, photo_id):
        with open(self.photo_path(photo_id), "rb") as f:
            return f.read()

    def used_photos(self):
        used = set()
        lists = [self.photo_list_path]
        if os.path.isdir(self.history_dir):
            lists += [
                os.path.join(self.history_dir, name)
                for name in os.listdir(self.history_dir)
                if name.endswith(".photos.json")
            ]
        for path in lists:
            try:
                with open(path, "r", encoding="utf-8") as f:
                    used.update(json.load(f))
            except (FileNotFoundError, ValueError):
                pass
        return used

    def delete_unused_photos(self):
        if not os.path.isdir(self.photos_dir):
            return
        used = self.used_photos()
        cutoff = datetime.datetime.now().timestamp() - PHOTO_GRACE_SECONDS
        for name in os.listdir(self.photos_dir):
            path = os.path.join(self.photos_dir, name)
            if (
                name.endswith(".bin")
                and name[:-4] not in used
                and os.path.getmtime(path) < cutoff
            ):
                os.remove(path)

    def photo_usage(self):
        if not os.path.isdir(self.photos_dir):
            return 0, 0
        sizes = [
            os.path.getsize(os.path.join(self.photos_dir, name))
            for name in os.listdir(self.photos_dir)
            if name.endswith(".bin")
        ]
        return len(sizes), sum(sizes)

    def _write_atomic(self, path, data):
        directory = os.path.dirname(path) or "."
        fd, tmp = tempfile.mkstemp(dir=directory, prefix=".tmp-")
        try:
            with os.fdopen(fd, "wb") as f:
                f.write(data)
                f.flush()
                os.fsync(f.fileno())
            os.replace(tmp, path)
        except BaseException:
            if os.path.exists(tmp):
                os.remove(tmp)
            raise


async def read_frame(reader, limit):
    header = await asyncio.wait_for(reader.readexactly(HEADER.size), IDLE_TIMEOUT)
    magic, version, length = HEADER.unpack(header)
    if magic != MAGIC or version != FRAME_VERSION:
        raise ValueError("not an ONT+ sync frame")
    if length <= 0 or length > limit:
        raise ValueError("implausible frame size %d" % length)
    data = bytearray()
    while len(data) < length:
        data += await asyncio.wait_for(
            reader.readexactly(min(PIECE, length - len(data))), IDLE_TIMEOUT
        )
    return bytes(data)


async def write_frame(writer, payload):
    writer.write(HEADER.pack(MAGIC, FRAME_VERSION, len(payload)))
    for start in range(0, len(payload), PIECE):
        writer.write(payload[start:start + PIECE])
        await asyncio.wait_for(writer.drain(), IDLE_TIMEOUT)


async def write_json(writer, obj):
    await write_frame(writer, json.dumps(obj).encode("utf-8"))


class WebStream:
    """What lies within the messages of a WebSocket, as if it were a plain
    connection."""

    def __init__(self, reader, writer):
        self.reader = reader
        self.writer = writer
        self.buffer = bytearray()

    @staticmethod
    def frame(opcode, data):
        n = len(data)
        if n < 126:
            size = bytes([n])
        elif n < 65536:
            size = b"\x7e" + struct.pack(">H", n)
        else:
            size = b"\x7f" + struct.pack(">Q", n)
        return bytes([0x80 | opcode]) + size + data

    async def message(self):
        first, second = await self.reader.readexactly(2)
        opcode, n = first & 15, second & 127
        # A phone always masks what it sends; no extension was agreed on.
        if first & 0x70 or not second & 0x80:
            raise ValueError("not a valid message")
        if n == 126:
            n = struct.unpack(">H", await self.reader.readexactly(2))[0]
        elif n == 127:
            n = struct.unpack(">Q", await self.reader.readexactly(8))[0]
        if n > (MAX_WEB_PIECE if opcode < 8 else 125):
            raise ValueError("message too large")
        mask = await self.reader.readexactly(4)
        data = await self.reader.readexactly(n)
        if n:
            key = (mask * (n // 4 + 1))[:n]
            data = (
                int.from_bytes(data, "big") ^ int.from_bytes(key, "big")
            ).to_bytes(n, "big")
        if opcode in (0, 2):
            self.buffer += data
        elif opcode == 8:
            raise ConnectionError("closed")
        elif opcode == 9:
            self.writer.write(self.frame(10, data))
        elif opcode != 10:
            raise ValueError("not a valid message")

    async def readexactly(self, n):
        while len(self.buffer) < n:
            await self.message()
        data = bytes(self.buffer[:n])
        del self.buffer[:n]
        return data

    def write(self, data):
        self.writer.write(self.frame(2, data))

    async def drain(self):
        await self.writer.drain()


class Profiles:
    """Every profile's own Store: the data folder itself for the one from
    before profiles (id ""), profiles/<id> for each of the others."""

    def __init__(self, data_dir):
        self.data_dir = data_dir
        self.dir = os.path.join(data_dir, "profiles")
        self.deleted_dir = os.path.join(data_dir, "deleted")

    def path(self, profile):
        profile = profile_id(profile)
        return os.path.join(self.dir, profile) if profile else self.data_dir

    def store(self, profile):
        return Store(self.path(profile))

    def ids(self):
        ids = [""]
        if os.path.isdir(self.dir):
            ids += sorted(
                name for name in os.listdir(self.dir) if PROFILE_ID.fullmatch(name)
            )
        return ids

    def deleted_path(self, profile):
        if not PROFILE_ID.fullmatch(profile):
            raise ValueError("bad profile id")
        return os.path.join(self.deleted_dir, profile)

    def is_deleted(self, profile):
        return bool(profile) and os.path.isdir(self.deleted_path(profile))

    def deleted_store(self, profile):
        return Store(self.deleted_path(profile))

    def delete(self, profile):
        """Takes a profile out of use: false when there is none. All of it
        is kept in deleted/<id>, which also tells the phones that still have
        it. Never the one from before profiles: its folder holds the
        passphrase and all the others too."""
        kept = self.deleted_path(profile)
        path = self.path(profile)
        if not os.path.isdir(path) or os.path.isdir(kept):
            return False
        os.makedirs(self.deleted_dir, mode=0o700, exist_ok=True)
        os.rename(path, kept)
        return True

    def restore(self, profile):
        """Brings a deleted profile back as it was."""
        path = self.path(profile)
        if os.path.isdir(path):
            # Photos that arrived too late for a profile already deleted.
            if Store(path).state()["version"] > 0:
                raise ValueError("there is a profile with this id")
            shutil.rmtree(path)
        os.makedirs(self.dir, exist_ok=True)
        os.rename(self.deleted_path(profile), path)

    def deleted_ids(self):
        if not os.path.isdir(self.deleted_dir):
            return []
        return sorted(
            name for name in os.listdir(self.deleted_dir)
            if PROFILE_ID.fullmatch(name)
        )

    def list(self):
        """The profiles that hold a diary, with their state."""
        found = []
        for profile in self.ids():
            state = self.store(profile).state()
            if state["version"] > 0:
                found.append({"id": profile, **state})
        return found


class Server:
    def __init__(self, store, max_bundle):
        self.profiles = Profiles(store.data_dir)
        self.max_bundle = max_bundle
        self.auth_key = bytes.fromhex(store.config()["authKey"])
        self.locks = {}
        self.web_path = "/" + hmac.new(
            self.auth_key, b"web path", hashlib.sha256
        ).hexdigest()[:32]
        self.web_connections = 0
        self.wrong = []

    def lock(self, store):
        return self.locks.setdefault(store.data_dir, asyncio.Lock())

    def shut(self):
        """Whether there were too many wrong attempts through the tunnel."""
        now = time.monotonic()
        self.wrong = [t for t in self.wrong if now - t < WRONG_WINDOW]
        return len(self.wrong) >= MAX_WRONG

    async def handle_web(self, reader, writer):
        """A connection from the tunnel."""
        self.web_connections += 1
        try:
            if self.web_connections <= MAX_WEB_CONNECTIONS:
                await self.open_web(reader, writer)
        except (
            asyncio.IncompleteReadError,
            asyncio.LimitOverrunError,
            asyncio.TimeoutError,
            ConnectionError,
        ):
            pass
        except ValueError as e:
            log("tunnel: %s" % e)
        finally:
            self.web_connections -= 1
            try:
                writer.close()
                await writer.wait_closed()
            except Exception:
                pass

    async def open_web(self, reader, writer):
        head = await asyncio.wait_for(
            reader.readuntil(b"\r\n\r\n"), WEB_TIMEOUT
        )
        lines = head.decode("latin-1").split("\r\n")
        method, path, _ = lines[0].split(" ", 2)
        headers = {}
        for line in lines[1:]:
            name, colon, value = line.partition(":")
            if colon:
                headers[name.strip().lower()] = value.strip()
        known = hmac.compare_digest(
            path.encode("utf-8"), self.web_path.encode("utf-8")
        )
        # Any other path is not a phone with another passphrase, only someone
        # looking for open doors.
        guess = re.fullmatch("/[0-9a-f]{32}", path) is not None
        if guess and not known and not self.shut():
            log("tunnel: wrong passphrase")
            self.wrong.append(time.monotonic())
        key = headers.get("sec-websocket-key")
        if (
            not known
            or self.shut()
            or method != "GET"
            or not key
            or headers.get("upgrade", "").lower() != "websocket"
        ):
            writer.write(
                b"HTTP/1.1 404 Not Found\r\n"
                b"Content-Length: 0\r\nConnection: close\r\n\r\n"
            )
            await asyncio.wait_for(writer.drain(), WEB_TIMEOUT)
            return
        accept = base64.b64encode(
            hashlib.sha1(
                (key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode("latin-1")
            ).digest()
        )
        writer.write(
            b"HTTP/1.1 101 Switching Protocols\r\n"
            b"Upgrade: websocket\r\nConnection: Upgrade\r\n"
            b"Sec-WebSocket-Accept: " + accept + b"\r\n\r\n"
        )
        stream = WebStream(reader, writer)
        await self.answer(stream, stream, "tunnel")
        writer.write(WebStream.frame(8, struct.pack(">H", 1000)))
        await asyncio.wait_for(writer.drain(), WEB_TIMEOUT)

    async def handle(self, reader, writer):
        """A connection at home."""
        try:
            await self.answer(reader, writer, writer.get_extra_info("peername"))
        finally:
            try:
                writer.close()
                await writer.wait_closed()
            except Exception:
                pass

    async def answer(self, reader, writer, peer):
        try:
            nonce = secrets.token_bytes(32)
            await write_json(
                writer,
                {
                    "service": "ont-plus-home-sync",
                    "v": PROTOCOL,
                    "nonce": nonce.hex(),
                    "features": FEATURES,
                },
            )
            request = json.loads(await read_frame(reader, MAX_JSON))
            op = request.get("op")
            proof = bytes.fromhex(request.get("proof", ""))
            expected = hmac.new(
                self.auth_key, nonce + str(op).encode("utf-8"), hashlib.sha256
            ).digest()
            if not hmac.compare_digest(proof, expected):
                log("%s: wrong passphrase" % (peer,))
                if peer == "tunnel":
                    self.wrong.append(time.monotonic())
                await asyncio.sleep(1)  # slows down guessing
                await write_json(writer, {"ok": False, "error": "auth"})
                return
            if op == "profiles":
                await write_json(
                    writer, {"ok": True, "profiles": self.profiles.list()}
                )
                return
            profile = profile_id(request.get("profile"))
            store = self.profiles.store(profile)
            if self.profiles.is_deleted(profile):
                await self.of_deleted(profile, request, reader, writer, peer)
                return
            if op in ("push", "photos_put") and not self.has_room(profile):
                await write_json(writer, {"ok": False, "error": "full"})
                return
            if op == "status":
                await write_json(writer, {"ok": True, **store.state()})
            elif op == "pull":
                await self.pull(store, writer)
            elif op == "push":
                await self.push(store, request, reader, writer, peer)
            elif op == "photos_missing":
                missing = [
                    i for i in photo_ids(request.get("ids"))
                    if not store.has_photo(i)
                ]
                await write_json(writer, {"ok": True, "missing": missing})
            elif op == "photos_put":
                await self.photos_put(store, request, reader, writer)
            elif op == "photos_get":
                await self.photos_get(store, request, writer)
            elif op == "delete":
                await self.delete(profile, store, request, writer, peer)
            else:
                await write_json(writer, {"ok": False, "error": "bad_request"})
        except (asyncio.IncompleteReadError, asyncio.TimeoutError):
            pass
        except (ValueError, json.JSONDecodeError) as e:
            log("%s: %s" % (peer, e))
        except ConnectionError:
            pass

    def has_room(self, profile):
        ids = self.profiles.ids()
        return profile in ids or len(ids) <= MAX_PROFILES

    async def pull(self, store, writer):
        async with self.lock(store):
            state = store.state()
            bundle = store.bundle() if state["version"] > 0 else None
        await write_json(writer, {"ok": True, **state})
        if bundle is not None:
            await write_frame(writer, bundle)

    async def of_deleted(self, profile, request, reader, writer, peer):
        """A phone still has a profile that was deleted. It may add what it
        had not sent yet to the backup, and is told in any case."""
        op = request.get("op")
        if op == "push" and request.get("toBackup"):
            store = self.profiles.deleted_store(profile)
            await self.push(store, request, reader, writer, peer)
        elif op == "delete":
            await write_json(writer, {"ok": True, "deleted": False})
        else:
            await write_json(
                writer, {"ok": False, "error": "deleted", "backup": True}
            )

    async def delete(self, profile, store, request, writer, peer):
        device = str(request.get("device") or "a phone")[:80]
        if not profile:
            await write_json(writer, {"ok": False, "error": "bad_request"})
            return
        async with self.lock(store):
            deleted = self.profiles.delete(profile)
        if deleted:
            log("%s: profile %s deleted by %s, backup kept"
                % (peer, profile, device))
        await write_json(writer, {"ok": True, "deleted": deleted})

    async def refused(self, store, request, writer):
        """Tells a phone whose push cannot be taken why not."""
        if not request.get("toBackup") and self.profiles.is_deleted(
            profile_id(request.get("profile"))
        ):
            await write_json(
                writer, {"ok": False, "error": "deleted", "backup": True}
            )
            return True
        state = store.state()
        if (
            not request.get("replace")
            and state["version"] != 0
            and (
                request.get("baseVersion") != state["version"]
                or request.get("lineage") != state["lineage"]
            )
        ):
            # Another phone pushed since this one pulled: it merges again.
            await write_json(writer, {"ok": False, "error": "conflict", **state})
            return True
        return False

    async def push(self, store, request, reader, writer, peer):
        replace = bool(request.get("replace"))
        device = str(request.get("device") or "a phone")[:80]
        label = request.get("label")
        if not isinstance(label, str) or len(label) > MAX_LABEL:
            label = None
        if await self.refused(store, request, writer):
            return
        await write_json(writer, {"ok": True, "send": True})
        # Nobody has to wait for a phone with a slow connection: what it sends
        # is taken first, and only kept if nothing came in between.
        bundle = await read_frame(reader, self.max_bundle)
        async with self.lock(store):
            if await self.refused(store, request, writer):
                return
            state = store.state()
            fresh = replace or state["version"] == 0
            lineage = secrets.token_urlsafe(18) if fresh else state["lineage"]
            saved = store.save(
                bundle,
                lineage=lineage,
                updated_by=device,
                photos=photo_ids(request.get("photos", [])),
                label=label,
            )
        log(
            "%s: version %d from %s (%d bytes%s)"
            % (peer, saved["version"], device, len(bundle),
               ", replaced" if replace else "")
        )
        await write_json(writer, {"ok": True, **saved})


    async def photos_put(self, store, request, reader, writer):
        """Takes one frame per listed photo, in order."""
        ids = photo_ids(request.get("ids"))
        await write_json(writer, {"ok": True, "send": True})
        for photo_id in ids:
            payload = await read_frame(reader, MAX_PHOTO)
            store.save_photo(photo_id, payload)
        await write_json(writer, {"ok": True, "stored": len(ids)})

    async def photos_get(self, store, request, writer):
        """Names the listed photos it has, then sends them, in order."""
        ids = [i for i in photo_ids(request.get("ids")) if store.has_photo(i)]
        await write_json(writer, {"ok": True, "found": ids})
        for photo_id in ids:
            await write_frame(writer, store.photo(photo_id))


def log(message):
    print("%s %s" % (now_iso(), message), flush=True)


def cmd_init(args):
    store = Store(args.data)
    if os.path.exists(store.config_path) and not args.force:
        sys.exit(
            "%s already exists; pass --force to set a new passphrase "
            "(phones then need the new one too)." % store.config_path
        )
    if args.passphrase_file:
        with open(args.passphrase_file, "r", encoding="utf-8") as f:
            passphrase = f.read().strip()
    else:
        passphrase = getpass.getpass("Sync passphrase (as typed into ONT+): ")
        if passphrase != getpass.getpass("Again: "):
            sys.exit("The two passphrases differ.")
    if len(passphrase) < 8:
        sys.exit("Use at least 8 characters.")
    store.write_config({"authKey": derive_auth_key(passphrase).hex()})
    print("Ready. Start it with: %s serve --data %s" % (sys.argv[0], args.data))


def cmd_status(args):
    profiles = Profiles(args.data)

    def described(profile):
        store = profiles.store(profile)
        count, size = store.photo_usage()
        return {**store.state(), "photos": count, "photoBytes": size}

    print(json.dumps(
        {
            **described(""),
            "profiles": {i: described(i) for i in profiles.ids() if i},
            "deleted": {
                i: profiles.deleted_store(i).state()
                for i in profiles.deleted_ids()
            },
        },
        indent=2,
    ))


def cmd_remove_profile(args):
    if not PROFILE_ID.fullmatch(args.id):
        sys.exit("Not a profile id. `status` lists them.")
    profiles = Profiles(args.data)
    path = profiles.path(args.id)
    if not os.path.isdir(path):
        path = profiles.deleted_path(args.id)
    if not os.path.isdir(path):
        sys.exit("No profile %s here. `status` lists them." % args.id)
    state = Store(path).state()
    if not args.yes:
        print("%s: version %d, last from %s on %s" % (
            args.id, state["version"], state["updatedBy"], state["updatedAt"]))
        if input("Delete it with its history and photos, for good? "
                 "Type yes: ") != "yes":
            sys.exit("Nothing deleted.")
    shutil.rmtree(path)
    print("Deleted.")


def cmd_restore_profile(args):
    if not PROFILE_ID.fullmatch(args.id):
        sys.exit("Not a profile id. `status` lists them.")
    profiles = Profiles(args.data)
    if not profiles.is_deleted(args.id):
        sys.exit("No deleted profile %s here. `status` lists them." % args.id)
    try:
        profiles.restore(args.id)
    except ValueError as e:
        sys.exit("Not restored: %s." % e)
    print("Restored. Phones find it under Switch profile.")


def cmd_serve(args):
    store = Store(args.data)
    if not os.path.exists(store.config_path):
        sys.exit("Run `init` first to set the sync passphrase.")
    server = Server(store, args.max_mb * 1024 * 1024)

    async def main():
        listener = await asyncio.start_server(
            server.handle, host=args.bind, port=args.port
        )
        port = args.port + WEB_OFFSET if args.web_port is None else args.web_port
        web = None
        if port:
            try:
                web = await asyncio.start_server(
                    server.handle_web, host="127.0.0.1", port=port
                )
                log("for a tunnel: http://localhost:%d" % port)
            except (OSError, OverflowError) as e:
                # At home it works all the same.
                log("no port %d for a tunnel (%s)" % (port, e))
        state = store.state()
        log(
            "ONT+ home sync on %s:%d, data in %s (version %d, %d profiles)"
            % (args.bind, args.port, args.data, state["version"],
               len(server.profiles.list()))
        )
        async with listener:
            await listener.serve_forever()

    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass


def main(argv=None):
    parser = argparse.ArgumentParser(description="ONT+ home sync server")
    sub = parser.add_subparsers(dest="command", required=True)

    p_init = sub.add_parser("init", help="set the sync passphrase")
    p_init.add_argument("--data", required=True)
    p_init.add_argument("--passphrase-file")
    p_init.add_argument("--force", action="store_true")
    p_init.set_defaults(func=cmd_init)

    p_serve = sub.add_parser("serve", help="run the server")
    p_serve.add_argument("--data", required=True)
    p_serve.add_argument("--bind", default="0.0.0.0")
    p_serve.add_argument("--port", type=int, default=DEFAULT_PORT)
    p_serve.add_argument(
        "--web-port", type=int,
        help="port for a tunnel on this computer, 0 for none; "
             "1000 above --port by default",
    )
    p_serve.add_argument("--max-mb", type=int, default=512)
    p_serve.set_defaults(func=cmd_serve)

    p_status = sub.add_parser("status", help="show the stored version")
    p_status.add_argument("--data", required=True)
    p_status.set_defaults(func=cmd_status)

    p_remove = sub.add_parser(
        "remove-profile", help="delete one profile's diary from the server"
    )
    p_remove.add_argument("id")
    p_remove.add_argument("--data", required=True)
    p_remove.add_argument("--yes", action="store_true")
    p_remove.set_defaults(func=cmd_remove_profile)

    p_restore = sub.add_parser(
        "restore-profile", help="bring back a profile deleted from a phone"
    )
    p_restore.add_argument("id")
    p_restore.add_argument("--data", required=True)
    p_restore.set_defaults(func=cmd_restore_profile)

    args = parser.parse_args(argv)
    args.func(args)


if __name__ == "__main__":
    main()
