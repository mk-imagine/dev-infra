#!/bin/sh
# Smoke test for playwright-cli. CI runs it inside the freshly built image twice,
# before anything is published: once plainly, and once under the flags the host
# shim starts every container with (read-only root, tmpfs /tmp and home, no
# capabilities). Locally:
#
#   docker run --rm --entrypoint /bin/sh \
#     -v "$PWD/playwright-cli/smoke-test.sh:/smoke-test.sh:ro" <image> /smoke-test.sh
#
# It drives the CLI through pw-exec, the way the shim does, against a page
# served inside the container, so it needs no network.
set -eu

# CI starts this script as root (--entrypoint /bin/sh). Re-run it through the
# image's dev-entrypoint, as a real run starts, so the checks below run as the
# user the image steps down to: devuser on a normal Docker host.
if [ "$(id -u)" = 0 ] && [ -z "${SMOKE_VIA_ENTRYPOINT:-}" ]; then
  SMOKE_VIA_ENTRYPOINT=1 exec /usr/local/bin/dev-entrypoint /bin/sh "$0" "$@"
fi

fail() { echo "FAIL: $*" >&2; exit 1; }

# dev-entrypoint runs the command as devuser on a normal Docker host, and as root
# under rootless Docker, where root is the host user who owns the mounted files
# ("User inside containers" in CLAUDE.md).
read -r inside outside count </proc/self/uid_map
if [ "$inside $outside $count" = "0 0 4294967295" ]; then expect=1000; else expect=0; fi
[ "$(id -u)" = "$expect" ] || fail "running as UID $(id -u), expected $expect"
[ "$HOME" = /home/devuser ] || fail "HOME is $HOME, expected /home/devuser"
command -v playwright-cli >/dev/null 2>&1 || fail "playwright-cli is not on PATH"
[ "${NO_UPDATE_NOTIFIER:-}" = 1 ] || fail "NO_UPDATE_NOTIFIER is not 1, so the CLI would advise the agent to npm install -g"
[ "${PLAYWRIGHT_MCP_FILE_PATHS:-}" = absolute ] || fail "PLAYWRIGHT_MCP_FILE_PATHS is not 'absolute', so printed paths would not open on the host"
[ -f /opt/playwright-cli/skill/SKILL.md ] || fail "the CLI's skill is not at /opt/playwright-cli/skill, where the host sync script copies it from"
[ "${PLAYWRIGHT_MCP_INIT_SCRIPT:-}" = /opt/playwright-cli/pw-passkey.js ] && [ -r /opt/playwright-cli/pw-passkey.js ] \
  || fail "PLAYWRIGHT_MCP_INIT_SCRIPT does not name the readable passkey script, so passkey requests would freeze pages"

# Under the shim's flags, /tmp and the home directory are the only writable places.
out=$(mktemp -d /tmp/pw-smoke.XXXXXX)
export PLAYWRIGHT_MCP_OUTPUT_DIR="$out"
cd "$out"

port=8173
# /passkey's ask() starts a passkey request (rpId localhost, so the page must be
# opened as localhost) and records how it settles in log.
node -e '
  const passkey = `<title>pw passkey</title><button id=count onclick="clicks++">count</button><script>
    var clicks = 0, log = [], cred = null;
    function ask(tag, extra, publicKey) {
      const options = Object.assign({publicKey: Object.assign({challenge: new Uint8Array([1, 2, 3, 250, 251, 252]),
        rpId: "localhost", timeout: 60000, userVerification: "preferred",
        allowCredentials: [{type: "public-key", id: new Uint8Array([9, 8, 7]), transports: ["hybrid"]}]}, publicKey)}, extra);
      navigator.credentials.get(options).then(c => { cred = c; log.push(tag + ": resolved"); }, e => log.push(tag + ": " + e.name));
      return "asked";
    }
  </script>`;
  require("http").createServer((req, res) => {
    res.setHeader("content-type", "text/html");
    res.end(req.url === "/login"
      ? "<title>pw login</title><form><input name=u><input type=password name=p></form>"
      : req.url === "/passkey" ? passkey
      : "<title>pw smoke</title><h1>smoke page</h1>");
  }).listen(Number(process.argv[1]), "127.0.0.1");
' "$port" &
server=$!
trap 'kill "$server" 2>/dev/null; playwright-cli kill-all >/dev/null 2>&1 || true' EXIT

tries=0
until node -e 'fetch(process.argv[1]).then(() => process.exit(0), () => process.exit(1))' "http://127.0.0.1:$port/"; do
  tries=$((tries + 1))
  [ "$tries" -lt 50 ] || fail "the test page server did not start"
  sleep 0.1
done

