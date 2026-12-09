#!/usr/bin/env node
// pw-passkey-answer
//
// Hands the passkey answer on stdin (one line of JSON, as KeePassXC's
// passkeys-get returns it) to the page's held passkey request; see pw-passkey.js.
// Like pw-fill-secret, it keeps the answer off every command line: the CLI runs
// in-process with process.argv set in memory, and anything it prints has the
// answer redacted. The answer is a one-time signature bound to one challenge and
// one origin, but a host helper should not have to reason about where it lands.
//
// Exits 0 only if the page took the answer; 1 if the page refused it or was not
// waiting (the reason is printed); 2 for input that is not an answer. pw-exec
// runs this for `pw-exec passkey-answer`.
'use strict';

const fs = require('fs');

const CLI = '/usr/local/lib/node_modules/@playwright/cli/playwright-cli.js';

if (process.argv.length !== 2) {
  process.stderr.write('usage: pw-passkey-answer   (the answer comes on stdin)\n');
  process.exit(2);
}

let text = fs.readFileSync(0, 'utf8');
if (text.endsWith('\n'))
  text = text.slice(0, -1);
let answer;
try {
  if (/[\r\n]/.test(text))
    throw new Error('more than one line');
  answer = JSON.parse(text);
  const r = answer && answer.response;
  if (!r || typeof r.signature !== 'string' || typeof r.clientDataJSON !== 'string' || typeof r.authenticatorData !== 'string')
    throw new Error('no response.signature, clientDataJSON or authenticatorData');
} catch (e) {
  process.stderr.write(`pw-passkey-answer: expected one line of JSON holding a passkey assertion on stdin (${e.message})\n`);
  process.exit(2);
}

const hidden = [text, answer.response.signature, answer.response.authenticatorData, answer.response.clientDataJSON];
let printed = '';
const redact = chunk => {
  let s = typeof chunk === 'string' ? chunk : Buffer.from(chunk).toString('utf8');
  for (const h of hidden)
    s = s.split(h).join('<redacted>');
  return s;
};
for (const stream of [process.stdout, process.stderr]) {
  const write = stream.write.bind(stream);
  stream.write = (chunk, ...rest) => {
    const s = redact(chunk);
    if (stream === process.stdout)
      printed += s;
    return write(s, ...rest);
  };
}
// The CLI prints the page's verdict: "answered", or why it would not take the answer.
process.on('exit', code => {
  if (code === 0 && printed.trim() !== '"answered"')
    process.exitCode = 1;
});

// Counts as a call for pw-idle-watchdog, as pw-exec's calls do.
try {
  const now = new Date();
  fs.utimesSync('/tmp/pw-heartbeat', now, now);
} catch {
  fs.writeFileSync('/tmp/pw-heartbeat', '');
}

const code = `() => window.__pwPasskey ? window.__pwPasskey.answer(${JSON.stringify(text)}) : 'this browser has no passkey takeover'`;
process.argv = [process.argv[0], CLI, '--raw', 'eval', code];
require(CLI);
