#!/usr/bin/env node
// pw-fill-secret <target>
//
// Fills the text on stdin into <target>, for a password that a host helper
// pipes in. `playwright-cli fill <target> <text>` would put the text on a
// command line, where `ps` in the container and `docker top` on the host can
// read it. Here it never is: this process's own command line holds only
// <target>, and the CLI is run in-process, reading its arguments from
// process.argv, which is set below in memory (the kernel's copy,
// /proc/<pid>/cmdline, does not change). Anything the CLI prints has the text
// replaced by <redacted>.
//
// One trailing newline on stdin is dropped. Text that is empty or spans lines
// is refused. pw-exec runs this for `pw-exec fill-secret <target>`.
'use strict';

const fs = require('fs');

const CLI = '/usr/local/lib/node_modules/@playwright/cli/playwright-cli.js';

const args = process.argv.slice(2);
if (args.length !== 1 || args[0].startsWith('-')) {
  process.stderr.write('usage: pw-fill-secret <target>   (the text to fill comes on stdin)\n');
  process.exit(2);
}

let text = fs.readFileSync(0, 'utf8');
if (text.endsWith('\n'))
  text = text.slice(0, -1);
if (text.endsWith('\r'))
  text = text.slice(0, -1);
if (!text || /[\r\n]/.test(text)) {
  process.stderr.write('pw-fill-secret: expected one non-empty line on stdin\n');
  process.exit(2);
}

const redact = chunk =>
  (typeof chunk === 'string' ? chunk : Buffer.from(chunk).toString('utf8')).split(text).join('<redacted>');
for (const stream of [process.stdout, process.stderr]) {
  const write = stream.write.bind(stream);
  stream.write = (chunk, ...rest) => write(redact(chunk), ...rest);
}

// Counts as a call for pw-idle-watchdog, as pw-exec's calls do.
try {
  const now = new Date();
  fs.utimesSync('/tmp/pw-heartbeat', now, now);
} catch {
  fs.writeFileSync('/tmp/pw-heartbeat', '');
}

process.argv = [process.argv[0], CLI, '--raw', 'fill', args[0], text];
require(CLI);
