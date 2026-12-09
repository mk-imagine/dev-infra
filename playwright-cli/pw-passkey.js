// Passkey requests for a host helper. The CLI loads this into every page before
// the page's own scripts (PLAYWRIGHT_MCP_INIT_SCRIPT, set in the Dockerfile).
//
// Without it, a passkey request (navigator.credentials.get with publicKey)
// never settles in this headless Chromium, even past its own timeout: Chromium
// waits on a passkey dialog that is never shown, and the page stops taking
// input meanwhile. With it, the top page's request is held instead, for a host
// helper to read and answer with a passkey from KeePassXC, and the page keeps
// working:
//
//   window.__pwPasskey.pending()      JSON {origin, request} of the held request,
//                                     or null; request.timeout is the time left
//   window.__pwPasskey.answer(json)   resolve it with KeePassXC's answer, if that
//                                     answer is for this request's challenge and
//                                     origin; returns "answered" or why not
//   window.__pwPasskey.cancel()       reject it now, as a dismissed dialog would
//
// What is not held goes to Chromium as before: autofill requests (mediation
// "conditional"), which wait quietly and harm nothing; requests from frames,
// which the helper does not answer; requests without publicKey; and requests
// whose rpId is not the page's domain or a parent of it, which the browser
// refuses unless the rpId's site lists this origin as related (KeePassXC
// refuses them either way). A held request is rejected with NotAllowedError once the
// page's timeout passes (clamped to 10 seconds to 10 minutes, as Chromium does;
// 5 minutes if the page sets none), or with the page's reason if its
// AbortSignal fires, so the page can fall back to its other sign-in options.
//
// The page can call these too; that gains it nothing. It can answer only its
// own request, and KeePassXC signs only for the origin the helper reads from
// the browser.
//
// The top page is also told there is a user-verifying platform authenticator
// (isUserVerifyingPlatformAuthenticatorAvailable() and getClientCapabilities()),
// which is what KeePassXC acts as: it holds the passkeys and verifies the user
// by unlocking. Headless Chromium reports none, and sites that offer passkeys
// only when the device has one (Duo's "Use device verification") then fall back
// to phone pushes. Sites that see one may offer to enroll a passkey, and a
// request to create one (navigator.credentials.create with publicKey) never
// settles here either. KeePassXC is not asked to make one, so the request is
// refused at once with NotAllowedError, as a dismissed dialog would refuse it.
// Conditional (passkey upgrade) creation goes to Chromium, which refuses it at
// once itself.
(() => {
  'use strict';
  if (typeof CredentialsContainer === 'undefined' || window !== window.top)
    return;

  const original = CredentialsContainer.prototype.get;
  const MIN = 10e3, MAX = 600e3, DEFAULT = 300e3;
  let held = null;   // {origin, request, deadline, resolve, reject, done}

  const bytes = v => v instanceof ArrayBuffer ? new Uint8Array(v) : new Uint8Array(v.buffer, v.byteOffset, v.byteLength);
  const b64u = v => {
    let s = '';
    for (const b of bytes(v))
      s += String.fromCharCode(b);
    return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  };
  const unb64u = s => {
    const bin = atob(s.replace(/-/g, '+').replace(/_/g, '/'));
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++)
      out[i] = bin.charCodeAt(i);
    return out.buffer;
  };
  const notAllowed = message => new DOMException(message, 'NotAllowedError');
  const TIMED_OUT = 'The operation either timed out or was not allowed. See: https://www.w3.org/TR/webauthn-2/#sctn-privacy-considerations-client.';

  if (typeof PublicKeyCredential !== 'undefined') {
    PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable =
      function isUserVerifyingPlatformAuthenticatorAvailable() { return Promise.resolve(true); };
    const capabilities = PublicKeyCredential.getClientCapabilities;
    if (typeof capabilities === 'function')
      PublicKeyCredential.getClientCapabilities = function getClientCapabilities() {
        return capabilities.apply(this, arguments).then(c =>
          ({ ...c, userVerifyingPlatformAuthenticator: true, passkeyPlatformAuthenticator: true }));
      };
  }

  const originalCreate = CredentialsContainer.prototype.create;
  CredentialsContainer.prototype.create = function create(options) {
    if (!options || !options.publicKey || options.mediation === 'conditional')
      return originalCreate.apply(this, arguments);
    if (options.signal && options.signal.aborted)
      return Promise.reject(options.signal.reason);
    return Promise.reject(notAllowed(TIMED_OUT));
  };

  CredentialsContainer.prototype.get = function get(options) {
    const pk = options && options.publicKey;
    if (!pk || options.mediation === 'conditional')
      return original.apply(this, arguments);
    const host = location.hostname;
    if (pk.rpId !== undefined && pk.rpId !== host && !host.endsWith('.' + pk.rpId))
      return original.apply(this, arguments);   // the browser's own SecurityError, or its related-origin check
    const signal = options.signal;
    if (signal && signal.aborted)
      return Promise.reject(signal.reason);
    if (held)
      return Promise.reject(notAllowed('A request is already pending.'));

    let request;
    try {
      request = {
        challenge: b64u(pk.challenge),
        rpId: pk.rpId,
        userVerification: pk.userVerification,
        extensions: pk.extensions,
        // KeePassXC skips a listed credential unless its transports are empty
        // or name internal, usb or nfc; its browser extension adds internal.
        allowCredentials: (pk.allowCredentials || []).map(c => ({
          id: b64u(c.id), type: c.type, transports: [...(c.transports || []), 'internal'],
        })),
      };
    } catch (e) {
      return Promise.reject(new TypeError('Invalid publicKey options: ' + e.message));
    }
    const timeout = Number(pk.timeout) > 0 ? Math.min(MAX, Math.max(MIN, Number(pk.timeout))) : DEFAULT;

    return new Promise((resolve, reject) => {
      const h = { origin: location.origin, request, deadline: Date.now() + timeout };
      const onAbort = () => h.done(() => reject(signal.reason));
      const timer = setTimeout(() => h.done(() => reject(notAllowed(TIMED_OUT))), timeout);
      h.done = settle => {
        if (held !== h)
          return;
        held = null;
        clearTimeout(timer);
        if (signal)
          signal.removeEventListener('abort', onAbort);
        settle();
      };
      h.resolve = value => h.done(() => resolve(value));
      h.reject = error => h.done(() => reject(error));
      if (signal)
        signal.addEventListener('abort', onAbort);
      held = h;
    });
  };

  const credential = (answer, ext) => {
    const r = answer.response;
    const response = Object.setPrototypeOf({
      clientDataJSON: unb64u(r.clientDataJSON),
      authenticatorData: unb64u(r.authenticatorData),
      signature: unb64u(r.signature),
      userHandle: r.userHandle ? unb64u(r.userHandle) : null,
    }, AuthenticatorAssertionResponse.prototype);
    const json = {
      id: answer.id, rawId: answer.id, type: 'public-key', authenticatorAttachment: answer.authenticatorAttachment || null,
      clientExtensionResults: ext,
      response: { clientDataJSON: r.clientDataJSON, authenticatorData: r.authenticatorData, signature: r.signature,
                  ...(r.userHandle ? { userHandle: r.userHandle } : {}) },
    };
    // Built the way KeePassXC's browser extension builds it: the page sees a
    // PublicKeyCredential whose own properties shadow the prototype's getters.
    return Object.setPrototypeOf({
      id: answer.id, rawId: unb64u(answer.id), type: 'public-key', response,
      authenticatorAttachment: answer.authenticatorAttachment || null,
      getClientExtensionResults: () => ext,
      toJSON: () => json,
    }, PublicKeyCredential.prototype);
  };

  Object.defineProperty(window, '__pwPasskey', {
    value: Object.freeze({
      pending() {
        if (!held)
          return null;
        const left = Math.max(0, held.deadline - Date.now());
        return JSON.stringify({ origin: held.origin, request: { ...held.request, timeout: left } });
      },
      answer(text) {
        const h = held;
        if (!h)
          return 'no passkey request is waiting: the page stopped waiting, or never asked';
        let answer, client;
        try {
          answer = JSON.parse(text);
          const r = answer.response;
          if (typeof answer.id !== 'string' || !answer.id || typeof r.clientDataJSON !== 'string'
              || typeof r.authenticatorData !== 'string' || typeof r.signature !== 'string')
            throw new Error('missing fields');
          client = JSON.parse(new TextDecoder().decode(unb64u(r.clientDataJSON)));
          unb64u(r.authenticatorData);
          unb64u(r.signature);
          if (r.userHandle)
            unb64u(r.userHandle);
        } catch (e) {
          return 'refused: the answer is not a passkey assertion (' + e.message + ')';
        }
        if (client.type !== 'webauthn.get' || client.challenge !== h.request.challenge || client.origin !== h.origin)
          return 'refused: the answer is for another request (its challenge or origin differs)';
        h.resolve(credential(answer, answer.response.clientExtensionResults || {}));
        return 'answered';
      },
      cancel() {
        if (!held)
          return 'no passkey request is waiting';
        held.reject(notAllowed(TIMED_OUT));
        return 'canceled';
      },
    }),
  });
})();