rm -f /tmp/pw-heartbeat
pw-exec open "http://127.0.0.1:$port/" >open.log 2>&1 || { cat open.log >&2; fail "open failed"; }
grep -q 'Page Title: pw smoke' open.log || { cat open.log >&2; fail "open did not report the test page's title"; }
[ -f /tmp/pw-heartbeat ] || fail "pw-exec did not record the call in /tmp/pw-heartbeat for the idle watchdog"

# A second command reaches the same browser: the CLI's daemon outlives each
# command, which is what lets the shim run one docker exec per command.
pw-exec snapshot --filename=snap.yml >snap.log 2>&1 || { cat snap.log >&2; fail "snapshot failed"; }
grep -qF "[Snapshot]($out/snap.yml)" snap.log || { cat snap.log >&2; fail "snapshot did not print its absolute path under the output directory"; }
grep -q 'smoke page' snap.yml || fail "the snapshot file is missing the page's text"

pw-exec screenshot --filename=shot.png >shot.log 2>&1 || { cat shot.log >&2; fail "screenshot failed"; }
[ "$(head -c 4 shot.png | tail -c 3)" = PNG ] || fail "screenshot did not write a PNG"

# close-all and kill-all would close the browsers of other agents sharing the
# container, so pw-exec refuses them however the options before them are
# spelled. A boolean option takes a following true/false as its value, so
# "--json true close-all" runs close-all.
for args in "close-all" "kill-all" "-s other kill-all" "--session other close-all" "-s=other close-all" \
            "--raw false kill-all" "--json true close-all"; do
  # shellcheck disable=SC2086 # split on purpose: each entry is an argument list
  if pw-exec $args >/dev/null 2>&1; then rc=0; else rc=$?; fi
  [ "$rc" = 2 ] || fail "pw-exec $args exited $rc, expected the refusal's 2"
done
[ "$(pw-exec --raw eval 'document.title' 2>&1)" = '"pw smoke"' ] || fail "the browser did not survive the refused commands"
# The refusal keys on the command, not on any argument that happens to match.
pw-exec type close-all >/dev/null 2>&1 || fail "pw-exec refused 'type close-all', whose command is type"

# fill-secret fills the text on stdin into a field, so a password never appears
# on a command line, and keeps it out of everything the CLI prints. The text is
# kept in a file so that no check below puts it on a command line either.
od -An -N12 -tx1 /dev/urandom | tr -d ' \n' >secret
secret=$(cat secret)
pw-exec goto "http://127.0.0.1:$port/login" >goto.log 2>&1 || { cat goto.log >&2; fail "goto /login failed"; }
# A playwright-cli first on PATH records its arguments, so a fill-secret that
# ran the CLI with the text as an argument fails here even though that process
# is gone before the /proc scan below.
mkdir bin
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>%s/cli-args\nexec %s "$@"\n' "$out" "$(command -v playwright-cli)" >bin/playwright-cli
chmod 755 bin/playwright-cli
rm -f /tmp/pw-heartbeat
PATH="$out/bin:$PATH" pw-exec fill-secret 'input[type=password]' <secret >fill.log 2>&1 \
  || { grep -vF -f secret fill.log >&2; fail "fill-secret failed"; }
if [ -f cli-args ] && grep -qF -f secret cli-args; then fail "fill-secret ran playwright-cli with the text as an argument"; fi
[ -f /tmp/pw-heartbeat ] || fail "fill-secret did not record the call in /tmp/pw-heartbeat for the idle watchdog"
if grep -qF -f secret fill.log; then fail "fill-secret printed the text it filled"; fi
[ "$(pw-exec --raw eval "document.querySelector('input[type=password]').value" 2>&1)" = "\"$secret\"" ] \
  || fail "fill-secret did not fill the field with the text on stdin"
for f in /proc/[0-9]*/cmdline; do
  if tr '\0' ' ' <"$f" 2>/dev/null | grep -qF -f secret; then
    fail "a process has the filled text on its command line: $f"
  fi
done
for input in '' 'two
lines'; do
  if printf '%s\n' "$input" | pw-exec fill-secret 'input[type=password]' >/dev/null 2>&1; then rc=0; else rc=$?; fi
  [ "$rc" = 2 ] || fail "fill-secret exited $rc for stdin '$input', expected the refusal's 2"
done
if pw-exec fill-secret </dev/null >/dev/null 2>&1; then rc=0; else rc=$?; fi
[ "$rc" = 2 ] || fail "fill-secret with no target exited $rc, expected the refusal's 2"

# Passkeys. Unhandled, a passkey request never settles in this headless
# Chromium and the page stops taking input. pw-passkey.js holds the top page's
# request instead, for a host helper to read with __pwPasskey.pending() and
# answer through pw-exec passkey-answer, and leaves autofill requests alone.
ev() { pw-exec --raw eval "$1" 2>&1; }
pending() { ev '() => window.__pwPasskey.pending()'; }
pw-exec goto "http://localhost:$port/passkey" >goto.log 2>&1 || { cat goto.log >&2; fail "goto /passkey failed"; }

