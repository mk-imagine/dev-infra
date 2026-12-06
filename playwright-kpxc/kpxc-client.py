#!/usr/bin/env python3
"""kpxc-client: fetch one login from KeePassXC for a host-side helper.

KeePassXC's browser integration listens on a local socket, and its relay,
keepassxc-proxy, speaks native messaging on stdin and stdout: a 4-byte length in
native byte order, then that many bytes of JSON. A host helper runs this client
in a container with no network and connects the container's stdin and stdout to
the relay. Every frame this client writes to stdout goes on to KeePassXC, except
frames with a top-level "relay" key: those are for the helper, which keeps them
and must never forward them. Status lines go to stderr and never contain a
password or the connection key.

    kpxc-client connect
        Ask KeePassXC to approve this client. The user names the connection in
        KeePassXC's dialog, which stores it in the selected database. Sends
        {"relay": "connected", "id": NAME, "idKey": KEY} for the helper to keep.

    kpxc-client status [--connection FILE]
        No dialogs: is the selected database unlocked, and does it accept the
        stored connection? Exits 0 only if both.

    kpxc-client login URL [--as USERNAME] [--connection FILE]
        Fetch the login KeePassXC holds for URL; KeePassXC asks the user to
        allow it unless they told it to remember. Then lock the selected
        database: it accepted the connection, so it is the one holding the
        login. Sends {"relay": "login", "name": TITLE, "login": USERNAME,
        "password": PASSWORD} or {"relay": "error", "reason": TEXT}.

--connection defaults to /run/kpxc/connection.json, which the helper mounts
read-only, holding {"id": ..., "idKey": ...} as sent by connect.

KeePassXC checks a connection against the database selected in its window: with
another database selected, requests fail with "association failed", even with
"Search in all opened databases" on. A connection made in a database of its own
therefore reaches no other database.
"""
import argparse
import base64
import binascii
import codecs
import json
import struct
import sys

from nacl.exceptions import CryptoError
from nacl.public import Box, PrivateKey, PublicKey
from nacl.utils import random as randbytes

DEFAULT_CONNECTION = "/run/kpxc/connection.json"
MAX_FRAME = 1 << 20
OUT, IN = sys.stdout.buffer, sys.stdin.buffer

# KeePassXC's error codes that call for something the user can do.
HINTS = {
    "1": "the selected database is locked or closed: unlock it in KeePassXC",
    "6": "the request was denied in KeePassXC",
    "8": "KeePassXC did not accept the connection: select the database it was made in, or run connect again",
    # KeePassXC answers 15 both when no entry matches and when its dialog was denied.
    "15": "KeePassXC has no login for this site, or access to it was denied in KeePassXC's dialog",
}


class Failure(Exception):
    def __init__(self, message, code=""):
        super().__init__(message)
        self.code = code   # KeePassXC's errorCode, when it sent one


def status(msg):
    print("kpxc-client: " + msg, file=sys.stderr, flush=True)


def b64(b):
    return base64.b64encode(b).decode()


def ub64(s):
    return base64.b64decode(s, validate=True)


def send(obj):
    data = json.dumps(obj).encode()
    OUT.write(struct.pack("=I", len(data)) + data)
    OUT.flush()


# KeePassXC writes each message to its socket as compact JSON with nothing in between, and
# keepassxc-proxy frames whatever one read of that socket returned (NativeMessagingProxy::
# transferSocketMessage in KeePassXC 2.8.0). So a frame can hold several messages, such as the
# database-locked notice together with the reply to lock-database, or part of one. The frames are
# therefore read as one stream, and messages are taken from it whole.
_decoder = codecs.getincrementaldecoder("utf-8")()
_stream = ""    # text read from the relay but not yet a whole message
_messages = []  # whole messages not yet handed out


def recv():
    global _stream
    while not _messages:
        hdr = IN.read(4)
        if len(hdr) < 4:
            raise Failure("KeePassXC closed the connection (is KeePassXC running, with browser integration on?)")
        (n,) = struct.unpack("=I", hdr)
        if n > MAX_FRAME:
            raise Failure(f"refusing a {n}-byte message from KeePassXC")
        body = IN.read(n)
        if len(body) < n:
            raise Failure("KeePassXC closed the connection mid-message")
        try:
            _stream += _decoder.decode(body)
        except UnicodeDecodeError:
            raise Failure("KeePassXC sent text that is not UTF-8") from None
        while True:
            _stream = _stream.lstrip()
            try:
                msg, end = json.JSONDecoder().raw_decode(_stream)
            except ValueError:
                break   # empty, or a message whose rest is still to come
            _messages.append(msg)
            _stream = _stream[end:]
        if len(_stream) > MAX_FRAME:
            raise Failure("refusing a message from KeePassXC that does not end within 1 MiB")
    return _messages.pop(0)


def increment(nonce):
    """libsodium's sodium_increment: the nonce as a little-endian number, plus one."""
    n = bytearray(nonce)
    for i in range(len(n)):
        n[i] = (n[i] + 1) & 0xFF
        if n[i]:
            break
    return bytes(n)


def describe(reply):
    code = str(reply.get("errorCode", ""))
    return HINTS.get(code) or f"KeePassXC: {reply.get('error') or 'error ' + code}"


