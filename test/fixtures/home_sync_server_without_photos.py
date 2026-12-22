#!/usr/bin/env python3
"""ONT+ home sync server.

Keeps one copy of an ONT+ diary on a machine in your home network, so every
phone running ONT+ syncs with it whenever it is on that network - like an
account with a sync server, without the account or the internet.

The server never sees the diary: phones encrypt the whole backup with a key
derived from a passphrase only they know (AES-256-GCM), and the server keeps
that ciphertext, a version number and a little bookkeeping. Merging happens
on the phones, with the same three-way merge as the phone-to-phone sync.

Standard library only (Python 3.8+). Usage:

    python3 ont_plus_sync_server.py init  --data /var/lib/ont-plus-sync
    python3 ont_plus_sync_server.py serve --data /var/lib/ont-plus-sync [--port 47474]
    python3 ont_plus_sync_server.py status --data /var/lib/ont-plus-sync

`init` asks for the sync passphrase (the same one you type into ONT+) and
stores only a key derived from it that proves a phone knows it; the key that
decrypts the diary is derived differently and never reaches the server.

Wire format: every message is a frame - b"ONTS", a version byte (1), an
8-byte big-endian length and the payload. The server opens with a hello
holding a random nonce; the phone answers with its request, proving it knows
the passphrase with an HMAC over that nonce.
"""

import argparse
import asyncio
import datetime
import getpass
import hashlib
import hmac
import json
import os
import secrets
import shutil
import struct
import sys
import tempfile

MAGIC = b"ONTS"
FRAME_VERSION = 1
HEADER = struct.Struct(">4sBQ")
PROTOCOL = 1
DEFAULT_PORT = 47474
AUTH_SALT = b"ONT+ home sync auth v1"
KDF_ITERATIONS = 150_000
KEEP_HISTORY = 10
MAX_JSON = 64 * 1024
IDLE_TIMEOUT = 60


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
    """The diary copy on disk: state.json, bundle.bin and history/."""

    def __init__(self, data_dir):
        self.data_dir = data_dir
        self.history_dir = os.path.join(data_dir, "history")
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
                return json.load(f)
        except FileNotFoundError:
            return {
                "version": 0,
                "lineage": None,
                "updatedAt": None,
                "updatedBy": None,
                "size": 0,
            }

    def bundle(self):
        with open(self.bundle_path, "rb") as f:
            return f.read()

    def save(self, payload, *, lineage, updated_by):
        """Stores [payload] as the next version; the previous one goes to
        history, of which the newest KEEP_HISTORY are kept."""
        current = self.state()
        os.makedirs(self.history_dir, exist_ok=True)
        if current["version"] > 0 and os.path.exists(self.bundle_path):
            shutil.copyfile(
                self.bundle_path,
                os.path.join(self.history_dir, "%08d.bin" % current["version"]),
            )
            old = sorted(os.listdir(self.history_dir))
            for name in old[:-KEEP_HISTORY]:
                os.remove(os.path.join(self.history_dir, name))
        state = {
            "version": current["version"] + 1,
            "lineage": lineage,
            "updatedAt": now_iso(),
            "updatedBy": updated_by,
            "size": len(payload),
        }
        self._write_atomic(self.bundle_path, payload)
        self._write_atomic(self.state_path, json.dumps(state).encode())
        return state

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
    chunks = []
    remaining = length
    while remaining:
        chunk = await asyncio.wait_for(
            reader.read(min(remaining, 1 << 20)), IDLE_TIMEOUT
        )
        if not chunk:
            raise asyncio.IncompleteReadError(b"", remaining)
        chunks.append(chunk)
        remaining -= len(chunk)
    return b"".join(chunks)


async def write_frame(writer, payload):
    writer.write(HEADER.pack(MAGIC, FRAME_VERSION, len(payload)))
    writer.write(payload)
    await writer.drain()


async def write_json(writer, obj):
    await write_frame(writer, json.dumps(obj).encode("utf-8"))


class Server:
    def __init__(self, store, max_bundle):
        self.store = store
        self.max_bundle = max_bundle
        self.auth_key = bytes.fromhex(store.config()["authKey"])
        self.lock = asyncio.Lock()

    async def handle(self, reader, writer):
        peer = writer.get_extra_info("peername")
        try:
            nonce = secrets.token_bytes(32)
            await write_json(
                writer,
                {
                    "service": "ont-plus-home-sync",
                    "v": PROTOCOL,
                    "nonce": nonce.hex(),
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
                await asyncio.sleep(1)  # slows down guessing
                await write_json(writer, {"ok": False, "error": "auth"})
                return
            if op == "status":
                await write_json(writer, {"ok": True, **self.store.state()})
            elif op == "pull":
                await self.pull(writer)
            elif op == "push":
                await self.push(request, reader, writer, peer)
            else:
                await write_json(writer, {"ok": False, "error": "bad_request"})
        except (asyncio.IncompleteReadError, asyncio.TimeoutError):
            pass
        except (ValueError, json.JSONDecodeError) as e:
            log("%s: %s" % (peer, e))
        except ConnectionError:
            pass
        finally:
            try:
                writer.close()
                await writer.wait_closed()
            except Exception:
                pass

    async def pull(self, writer):
        async with self.lock:
            state = self.store.state()
            bundle = self.store.bundle() if state["version"] > 0 else None
        await write_json(writer, {"ok": True, **state})
        if bundle is not None:
            await write_frame(writer, bundle)

    async def push(self, request, reader, writer, peer):
        replace = bool(request.get("replace"))
        device = str(request.get("device") or "a phone")[:80]
        async with self.lock:
            state = self.store.state()
            fresh = replace or state["version"] == 0
            if not fresh and (
                request.get("baseVersion") != state["version"]
                or request.get("lineage") != state["lineage"]
            ):
                # Another phone pushed since this one pulled: it merges again.
                await write_json(
                    writer, {"ok": False, "error": "conflict", **state}
                )
                return
            await write_json(writer, {"ok": True, "send": True})
            bundle = await read_frame(reader, self.max_bundle)
            lineage = secrets.token_urlsafe(18) if fresh else state["lineage"]
            saved = self.store.save(bundle, lineage=lineage, updated_by=device)
        log(
            "%s: version %d from %s (%d bytes%s)"
            % (peer, saved["version"], device, len(bundle),
               ", replaced" if replace else "")
        )
        await write_json(writer, {"ok": True, **saved})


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
    print(json.dumps(Store(args.data).state(), indent=2))


def cmd_serve(args):
    store = Store(args.data)
    if not os.path.exists(store.config_path):
        sys.exit("Run `init` first to set the sync passphrase.")
    server = Server(store, args.max_mb * 1024 * 1024)

    async def main():
        listener = await asyncio.start_server(
            server.handle, host=args.bind, port=args.port
        )
        state = store.state()
        log(
            "ONT+ home sync on %s:%d, data in %s (version %d)"
            % (args.bind, args.port, args.data, state["version"])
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
    p_serve.add_argument("--max-mb", type=int, default=512)
    p_serve.set_defaults(func=cmd_serve)

    p_status = sub.add_parser("status", help="show the stored version")
    p_status.add_argument("--data", required=True)
    p_status.set_defaults(func=cmd_status)

    args = parser.parse_args(argv)
    args.func(args)


if __name__ == "__main__":
    main()
