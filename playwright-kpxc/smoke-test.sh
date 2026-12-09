#!/bin/sh
# Smoke test for playwright-kpxc. CI runs it inside the freshly built image
# twice, before anything is published: once plainly, and once under the flags
# the host helper starts every client with (no network, read-only root, tmpfs
# /tmp, no capabilities). Locally:
#
#   docker run --rm --entrypoint /bin/sh \
#     -v "$PWD/playwright-kpxc/smoke-test.sh:/smoke-test.sh:ro" <image> /smoke-test.sh
#
# It runs kpxc-client against a stand-in for KeePassXC that speaks the same
# encrypted protocol (key exchange, then crypto_box messages whose reply nonce is
# the request nonce plus one), so it needs neither KeePassXC nor a network.
set -eu

fail() { echo "FAIL: $*" >&2; exit 1; }

[ "$(id -u)" = 1000 ] || fail "running as UID $(id -u), expected 1000 (devuser)"
command -v kpxc-client >/dev/null 2>&1 || fail "kpxc-client is not on PATH"
[ -d /run/kpxc ] || fail "/run/kpxc, where the helper mounts the stored connection, does not exist"

# Under the helper's flags, /tmp is the only writable place.
work=$(mktemp -d /tmp/kpxc-smoke.XXXXXX)

python3 - "$work" <<'EOF'
import base64, json, os, struct, subprocess, sys
from nacl.public import Box, PrivateKey, PublicKey

work = sys.argv[1]
CONN = os.path.join(work, "connection.json")
SECRET = "s3cret-" + os.urandom(8).hex()


def fail(msg):
    sys.exit("FAIL: " + msg)


def b64(b):
    return base64.b64encode(b).decode()


def ub64(s):
    return base64.b64decode(s)


def inc(n):
    n = bytearray(n)
    for i in range(len(n)):
        n[i] = (n[i] + 1) & 0xFF
        if n[i]:
            break
    return bytes(n)


class FakeKeePassXC:
    # locked: the database starts locked. unlocks: the user unlocks it after the first request with
    # triggerUnlock, which KeePassXC answers at once and follows later with a database-unlocked notice;
    # without it, KeePassXC closes the connection once it has answered (None tells run() to close).
    # passkey: what passkeys-get answers, a credential or {"errorCode": N}, as KeePassXC puts it in "response".
    # framing: how keepassxc-proxy cuts KeePassXC's stream into frames. It frames whatever one read of
    # KeePassXC's socket returned, so "coalesced" puts all the messages answering one request in one frame,
    # and "split" cuts each message in two (inside a multi-byte character, if it has one).
    def __init__(self, locked=False, accept=True, entries=(), bad_nonce=False, unlocks=False, passkey=None,
                 framing="whole"):
        self.sk = PrivateKey.generate()
        self.box = None
        self.locked, self.accept, self.entries, self.bad_nonce = locked, accept, list(entries), bad_nonce
        self.unlocks, self.passkey, self.framing = unlocks, passkey, framing
        self.actions, self.urls, self.passkey_asks, self.id_key = [], [], [], None

    def handle(self, req):
        action = req["action"]
        self.actions.append(action)
        if action == "change-public-keys":
            self.box = Box(self.sk, PublicKey(ub64(req["publicKey"])))
            return [{"action": action, "version": "2.8.0", "publicKey": b64(bytes(self.sk.public_key)),
                     "nonce": b64(inc(ub64(req["nonce"]))), "success": "true"}]
        msg = json.loads(self.box.decrypt(ub64(req["message"]), ub64(req["nonce"])))
        if msg.get("action") != action:
            fail(f"the encrypted action {msg.get('action')!r} does not match the frame's {action!r}")
        nonce = ub64(req["nonce"]) if self.bad_nonce else inc(ub64(req["nonce"]))

        def ok(body):
            body = dict(body, success="true", nonce=b64(nonce), version="2.8.0")
            return [{"action": action, "nonce": b64(nonce),
                     "message": b64(self.box.encrypt(json.dumps(body).encode(), nonce).ciphertext)}]

        def err(code, text):
            return [{"action": action, "errorCode": str(code), "error": text}]

        if action == "get-databasehash":
            if not self.locked:
                return ok({"hash": "0" * 64})
            if req.get("triggerUnlock") == "true" and self.unlocks:
                self.locked = False
                return err(1, "Database not opened") + [{"action": "database-unlocked"}]
            return err(1, "Database not opened") + [None]
        if action == "associate":
            self.id_key = msg["idKey"]
            return ok({"id": "smoke", "hash": "0" * 64})
        if action == "test-associate":
            if self.locked:
                return err(1, "Database not opened")
            if not self.accept or msg.get("id") != "smoke":
                return err(8, "KeePassXC association failed, try again")
            return ok({"id": "smoke", "hash": "0" * 64})
        if action == "get-logins":
            self.urls.append(msg.get("url"))
            if msg.get("keys") != [{"id": "smoke", "key": json.load(open(CONN))["idKey"]}]:
                fail(f"get-logins sent the wrong keys: {msg.get('keys')}")
            if not self.entries:
                return err(15, "No logins found")
            return ok({"count": str(len(self.entries)), "entries": self.entries})
        if action == "passkeys-get":
            self.passkey_asks.append(msg)
            if msg.get("keys") != [{"id": "smoke", "key": json.load(open(CONN))["idKey"]}]:
                fail(f"passkeys-get sent the wrong keys: {msg.get('keys')}")
            return ok({"response": self.passkey if self.passkey is not None else {"errorCode": 15}})
        if action == "lock-database":
            self.locked = True
            # KeePassXC announces the lock to every client before it replies.
            return [{"action": "database-locked"}] + ok({})
        return err(12, "Incorrect action")


