import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import vm from 'node:vm';

const code = await readFile(new URL('../worker.js', import.meta.url), 'utf8');
function fixture({ routes = [], offscreen = true, active = 7, notifyChanges = false, missingTabs = [], initialRevision = 0, captureError = '' } = {}) {
  const listeners = {}, session = { controlledTabs: [{ tabId: 999 }], stateRevision: initialRevision }, calls = [];
  let captures = [];
  const url = path => 'chrome-extension://extension/' + path;
  const event = name => ({ addListener(fn) { listeners[name] = fn; } });
  const chrome = {
    runtime: { id: 'extension', getURL: url, onMessage: event('message'),
      getContexts: async () => offscreen ? [{}] : [],
      async sendMessage(message) {
        calls.push(message);
        if (message.target !== 'offscreen') return;
        const before = JSON.stringify(routes);
        if (message.action === 'start') routes.push({ tabId: message.tabId, volume: 1, muted: false });
        if (message.action === 'stop') routes = routes.filter(route => route.tabId !== message.tabId);
        if (message.action === 'set') {
          const route = routes.find(route => route.tabId === message.tabId);
          if (!route) return { ok: false, error: 'Missing route' };
          Object.assign(route, { volume: message.volume, muted: message.muted });
        }
        if (notifyChanges && JSON.stringify(routes) !== before) {
          listeners.message({ target: 'worker', action: 'changed' }, { id: 'extension', url: url('offscreen.html') }, () => {});
        }
        return { ok: true, routes: structuredClone(routes) };
      } },
    tabs: { onRemoved: event('removed'), onUpdated: event('updated'),
      get: async id => {
        calls.push({ getTab: id });
        if (missingTabs.includes(id)) throw new Error('Tab closed');
        return { id, title: 'Tab ' + id, url: 'https://example.com/video?private=value#fragment' };
      },
      query: async () => [{ id: active, url: 'https://example.com' }] },
    tabCapture: { onStatusChanged: event('status'), getCapturedTabs: async () => captures,
      getMediaStreamId: async options => {
        calls.push({ streamRequest: options });
        if (captureError) throw new Error(captureError);
        return 'stream';
      } },
    offscreen: { async createDocument() { offscreen = true; }, async closeDocument() { offscreen = false; } },
    storage: { session: { async get() { return { ...session }; }, async set(values) { Object.assign(session, values); } } },
    action: { async setBadgeBackgroundColor() {}, async setBadgeText() {} }
  };
  vm.runInNewContext(code, { chrome, console, URL });
  const message = (action, properties = {}, senderURL = url('popup.html')) => new Promise(resolve => {
    const handled = listeners.message({ target: 'worker', action, ...properties }, { id: 'extension', url: senderURL }, resolve);
    if (!handled) resolve(undefined);
  });
  return { message, listeners, session, calls, isOpen: () => offscreen, setCaptures(value) { captures = value; },
    endTrack(tabId) {
      routes = routes.filter(route => route.tabId !== tabId);
      return message('changed', {}, url('offscreen.html'));
    } };
}

test('worker restart discovers live routes and preserves their gain/mute without capturing again', async () => {
  const value = fixture({ routes: [{ tabId: 7, volume: 0.25, muted: true }] });
  const state = await value.message('state');
  assert.equal(state.tabs[0].volume, 0.25);
  assert.equal(state.tabs[0].muted, true);
  assert.equal(value.session.controlledTabs[0].tabId, 7);
  assert.equal(state.tabs[0].url, 'https://example.com');
  assert.equal(state.tabs[0].title, 'Tab 7');
  assert.deepEqual(Object.keys(value.session.controlledTabs[0]).sort(), ['muted', 'tabId', 'volume']);
  assert.equal(value.calls.filter(call => call.streamRequest).length, 0);
});

test('missing offscreen document clears stale session state without silent recapture', async () => {
  const value = fixture({ offscreen: false });
  const state = await value.message('state');
  assert.equal(state.tabs.length, 0);
  assert.equal(value.session.controlledTabs.length, 0);
  assert.equal(value.calls.filter(call => call.streamRequest).length, 0);
});

test('activation is restricted to popup and current tab; repeated requests are serialized', async () => {
  const value = fixture({ offscreen: false });
  assert.equal(await value.message('start', { tabId: 7 }, 'https://evil.example'), undefined);
  assert.equal((await value.message('start', { tabId: 8 })).ok, false);
  const results = await Promise.all([value.message('start', { tabId: 7 }), value.message('start', { tabId: 7 })]);
  assert.equal(results.every(result => result.ok), true);
  assert.equal(value.calls.filter(call => call.streamRequest).length, 1);
  assert.equal((await value.message('state')).tabs.length, 1);
});

test('tab close tears down only that tab; stale stopped event cannot kill a newer active capture', async () => {
  const value = fixture({ routes: [{ tabId: 7, volume: 0.25, muted: false }, { tabId: 8, volume: 1, muted: false }] });
  await value.message('state');
  value.setCaptures([{ tabId: 7, status: 'active' }]);
  value.listeners.status({ tabId: 7, status: 'stopped' });
  assert.equal((await value.message('state')).tabs.length, 2);
  value.listeners.removed(8);
  const state = await value.message('state');
  assert.equal(state.tabs.length, 1);
  assert.equal(state.tabs[0].tabId, 7);
});