# The page is told there is a platform authenticator (KeePassXC, which verifies
# the user by unlocking); headless Chromium reports none, and sites such as Duo
# then never offer a passkey. Such sites may offer to enroll one, and a creation
# request would never settle either, so it is refused at once.
[ "$(ev '() => PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable()')" = true ] \
  || fail "isUserVerifyingPlatformAuthenticatorAvailable() is not true, so sites that need a platform authenticator never offer a passkey"
[ "$(ev '() => PublicKeyCredential.getClientCapabilities().then(c => c.userVerifyingPlatformAuthenticator === true && c.passkeyPlatformAuthenticator === true)')" = true ] \
  || fail "getClientCapabilities() does not report a platform authenticator"
created=$(ev "() => Promise.race([
  navigator.credentials.create({publicKey: {challenge: new Uint8Array([1, 2, 3]), rp: {id: 'localhost', name: 'pw'},
    user: {id: new Uint8Array([1]), name: 'u', displayName: 'u'}, pubKeyCredParams: [{type: 'public-key', alg: -7}],
    authenticatorSelection: {authenticatorAttachment: 'platform', userVerification: 'required'}, timeout: 60000}})
    .then(() => 'created', e => e.name),
  new Promise(r => setTimeout(() => r('still pending'), 5000))])")
[ "$created" = '"NotAllowedError"' ] \
  || fail "a passkey creation request was not refused at once with NotAllowedError ($created), so a site offering to enroll one would freeze"

ev "() => ask('autofill', {mediation: 'conditional'})" >/dev/null
[ "$(pending)" = null ] || fail "an autofill (conditional) request was held; it should be left to the browser"
pw-exec click '#count' >/dev/null 2>&1 && [ "$(ev '() => clicks')" = 1 ] || fail "the page stopped taking clicks under an autofill request"

ev "() => ask('held')" >/dev/null
held=$(pending)
node -e '
  const p = JSON.parse(JSON.parse(process.argv[1])), r = p.request;
  const ok = p.origin === "http://localhost:" + process.argv[2] && r.challenge === "AQID-vv8" && r.rpId === "localhost"
    && r.timeout > 50000 && r.timeout <= 60000 && r.userVerification === "preferred"
    && JSON.stringify(r.allowCredentials) === JSON.stringify([{id: "CQgH", type: "public-key", transports: ["hybrid", "internal"]}]);
  process.exit(ok ? 0 : 1);
' "$held" "$port" || fail "the held request reads back wrong: $held"
pw-exec click '#count' >/dev/null 2>&1 && [ "$(ev '() => clicks')" = 2 ] || fail "the page stopped taking clicks while its passkey request was held"
ev "() => ask('second')" >/dev/null
sleep 0.5
[ "$(ev "() => log.includes('second: NotAllowedError') && !log.some(l => l.startsWith('held:'))")" = true ] \
  || fail "a second request did not fail with NotAllowedError while the first stayed held: $(ev '() => log')"

# The answer: what KeePassXC's passkeys-get returns, for the held challenge and
# origin. Its signature stands in for anything that must stay off command lines.
od -An -N24 -tx1 /dev/urandom | tr -d ' \n' >sig
node -e '
  const fs = require("fs"), b64u = s => Buffer.from(s).toString("base64url");
  const client = JSON.stringify({type: "webauthn.get", challenge: process.argv[1], origin: "http://localhost:" + process.argv[2], crossOrigin: false});
  const answer = challenge => JSON.stringify({authenticatorAttachment: "platform", id: "CQgH", type: "public-key",
    response: {authenticatorData: b64u("authdata"), clientDataJSON: b64u(client.replace("AQID-vv8", challenge)),
               clientExtensionResults: {}, signature: fs.readFileSync("sig", "utf8"), userHandle: b64u("user-1")}});
  fs.writeFileSync("answer", answer("AQID-vv8") + "\n");
  fs.writeFileSync("wrong-answer", answer("b3RoZXI") + "\n");
' AQID-vv8 "$port"

if pw-exec passkey-answer <wrong-answer >wrong.log 2>&1; then rc=0; else rc=$?; fi
if [ "$rc" != 1 ] || ! grep -q 'another request' wrong.log; then
  fail "an answer for another challenge was not refused (exit $rc): $(cat wrong.log)"
fi
[ "$(pending)" != null ] || fail "a refused answer dropped the held request"

rm -f /tmp/pw-heartbeat cli-args
PATH="$out/bin:$PATH" pw-exec passkey-answer <answer >answer.log 2>&1 \
  || { grep -vF -f sig answer.log >&2; fail "passkey-answer failed"; }
