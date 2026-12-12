const OFFSCREEN = chrome.runtime.getURL('offscreen.html');
const POPUP = chrome.runtime.getURL('popup.html');
// Serialize startup, slider changes and teardown; an ended stream cannot race a new route.
let queue = Promise.resolve();
let pendingSet;
let metadata = new Map();
let badgeCount;
let revision = 0;
const revisionReady = chrome.storage.session.get('stateRevision').then(saved => {
  if (Number.isSafeInteger(saved.stateRevision) && saved.stateRevision >= 0) revision = saved.stateRevision;
});
function enqueue(operation) {
  pendingSet = undefined;
  const result = queue.then(() => operation());
  queue = result.catch(() => {});
  return result;
}
// Keep the latest value in a burst of slider events. A different tab, a stop,
// or any other queued operation is a barrier. Every caller still gets a reply.
function enqueueCommand(message) {
  if (message.action !== 'set') return enqueue(() => command(message));
  if (pendingSet && pendingSet.message.tabId === message.tabId) {
    pendingSet.message = message;
    return pendingSet.result;
  }
  const batch = { message };
  batch.result = enqueue(() => {
    if (pendingSet === batch) pendingSet = undefined;
    return command(batch.message);
  });
  pendingSet = batch;
  return batch.result;
}
async function hasOffscreen() {
  return (await chrome.runtime.getContexts({ contextTypes: ['OFFSCREEN_DOCUMENT'], documentUrls: [OFFSCREEN] })).length > 0;
}
async function audio(action, properties = {}) {
  const response = await chrome.runtime.sendMessage({ target: 'offscreen', action, ...properties });
  if (!response?.ok) throw new Error(response?.error || 'Audio processor unavailable');
  return response.routes;
}
async function ensureOffscreen() {
  if (!await hasOffscreen()) await chrome.offscreen.createDocument({
    url: 'offscreen.html', reasons: ['USER_MEDIA'],
    justification: 'Adjust and play the audio of tabs explicitly enabled by the user, locally without recording.'
  });
}
async function isCapturing(tabId) {
  const live = await chrome.tabCapture.getCapturedTabs();
  return live.some(item => item.tabId === tabId && (item.status === 'active' || item.status === 'pending'));
}
async function tabMetadata(tabId) {
  let tab;
  try { tab = await chrome.tabs.get(tabId); }
  catch {
    // A transient tabs API failure must not unmute a still-captured tab.
    if (!await isCapturing(tabId)) return null;
    return metadata.get(tabId) || { title: '', url: '' };
  }
  let url = '';
  try { url = new URL(tab.url).origin; } catch { /* Title or URL may be unavailable. */ }
  return { title: tab.title || '', url };
}
async function state(updatedRoutes) {
  // The live audio graph is authoritative, including after the worker restarts.
  // Never re-capture a tab from stale cached/session data without a new click.
  const open = updatedRoutes !== undefined || await hasOffscreen();
  const routes = updatedRoutes ?? (open ? await audio('snapshot') : []);
  // A successful command already includes the audio snapshot. Reuse its tab
  // titles until onUpdated or an explicit state request refreshes them.
  const details = await Promise.all(routes.map(({ tabId }) =>
    (updatedRoutes && metadata.get(tabId)) || tabMetadata(tabId)));
  const nextMetadata = new Map();
  const tabs = [];
  for (const [index, route] of routes.entries()) {
    if (!details[index]) {
      await audio('stop', { tabId: route.tabId });
      continue;
    }
    nextMetadata.set(route.tabId, details[index]);
    tabs.push({ ...route, ...details[index] });
  }
  if (open && !tabs.length) await chrome.offscreen.closeDocument();
  metadata = nextMetadata;
  await revisionReady;
  const snapshot = { tabs, revision: ++revision };
  // Page titles and addresses are display-only. Don't copy them to storage.
  const controlledTabs = tabs.map(({ tabId, volume, muted }) => ({ tabId, volume, muted }));
  await chrome.storage.session.set({ controlledTabs, stateRevision: revision });
  if (badgeCount !== tabs.length) {
    if (badgeCount === undefined) await chrome.action.setBadgeBackgroundColor({ color: '#3366cc' });
    await chrome.action.setBadgeText({ text: tabs.length ? String(tabs.length) : '' });
    badgeCount = tabs.length;
  }
  return snapshot;
}
async function publish(updatedRoutes) {
  const snapshot = await state(updatedRoutes);
  chrome.runtime.sendMessage({ target: 'popup', ...snapshot }).catch(() => {});
  return snapshot;
}
async function stop(tabId) {
  if (!await hasOffscreen()) return publish();
  return publish(await audio('stop', { tabId }));
}
async function command(message) {
  switch (message.action) {
    case 'state': return state();
    case 'start': {
      const [active] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
      if (!active || active.id !== message.tabId || !/^https?:\/\//.test(active.url || '')) {
        throw new Error('请在需要控制的普通网页上点击扩展 / Open the extension on the desired web page.');
      }
      await ensureOffscreen();
      const routes = await audio('snapshot');
      if (routes.some(route => route.tabId === active.id)) return publish(routes);
      let updatedRoutes;
      try {
        const streamId = await chrome.tabCapture.getMediaStreamId({ targetTabId: active.id });
        updatedRoutes = await audio('start', { tabId: active.id, streamId });
      } catch (error) {
        // No captured tabs means there is no reason to retain a hidden page.
        // Reconcile even if the popup closed before the error was delivered.
        await publish().catch(() => {});
        throw error;
      }
      return publish(updatedRoutes);
    }
    case 'set':
      return publish(await audio('set', { tabId: message.tabId, volume: message.volume, muted: message.muted }));
    case 'stop':
      return stop(message.tabId);
    default: throw new Error('Unknown command');
  }
}
chrome.runtime.onMessage.addListener((message, sender, respond) => {
  if (sender.id !== chrome.runtime.id || message?.target !== 'worker') return;
  if (message.action === 'changed' && sender.url === OFFSCREEN) {
    enqueue(publish).then(() => respond({ ok: true }), error => respond({ ok: false, error: error.message }));
    return true;
  }
  // No webpage/content-script command surface. Only the bundled popup can start capture.
  if (sender.url !== POPUP) return;
  enqueueCommand(message).then(snapshot => respond({ ok: true, ...snapshot }), error => {
    respond({ ok: false, error: error.message });
  });
  return true;
});
chrome.tabs.onRemoved.addListener(tabId => {
  enqueue(() => { if (metadata.has(tabId)) return stop(tabId); }).catch(() => {});
});
chrome.tabs.onUpdated.addListener((tabId, change) => {
  if ('title' in change || 'url' in change) enqueue(() => { if (metadata.has(tabId)) return publish(); }).catch(() => {});
});
chrome.tabCapture.onStatusChanged.addListener(info => {
  if (info.status !== 'stopped' && info.status !== 'error') return;
  enqueue(async () => {
    if (await hasOffscreen()) {
      // Recheck current state: an old stopped event must not tear down a newer capture.
      if (!await isCapturing(info.tabId)) {
        return publish(await audio('stop', { tabId: info.tabId }));
      }
    }
    await publish();
  }).catch(() => {});
});
// Wake-up reconciliation clears session entries after an offscreen crash or extension reload.
enqueue(publish).catch(() => {});
