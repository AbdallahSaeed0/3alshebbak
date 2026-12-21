import assert from 'node:assert/strict';
import { test } from 'node:test';
import { splitSetCookie } from './elcinema.js';

test("a relayed response's joined cookies split at each cookie, not inside an expiry date", () => {
  assert.deepEqual(
    splitSetCookie('_elcinema_session=abc%3D; path=/; expires=Mon, 21 Dec 2026 05:00:00 GMT; HttpOnly, lang=en; path=/'),
    ['_elcinema_session=abc%3D; path=/; expires=Mon, 21 Dec 2026 05:00:00 GMT; HttpOnly', 'lang=en; path=/'],
  );
  assert.deepEqual(splitSetCookie(''), []);
});