class KeePassXC:
    """One encrypted session: a fresh key pair and client ID per run."""

    def __init__(self):
        self._sk = PrivateKey.generate()
        self.public_key = bytes(self._sk.public_key)
        self._client_id = b64(randbytes(24))
        nonce = randbytes(24)
        send({"action": "change-public-keys", "publicKey": b64(self.public_key),
              "nonce": b64(nonce), "clientID": self._client_id})
        r = self._await("change-public-keys")
        if r.get("success") != "true" or "publicKey" not in r:
            raise Failure(describe(r))
        if r.get("nonce") != b64(increment(nonce)):
            raise Failure("KeePassXC's key exchange reply carried the wrong nonce")
        self._box = Box(self._sk, PublicKey(ub64(r["publicKey"])))
        self.version = r.get("version", "?")

    def _await(self, action):
        # KeePassXC also sends unrequested notices, such as database-locked.
        while True:
            r = recv()
            if isinstance(r, dict) and r.get("action") == action:
                return r

    def request(self, action, inner=None, **outer):
        nonce = randbytes(24)
        body = dict(inner or {}, action=action)
        msg = {"action": action, "message": b64(self._box.encrypt(json.dumps(body).encode(), nonce).ciphertext),
               "nonce": b64(nonce), "clientID": self._client_id}
        msg.update(outer)
        send(msg)
        r = self._await(action)
        if "message" not in r:
            raise Failure(describe(r), str(r.get("errorCode", "")))
        if r.get("nonce") != b64(increment(nonce)):
            raise Failure(f"KeePassXC's {action} reply carried the wrong nonce")
        try:
            reply = json.loads(self._box.decrypt(ub64(r["message"]), ub64(r["nonce"])))
        except (CryptoError, binascii.Error, ValueError):
            raise Failure(f"KeePassXC's {action} reply did not decrypt") from None
        if reply.get("success") != "true":
            raise Failure(describe(reply), str(reply.get("errorCode", "")))
        return reply


def load_connection(path):
    try:
        with open(path) as f:
            c = json.load(f)
        if isinstance(c, dict) and isinstance(c.get("id"), str) and len(ub64(c.get("idKey", ""))) == 32:
            return c
    except FileNotFoundError:
        raise Failure("no stored connection: connect to KeePassXC first") from None
    except (OSError, ValueError, binascii.Error):
        pass
    raise Failure(f"the stored connection in {path} is unreadable: connect to KeePassXC again")


def pick(entries, username):
    matches = [e for e in entries if username is None or e.get("login") == username]
    if not matches:
        raise Failure(f"KeePassXC has no login for this site with username {username!r}" if username
                      else HINTS["15"])
    if len(matches) > 1:
        names = ", ".join(repr(n) for n in sorted({e.get("login") or "" for e in matches}))
        # An entry also matches through its additional URLs and its passkey's relying party (a whole
        # domain, often): KeePassXC's "Return only best-matching credentials" then keeps the closest.
        raise Failure(f"KeePassXC has {len(matches)} logins for this site ({names}): choose one with --as USERNAME, "
                      "or turn on \"Return only best-matching credentials\" in KeePassXC's browser integration "
                      "settings so that it sends only the entry whose URL is closest")
    if not matches[0].get("password"):
        raise Failure("the login KeePassXC holds for this site has no password")
    return matches[0]


def open_database(k):
    """Have the selected database unlocked. With it locked, KeePassXC brings up its unlock window and
    answers at once; it announces the unlock later, to every client, with an unrequested notice."""
    try:
        k.request("get-databasehash", triggerUnlock="true")
    except Failure as e:
        if e.code != "1":
            raise
        status("the selected database is locked: unlock it in KeePassXC")
        k._await("database-unlocked")
        k.request("get-databasehash")


def connect():
    k = KeePassXC()
    open_database(k)
    id_key = b64(bytes(PrivateKey.generate().public_key))
    status("waiting for approval in KeePassXC: name the connection in its dialog")
    r = k.request("associate", {"key": b64(k.public_key), "idKey": id_key})
    send({"relay": "connected", "id": r["id"], "idKey": id_key})
    status(f"connected as {r['id']!r}")


def check(path):
    k = KeePassXC()
    status(f"KeePassXC {k.version}")
    k.request("get-databasehash")
    status("selected database: unlocked")
    c = load_connection(path)
    k.request("test-associate", {"id": c["id"], "key": c["idKey"]})
    status(f"connection {c['id']!r}: accepted by the selected database")


def login(url, username, path):
    c = load_connection(path)
    k = KeePassXC()
    open_database(k)
    k.request("test-associate", {"id": c["id"], "key": c["idKey"]})
    status(f"asking KeePassXC for the login for {url}; allow it in KeePassXC's dialog")
    try:
        r = k.request("get-logins", {"url": url, "submitUrl": url,
                                     "keys": [{"id": c["id"], "key": c["idKey"]}]})
    finally:
        # Only after the database accepted the connection: it is the selected
        # one, so this never locks a database the connection was not made in.
        try:
            k.request("lock-database")
            status("locked the database")
        except Failure as e:
            status(f"could not lock the database: {e}")
    e = pick(r.get("entries") or [], username)
    send({"relay": "login", "name": e.get("name") or "", "login": e.get("login") or "", "password": e["password"]})
    status(f"got the login {e.get('login') or ''!r} ({e.get('name') or 'untitled'})")


def main(argv=None):
    ap = argparse.ArgumentParser(prog="kpxc-client", description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("connect")
    for name in ("status", "login"):
        p = sub.add_parser(name)
        p.add_argument("--connection", default=DEFAULT_CONNECTION)
        if name == "login":
            p.add_argument("url")
            p.add_argument("--as", dest="username")
    args = ap.parse_args(argv)
    try:
        if args.cmd == "connect":
            connect()
        elif args.cmd == "status":
            check(args.connection)
        else:
            login(args.url, args.username, args.connection)
    except Failure as e:
        status(str(e))
        if args.cmd != "status":
            send({"relay": "error", "reason": str(e)})
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