[ -f /tmp/pw-heartbeat ] || fail "passkey-answer did not record the call in /tmp/pw-heartbeat for the idle watchdog"
if [ -f cli-args ] && grep -qF -f sig cli-args; then fail "passkey-answer ran playwright-cli with the answer as an argument"; fi
if grep -qF -f sig answer.log; then fail "passkey-answer printed the answer"; fi
for f in /proc/[0-9]*/cmdline; do
  if tr '\0' ' ' <"$f" 2>/dev/null | grep -qF -f sig; then
    fail "a process has the passkey answer on its command line: $f"
  fi
done
if grep -rlsF -f sig /tmp | grep -v -x -e "$out/sig" -e "$out/answer" -e "$out/wrong-answer" | grep -q .; then
  fail "the passkey answer was written to $(grep -rlsF -f sig /tmp | grep -v -x -e "$out/sig" -e "$out/answer" -e "$out/wrong-answer" | head -1)"
fi
[ "$(ev "() => log.includes('held: resolved')")" = true ] || fail "the page's request did not resolve with the answer: $(ev '() => log')"
got=$(ev '() => {
  const b64u = b => btoa(String.fromCharCode(...new Uint8Array(b))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  const r = cred.response, j = cred.toJSON();
  const ok = cred instanceof PublicKeyCredential && r instanceof AuthenticatorAssertionResponse && cred.type === "public-key"
    && cred.id === "CQgH" && b64u(cred.rawId) === "CQgH" && cred.authenticatorAttachment === "platform"
    && new TextDecoder().decode(r.userHandle) === "user-1" && new TextDecoder().decode(r.authenticatorData) === "authdata"
    && JSON.parse(new TextDecoder().decode(r.clientDataJSON)).challenge === "AQID-vv8"
    && JSON.stringify(cred.getClientExtensionResults()) === "{}" && j.response.signature === b64u(r.signature);
  return ok ? b64u(r.signature) : "wrong credential";
}')
[ "$got" = "\"$(cat sig)\"" ] || fail "the page got a credential that does not match the answer: $(echo "$got" | grep -vF -f sig)"
[ "$(pending)" = null ] || fail "the answered request is still held"
if pw-exec passkey-answer <answer >late.log 2>&1; then rc=0; else rc=$?; fi
if [ "$rc" != 1 ] || ! grep -q 'no passkey request is waiting' late.log; then
  fail "an answer with nothing held exited $rc: $(grep -vF -f sig late.log)"
fi
for input in '' 'not json' '{"response": {}}'; do
  if printf '%s\n' "$input" | pw-exec passkey-answer >/dev/null 2>&1; then rc=0; else rc=$?; fi
  [ "$rc" = 2 ] || fail "passkey-answer exited $rc for stdin '$input', expected the refusal's 2"
done

# A held request ends as the page expects: canceled by the helper, aborted by the
# page, or timed out (the page's 1 ms is raised to Chromium's 10-second floor).
# An rpId that is not the page's domain gets the browser's own refusal at once.
# A fresh page first: the browser refuses everything while the autofill request
# above is pending in it.
pw-exec goto "http://localhost:$port/passkey" >goto.log 2>&1 || { cat goto.log >&2; fail "goto /passkey failed"; }
ev "() => ask('canceled')" >/dev/null
[ "$(ev '() => window.__pwPasskey.cancel()')" = '"canceled"' ] || fail "cancel() did not cancel the held request"
ev "() => ask('aborted', {signal: (window.ac = new AbortController()).signal})" >/dev/null
ev '() => ac.abort()' >/dev/null
ev "() => ask('foreign', {}, {rpId: 'example.com'})" >/dev/null
ev "() => ask('timed out', {}, {timeout: 1})" >/dev/null
sleep 5
[ "$(ev "() => !log.some(l => l.startsWith('timed out:'))")" = true ] || fail "a 1 ms timeout was not raised to 10 seconds: $(ev '() => log')"
sleep 7
for want in 'canceled: NotAllowedError' 'aborted: AbortError' 'foreign: SecurityError' 'timed out: NotAllowedError'; do
  [ "$(ev "() => log.includes('$want')")" = true ] || fail "expected '$want' in the page's log: $(ev '() => log')"
done
[ "$(pending)" = null ] || fail "a request is still held after cancel, abort and timeout"

pw-exec close >/dev/null 2>&1 || fail "close failed"

# The watchdog is the container's main process; with --rm, its exit removes the
# container. Run it with a short timeout and confirm it exits on its own.
if PW_IDLE_TIMEOUT=2 PW_IDLE_INTERVAL=1 timeout 30 pw-idle-watchdog 2>watchdog.log; then rc=0; else rc=$?; fi
[ "$rc" = 0 ] || fail "pw-idle-watchdog exited $rc instead of exiting on its own after 2 idle seconds"
grep -q 'exiting' watchdog.log || fail "pw-idle-watchdog exited without its idle message"

echo "ok: playwright-cli"