test('offscreen change notifications do not deadlock the command queue or recursively publish', async () => {
  const value = fixture({ offscreen: false, notifyChanges: true });
  assert.equal((await value.message('start', { tabId: 7 })).ok, true);
  assert.equal((await value.message('set', { tabId: 7, volume: 0.4, muted: false })).ok, true);
  const result = await value.message('state');
  assert.equal(result.tabs[0].volume, 0.4);
  await new Promise(resolve => setImmediate(resolve));
  const count = value.calls.length;
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(value.calls.length, count);
  assert.ok(count < 30, 'bounded notifications, no state/changed feedback loop');
});

test('reconciliation removes a disappeared tab once and revisions survive worker restart', async () => {
  const value = fixture({ routes: [{ tabId: 7, volume: 0.4, muted: false }],
    notifyChanges: true, missingTabs: [7], initialRevision: 47 });
  const result = await value.message('state');
  assert.deepEqual(Array.from(result.tabs), []);
  assert.ok(result.revision > 47);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(value.calls.filter(call => call.action === 'stop').length, 1);
  assert.equal(value.isOpen(), false);
});

test('a failed first capture closes the unused document but a different live route survives', async () => {
  for (const routes of [[], [{ tabId: 8, muted: true, volume: .4 }]]) {
    const value = fixture({ routes, offscreen: !!routes.length, captureError: 'Permission denied' });
    const result = await value.message('start', { tabId: 7 });
    assert.equal(result.ok, false);
    assert.equal(result.error, 'Permission denied');
    assert.equal(value.isOpen(), !!routes.length);
    assert.equal(value.session.controlledTabs.length, routes.length);
    assert.equal(value.calls.some(call => call.action === 'stop'), false);
  }
});

test('a spontaneous track ending closes the document only after the last capture', async () => {
  const value = fixture({ routes: [{ tabId: 7, volume: .4, muted: false }, { tabId: 8, volume: .5, muted: true }] });
  await value.message('state');
  assert.equal((await value.endTrack(7)).ok, true);
  assert.equal(value.isOpen(), true);
  assert.equal(value.session.controlledTabs[0].tabId, 8);
  assert.equal(value.session.controlledTabs[0].muted, true);
  assert.equal((await value.endTrack(8)).ok, true);
  assert.equal(value.isOpen(), false);
  assert.equal(value.session.controlledTabs.length, 0);
});

test('a transient tab lookup failure cannot tear down a live muted capture', async () => {
  const value = fixture({ routes: [{ tabId: 7, volume: .6, muted: true }], missingTabs: [7] });
  value.setCaptures([{ tabId: 7, status: 'active' }]);
  const result = await value.message('state');
  assert.equal(result.tabs[0].muted, true);
  assert.equal(result.tabs[0].title, '');
  assert.equal(value.calls.some(call => call.action === 'stop'), false);
  assert.equal(value.isOpen(), true);
});

test('slider bursts publish the final edit once without looking up titles or fetching another snapshot', async () => {
  const value = fixture({ routes: [{ tabId: 7, volume: .6, muted: true }] });
  await value.message('state');
  value.calls.length = 0;
  const replies = await Promise.all(Array.from({ length: 75 }, (_, i) =>
    value.message('set', { tabId: 7, volume: i / 100, muted: false })));
  assert.ok(replies.every(reply => reply.ok && reply.tabs[0].volume === .74 && !reply.tabs[0].muted));
  assert.deepEqual(value.calls.map(call => call.action || call.target), ['set', 'popup']);
});

test('a queued stop, a different tab, and a new capture each separate pending edits', async () => {
  const value = fixture({ routes: [{ tabId: 7, volume: .6, muted: true }, { tabId: 8, volume: .4, muted: false }] });
  const set = (tabId, volume) => value.message('set', { tabId, volume, muted: false });
  const results = await Promise.all([
    set(7, .2), set(8, .5), set(7, .3), value.message('stop', { tabId: 7 }),
    set(7, .4), value.message('start', { tabId: 7 }), set(7, .7)
  ]);
  assert.deepEqual(results.map(reply => reply.ok), [true, true, true, true, false, true, true]);
  assert.equal(results[0].tabs[0].volume, .2);
  assert.equal(results[2].tabs[0].volume, .3);
  assert.deepEqual(Array.from(results.at(-1).tabs, tab => [tab.tabId, tab.volume]), [[8, .5], [7, .7]]);
});

test('uncontrolled tabs do not trigger audio or popup updates', async () => {
  const value = fixture({ routes: [{ tabId: 7, volume: .6, muted: true }] });
  await value.message('state');
  value.calls.length = 0;
  value.listeners.updated(42, { url: 'https://example.com' });
  value.listeners.removed(42);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(value.calls.length, 0);
  value.listeners.updated(7, { title: '' });
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(value.calls.some(call => call.getTab === 7), true);
});