def frames(kp, replies):
    data = [json.dumps(r, ensure_ascii=False).encode() for r in replies]
    if kp.framing == "coalesced":
        return [b"".join(data)] if data else []
    if kp.framing == "split":
        cut = lambda d: next((i + 1 for i, c in enumerate(d) if c >= 0x80), len(d) // 2)
        return [part for d in data for part in (d[:cut(d)], d[cut(d):])]
    return data


def run(kp, *args):
    """Run kpxc-client with the fake on the other end of its stdin and stdout.
    Returns (exit code, frames meant for the helper, stderr)."""
    with open(os.path.join(work, "stderr"), "w+") as errf:
        p = subprocess.Popen(["kpxc-client", *args], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=errf)
        relay = []
        while True:
            hdr = p.stdout.read(4)
            if not hdr:
                break
            if len(hdr) < 4:
                fail("kpxc-client wrote a partial frame header to stdout")
            body = p.stdout.read(struct.unpack("=I", hdr)[0])
            frame = json.loads(body)  # stdout must carry frames and nothing else
            if "relay" in frame:
                relay.append(frame)
                continue
            replies = kp.handle(frame)
            for data in frames(kp, [r for r in replies if r is not None]):
                p.stdin.write(struct.pack("=I", len(data)) + data)
                p.stdin.flush()
            if None in replies:
                p.stdin.close()
        p.stdin.close()
        rc = p.wait(timeout=30)
        errf.seek(0)
        return rc, relay, errf.read()


def no_secret(where, text):
    if SECRET in text:
        fail(f"the password appeared in {where}")


# connect: the helper gets the connection's name and key in a relay frame; stderr gets neither key.
kp = FakeKeePassXC()
rc, relay, err = run(kp, "connect")
if rc != 0 or len(relay) != 1 or relay[0].get("relay") != "connected" or relay[0].get("id") != "smoke":
    fail(f"connect: exit {rc}, relay {relay}, stderr {err!r}")
if relay[0]["idKey"] != kp.id_key or kp.id_key in err:
    fail("connect: the relay frame does not carry the key KeePassXC stored, or stderr shows it")
with open(CONN, "w") as f:
    json.dump({"id": relay[0]["id"], "idKey": relay[0]["idKey"]}, f)

# status: no dialogs, so nothing that would show one.
kp = FakeKeePassXC()
rc, relay, err = run(kp, "status", "--connection", CONN)
if rc != 0 or relay or "accepted" not in err:
    fail(f"status: exit {rc}, relay {relay}, stderr {err!r}")
if {"associate", "get-logins", "lock-database"} & set(kp.actions):
    fail(f"status sent a request that shows a dialog or locks: {kp.actions}")
rc, _, err = run(FakeKeePassXC(accept=False), "status", "--connection", CONN)
if rc == 0:
    fail("status passed although KeePassXC refused the connection")

# login: the password reaches the helper only, and the database is locked afterwards.
alice = {"name": "Example", "login": "alice", "password": SECRET, "uuid": "1"}
kp = FakeKeePassXC(entries=[alice])
rc, relay, err = run(kp, "login", "https://example.test/sign-in", "--connection", CONN)
no_secret("login's stderr", err)
if rc != 0 or relay != [{"relay": "login", "name": "Example", "login": "alice", "password": SECRET}]:
    fail(f"login: exit {rc}, relay {[{k: v for k, v in r.items() if k != 'password'} for r in relay]}, stderr {err!r}")
if kp.urls != ["https://example.test/sign-in"]:
    fail(f"login asked for the wrong URL: {kp.urls}")
if kp.actions[-2:] != ["get-logins", "lock-database"] or not kp.locked:
    fail(f"login did not lock the database right after fetching: {kp.actions}")

# Several logins: refuse without --as, naming the usernames; pick with --as.
bob = {"name": "Example", "login": "bob", "password": SECRET + "-bob", "uuid": "2"}
kp = FakeKeePassXC(entries=[alice, bob])
rc, relay, err = run(kp, "login", "https://example.test/", "--connection", CONN)
no_secret("an ambiguous login's output", err + json.dumps(relay))
if rc == 0 or len(relay) != 1 or relay[0].get("relay") != "error" or "'bob'" not in relay[0]["reason"] \
        or "--as" not in relay[0]["reason"] or not kp.locked:
    fail(f"two logins without --as: exit {rc}, relay {relay}, locked {kp.locked}")
rc, relay, err = run(FakeKeePassXC(entries=[alice, bob]), "login", "https://example.test/", "--as", "bob",
                     "--connection", CONN)
if rc != 0 or relay[0].get("password") != SECRET + "-bob":
    fail(f"--as bob: exit {rc}, stderr {err!r}")

# Refused connection or locked database: no fetch, and never a lock of a database it was not made in.
for case, kp in (("refused", FakeKeePassXC(accept=False, entries=[alice])),
                 ("locked", FakeKeePassXC(locked=True, entries=[alice]))):
    rc, relay, err = run(kp, "login", "https://example.test/", "--connection", CONN)
    if rc == 0 or [r.get("relay") for r in relay] != ["error"]:
        fail(f"{case}: exit {rc}, relay {relay}")
    if {"get-logins", "lock-database"} & set(kp.actions):
        fail(f"{case}: sent {kp.actions}")

# A locked database: the client waits for the unlock KeePassXC announces, then carries on.
kp = FakeKeePassXC(locked=True, unlocks=True, entries=[alice])
rc, relay, err = run(kp, "login", "https://example.test/", "--connection", CONN)
if rc != 0 or [r.get("relay") for r in relay] != ["login"] or "unlock it in KeePassXC" not in err:
    fail(f"unlock while waiting: exit {rc}, relay {[r.get('relay') for r in relay]}, stderr {err!r}")
if kp.actions[:3] != ["change-public-keys", "get-databasehash", "get-databasehash"] or not kp.locked:
    fail(f"unlock while waiting: sent {kp.actions}")

# No login for the site.
rc, relay, err = run(FakeKeePassXC(), "login", "https://example.test/", "--connection", CONN)
if rc == 0 or relay[0].get("relay") != "error" or "no login" not in relay[0]["reason"]:
    fail(f"no entries: exit {rc}, relay {relay}")

# A reply whose nonce is not the request's plus one is refused before any login is used.
kp = FakeKeePassXC(entries=[alice], bad_nonce=True)
rc, relay, err = run(kp, "login", "https://example.test/", "--connection", CONN)
no_secret("a refused reply's output", err + json.dumps(relay))
if rc == 0 or any(r.get("relay") == "login" for r in relay):
    fail(f"a reply with the wrong nonce was accepted: exit {rc}")

# passkey: KeePassXC's answer reaches the helper only, and the database is locked afterwards. The
# request reaches KeePassXC with the page's origin and only the fields KeePassXC reads.
SIG = "sig-" + os.urandom(8).hex()
credential = {"authenticatorAttachment": "platform", "id": "CQgH", "type": "public-key",
              "response": {"authenticatorData": "YXV0aA", "clientDataJSON": "Y2xpZW50", "clientExtensionResults": {},
                           "signature": SIG, "userHandle": "dXNlcg"}}
request = {"challenge": "AQID-vv8", "rpId": "example.test", "timeout": 55000, "userVerification": "preferred",
           "allowCredentials": [{"id": "CQgH", "type": "public-key", "transports": ["hybrid", "internal"]}]}
kp = FakeKeePassXC(passkey=credential)
rc, relay, err = run(kp, "passkey", "https://example.test", json.dumps(dict(request, hints=["x"])), "--connection", CONN)
if SIG in err:
    fail("the passkey answer appeared in passkey's stderr")
if rc != 0 or relay != [{"relay": "passkey", "credential": credential}]:
    fail(f"passkey: exit {rc}, relay {[r.get('relay') for r in relay]}, stderr {err!r}")
if len(kp.passkey_asks) != 1 or kp.passkey_asks[0].get("origin") != "https://example.test" \
        or kp.passkey_asks[0].get("publicKey") != request:
    fail(f"passkey sent KeePassXC the wrong request: {kp.passkey_asks}")
if kp.actions[-2:] != ["passkeys-get", "lock-database"] or not kp.locked:
    fail(f"passkey did not lock the database right after asking: {kp.actions}")

# A denied or unanswerable request: an error for the helper, and the database still locked.
for code, words in ((22, "denied"), (15, "no passkey"), (28, "other than its own")):
    kp = FakeKeePassXC(passkey={"errorCode": code})
    rc, relay, err = run(kp, "passkey", "https://example.test", json.dumps(request), "--connection", CONN)
    if rc == 0 or [r.get("relay") for r in relay] != ["error"] or words not in relay[0]["reason"] or not kp.locked:
        fail(f"passkey error {code}: exit {rc}, relay {relay}, locked {kp.locked}")

# What is not a page's https origin, or not a request, never reaches KeePassXC.
for origin, text in (("http://example.test", json.dumps(request)), ("https://example.test/sign-in", json.dumps(request)),
                     ("https://user@example.test", json.dumps(request)), ("https://example.test", "not json"),
                     ("https://example.test", json.dumps({"rpId": "example.test"}))):
    kp = FakeKeePassXC(passkey=credential)
    rc, relay, err = run(kp, "passkey", origin, text, "--connection", CONN)
    if rc == 0 or [r.get("relay") for r in relay] != ["error"] or kp.actions:
        fail(f"passkey {origin} {text[:20]!r}: exit {rc}, relay {relay}, sent {kp.actions}")

# keepassxc-proxy frames whatever it read from KeePassXC's socket: several messages in one frame (as with
# the database-locked notice and the reply to lock-database), or part of one. Both reach the client whole.
for framing in ("coalesced", "split"):
    kp = FakeKeePassXC(entries=[dict(alice, name="Exämple ✓")], framing=framing)
    rc, relay, err = run(kp, "login", "https://example.test/", "--connection", CONN)
    if rc != 0 or relay != [{"relay": "login", "name": "Exämple ✓", "login": "alice", "password": SECRET}] \
            or not kp.locked:
        fail(f"{framing} frames: login exit {rc}, stderr {err!r}")
    kp = FakeKeePassXC(passkey=credential, framing=framing)
    rc, relay, err = run(kp, "passkey", "https://example.test", json.dumps(request), "--connection", CONN)
    if rc != 0 or relay != [{"relay": "passkey", "credential": credential}] or not kp.locked:
        fail(f"{framing} frames: passkey exit {rc}, stderr {err!r}")

# No stored connection.
rc, relay, err = run(FakeKeePassXC(entries=[alice]), "login", "https://example.test/",
                     "--connection", os.path.join(work, "missing.json"))
if rc == 0 or "connect" not in relay[0].get("reason", ""):
    fail(f"missing connection: exit {rc}, relay {relay}")
EOF

echo "ok: playwright-kpxc"
