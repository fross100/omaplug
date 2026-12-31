const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const root = path.join(__dirname, '..');
const panel = fs.readFileSync(path.join(root, 'Panel.qml'), 'utf8');
const row = fs.readFileSync(path.join(root, 'panel/plugin/Row.qml'), 'utf8');
const updates = fs.readFileSync(path.join(root, 'panel/updates/Page.qml'), 'utf8');
const shortcutsPage = fs.readFileSync(path.join(root, 'panel/shortcuts/Page.qml'), 'utf8');

function loadFunction(context, source, name) {
  const start = source.indexOf('  function ' + name + '(');
  assert.notEqual(start, -1, 'missing function ' + name);
  const end = source.indexOf('\n  }', start) + 4;
  vm.runInContext(source.slice(start, end), context);
}

// A refresh requested while a list/config/metadata process is still running
// must be queued and replayed once the pipeline goes idle, never dropped.
{
  const context = vm.createContext({ console });
  context.root = context;
  context.refreshQueued = false;
  context.pluginListProcess = { running: false, command: [] };
  context.pluginConfigProcess = { running: false, command: [] };
  context.pluginManifestProcess = { running: false };
  loadFunction(context, panel, 'refreshPlugins');
  loadFunction(context, panel, 'runQueuedRefresh');

  context.refreshPlugins();
  assert.equal(context.pluginListProcess.running, true);
  assert.equal(context.pluginConfigProcess.running, true);
  assert.deepEqual(Array.from(context.pluginListProcess.command),
    ['omarchy', 'plugin', 'list', '--json']);
  assert.deepEqual(Array.from(context.pluginConfigProcess.command),
    ['omarchy-shell', 'shell', 'listShellConfig']);
  assert.equal(context.refreshQueued, false);

  context.refreshPlugins();
  assert.equal(context.refreshQueued, true);

  context.pluginListProcess.running = false;
  context.runQueuedRefresh();
  assert.equal(context.refreshQueued, true, 'config still running');

  context.pluginConfigProcess.running = false;
  context.pluginManifestProcess.running = true;
  context.runQueuedRefresh();
  assert.equal(context.refreshQueued, true, 'metadata still running');

  context.pluginManifestProcess.running = false;
  context.pluginListProcess.command = [];
  context.pluginConfigProcess.command = [];
  context.runQueuedRefresh();
  assert.equal(context.refreshQueued, false);
  assert.equal(context.pluginListProcess.running, true);
  assert.equal(context.pluginConfigProcess.running, true);
  assert.deepEqual(Array.from(context.pluginListProcess.command),
    ['omarchy', 'plugin', 'list', '--json']);
}
console.log('refresh-queue-test: ok');

// The update stream keeps the check detail (fetch-failed, modified, ...) and
// finish fills in missing rows with a readable reason.
{
  const context = vm.createContext({ console });
  context.root = context;
  context.updateStates = {};
  context.updateDetails = {};
  context.incomingCommits = {};
  context.pluginRepos = {};
  context.pluginDirty = {};
  context.pluginStatusOk = {};
  context.pluginCommits = {};
  context.updateCheckSeen = {};
  context.updateCheckRows = [];
  context.updateCheckLineBuf = '';
  context.checkingUpdates = false;
  context.updateSummary = '';
  context.checkWatchdog = { stop() {}, restart() {} };
  loadFunction(context, panel, 'updateErrorSuffix');
  loadFunction(context, panel, 'applyUpdateCheckLine');
  loadFunction(context, panel, 'finishUpdateCheck');

  context.applyUpdateCheckLine('ERROR\tbad\thttps://example.invalid/bad.git\tfetch-failed\t');
  assert.equal(context.updateStates.bad, 'ERROR');
  assert.equal(context.updateDetails.bad, 'fetch-failed');
  assert.equal(context.pluginRepos.bad, 'https://example.invalid/bad.git');

  const commit = 'b'.repeat(40);
  const localHead = 'c'.repeat(40);
  context.applyUpdateCheckLine('UPDATE\tok\thttps://example.invalid/ok.git\tbehind\t' + commit + '\t' + localHead);
  assert.equal(context.updateStates.ok, 'UPDATE');
  assert.equal(context.updateDetails.ok, 'behind');
  assert.equal(context.incomingCommits.ok, commit);
  // Clean status and local HEAD come from this same check, replacing cached metadata.
  assert.equal(context.pluginCommits.ok, localHead);
  assert.equal(context.pluginStatusOk.ok, true);
  assert.equal(context.pluginDirty.ok, undefined);

  // A newer check reporting local changes or an unreadable status replaces
  // the old clean evidence used by the verification badge.
  const nextHead = 'd'.repeat(40);
  context.applyUpdateCheckLine('LOCAL_CHANGES\tlocal\thttps://example.invalid/local.git\tmodified\t\t' + nextHead);
  assert.equal(context.pluginCommits.local, nextHead);
  assert.equal(context.pluginDirty.local, true);
  context.applyUpdateCheckLine('CURRENT\tlocal\thttps://example.invalid/local.git\tequal\t' + nextHead + '\t' + nextHead);
  assert.equal(context.pluginDirty.local, undefined);
  assert.equal(context.pluginStatusOk.local, true);
  context.applyUpdateCheckLine('ERROR\tinspect\thttps://example.invalid/inspect.git\tinspect-failed\t\t' + nextHead);
  assert.equal(context.pluginStatusOk.inspect, false);
  assert.equal(context.pluginCommits.inspect, nextHead);

  context.applyUpdateCheckLine('CHECK\tok');
  assert.equal(context.updateStates.ok, 'CHECK');
  assert.equal(context.updateDetails.ok, 'behind', 'CHECK must not wipe the known detail');

  context.pluginCommits.missing = 'e'.repeat(40);
  context.pluginDirty.missing = false;
  context.pluginStatusOk.missing = true;
  context.pluginCommits.ok = localHead;
  context.pluginDirty.ok = false;
  context.pluginStatusOk.ok = true;
  context.updateCheckRows = [{ sourceKey: 'bad' }, { sourceKey: 'ok' }, { sourceKey: 'missing' }];
  context.updateCheckSeen = { bad: true, ok: true };
  context.finishUpdateCheck(0);
  assert.equal(context.updateStates.ok, 'ERROR');
  assert.equal(context.updateStates.missing, 'ERROR');
  assert.equal(context.updateDetails.missing, 'no-result');
  // Rows with no result lose their cached commit/dirty/status evidence.
  assert.equal(context.pluginCommits.missing, undefined);
  assert.equal(context.pluginDirty.missing, undefined);
  assert.equal(context.pluginStatusOk.missing, false);
  assert.equal(context.pluginCommits.ok, undefined);
  assert.equal(context.pluginDirty.ok, undefined);
  assert.equal(context.pluginStatusOk.ok, false);
  assert.equal(context.updateSummary, 'No updates available (4 errors)');

  // The updates page turns raw detail tokens into readable reasons.
  const pageStart = updates.indexOf('  function updateDetailText(');
  vm.runInContext(updates.slice(pageStart, updates.indexOf('\n  }', pageStart) + 4), context);
  context.updateDetails = { a: 'fetch-failed', b: 'modified', c: 'weird-token' };
  assert.equal(context.updateDetailText('a'), 'could not reach the repository');
  assert.equal(context.updateDetailText('b'), 'local changes');
  assert.equal(context.updateDetailText('c'), 'weird token');
}
console.log('update-detail-test: ok');

{
  const context = vm.createContext({ console });
  context.root = context;
  context.pluginCommits = { a: 'a'.repeat(40) };
  context.pluginDirty = { a: true };
  context.pluginStatusOk = { a: true };
  loadFunction(context, panel, 'clearPluginEvidence');
  context.clearPluginEvidence();
  assert.equal(Object.keys(context.pluginCommits).length, 0);
  assert.equal(Object.keys(context.pluginDirty).length, 0);
  assert.equal(Object.keys(context.pluginStatusOk).length, 0);
}
console.log('clear-evidence-test: ok');

// Marketplace fetch skips the re-parse once this panel has loaded the catalog.
{
  const context = vm.createContext({ console });
  context.root = context;
  context.marketplaceFetching = false;
  context.marketplaceHelperPath = '/helper';
  context.marketplaceLoaded = false;
  context.marketplaceProcess = { running: false, command: [] };
  loadFunction(context, panel, 'fetchMarketplace');
  context.fetchMarketplace();
  assert.deepEqual(Array.from(context.marketplaceProcess.command), ['/helper']);
  assert.equal(context.marketplaceProcess.running, true);

  context.marketplaceFetching = false;
  context.marketplaceLoaded = true;
  context.marketplaceProcess.running = false;
  context.marketplaceProcess.command = [];
  context.fetchMarketplace();
  assert.deepEqual(Array.from(context.marketplaceProcess.command), ['/helper', '--skip-unchanged']);
}
console.log('marketplace-skip-test: ok');

// UI invariants that are hard to exercise without the shell.
assert.match(panel, /pendingUpdateCount > 0 \? "No updates in scope" : "Up to date"/);
assert.match(row, /!localDirty/);
assert.match(row, /localStatusOk/);
assert.match(row, /statusUnknown/);
assert.match(panel, /root\.clearPluginEvidence\(\)/);
assert.match(row, /pluginRow\.modified \? "Modified"/);
assert.match(updates, /statusText\(key\)[^]*detailSuffix/);
console.log('panel-state-test: ok');

// Keyboard-shortcut tab: toolbar keyboard icon, list of eligible plugins,
// assigned vs unassigned state, and dialog reuse.
assert.match(panel, /import "panel\/shortcuts" as Shortcuts/);
assert.match(panel, /iconText: "\\uf11c"/);
assert.match(panel, /shortcutsPageOpen/);
assert.match(panel, /function refreshShortcuts\(\)/);
assert.match(panel, /shortcutListProcess/);
assert.match(panel, /readonly property var shortcutRows: root\.pluginRows\.filter/);
for (const kind of ['bar-widget', 'panel', 'overlay', 'menu']) {
  assert.ok(panel.includes('kind === "' + kind + '"'), kind);
}
assert.match(panel, /onRefreshRequested: root\.refreshShortcuts\(\)/);
assert.match(shortcutsPage, /"Unassigned"/);
assert.match(shortcutsPage, /Set shortcut/);
assert.match(shortcutsPage, /page\.shortcutRequested\(row\.modelData\.id/);
assert.match(shortcutsPage, /page\.shortcutFor\(modelData\.id\)/);
// Same filter row as the main page: source, kind and bounded-paste search.
assert.match(shortcutsPage, /label: "All plugins"/);
assert.match(shortcutsPage, /label: "Omarchy"/);
assert.match(shortcutsPage, /label: "Third-party"/);
assert.match(shortcutsPage, /placeholderText: "Search plugins…"/);
assert.match(shortcutsPage, /options: page\.kindOptions/);
assert.match(shortcutsPage, /model: page\.filteredRows/);
assert.match(shortcutsPage, /visible: page\.filteredRows\.length > 0/);
assert.match(shortcutsPage, /blocked: shortcutSearchField\.activeFocus/);
assert.match(shortcutsPage, /No plugins match your filter or search\./);
assert.match(shortcutsPage, /page\.pasteIntoField/);
console.log('shortcut-page-test: ok');

// Filter/search matching mirrors the main page and also finds assigned combos.
{
  const context = vm.createContext({});
  context.page = context;
  context.filterMode = 0;
  context.filterKind = '';
  context.shortcuts = { clock: 'SUPER + CTRL + C' };
  loadFunction(context, shortcutsPage, 'shortcutFor');
  loadFunction(context, shortcutsPage, 'rowMatchesFilter');
  const rows = [
    { id: 'clock', name: 'Clock', description: 'Time', author: 'A', kinds: 'bar-widget',
      basedOnAuthor: '', firstParty: true },
    { id: 'adna.drop', name: 'Adna Drop', description: 'Transfer files', author: 'Fross',
      kinds: 'panel, bar-widget', basedOnAuthor: 'Upstream', firstParty: false },
    { id: 'adna.over', name: 'Overlay', description: '', author: '',
      kinds: 'overlay', basedOnAuthor: '', firstParty: false }
  ];
  const ids = (query) => rows.filter(row => context.rowMatchesFilter(row, query)).map(row => row.id);
  assert.deepEqual(ids(''), ['clock', 'adna.drop', 'adna.over']);
  context.filterMode = 1;
  assert.deepEqual(ids(''), ['clock']);
  context.filterMode = 2;
  assert.deepEqual(ids(''), ['adna.drop', 'adna.over']);
  context.filterMode = 0;
  context.filterKind = 'panel';
  assert.deepEqual(ids(''), ['adna.drop']);
  context.filterKind = '';
  assert.deepEqual(ids('time'), ['clock']);
  assert.deepEqual(ids('transfer'), ['adna.drop']);
  assert.deepEqual(ids('fross'), ['adna.drop']);
  assert.deepEqual(ids('upstream'), ['adna.drop']);
  assert.deepEqual(ids('overlay'), ['adna.over']);
  assert.deepEqual(ids('super + ctrl + c'), ['clock']);
  assert.deepEqual(ids('nope'), []);
}
console.log('shortcut-filter-test: ok');

// Mismatched plugin folder -> manifest id: migrate the folder once, never loop.
{
  const context = vm.createContext({ console });
  context.root = context;
  context.migrationTried = {};
  context.migrationQueue = [];
  context.migrationRunning = false;
  context.migrateScriptPath = '/plugin/migrate-relist.py';
  context.pluginMigrateProcess = { running: false, command: [] };
  loadFunction(context, panel, 'queuePluginMigrations');
  loadFunction(context, panel, 'runNextMigration');
  const metadata = {
    'io.github.fross100.omaplug': { id: 'io.github.fross100.omaplug', repoKey: 'omaplug', firstParty: false },
    'second.plugin': { id: 'second.plugin', repoKey: 'second-folder', firstParty: false },
    'same.plugin': { id: 'same.plugin', repoKey: 'same.plugin', firstParty: false },
    'bad folder': { id: 'bad.id', repoKey: 'bad folder', firstParty: false },
    'evil.plugin': { id: 'omarchy.evil', repoKey: 'evil-folder', firstParty: false },
    'omarchy.clock': { id: 'omarchy.clock', repoKey: 'clock', firstParty: true }
  };
  context.queuePluginMigrations(metadata);
  assert.equal(context.pluginMigrateProcess.running, true);
  assert.deepEqual(Array.from(context.pluginMigrateProcess.command),
    ['python3', '/plugin/migrate-relist.py', '--from', 'omaplug', '--to', 'io.github.fross100.omaplug']);
  assert.equal(context.migrationQueue.length, 1);
  // The queued second mismatch runs after the first process exits.
  context.migrationRunning = false;
  context.pluginMigrateProcess.running = false;
  context.runNextMigration();
  assert.deepEqual(Array.from(context.pluginMigrateProcess.command),
    ['python3', '/plugin/migrate-relist.py', '--from', 'second-folder', '--to', 'second.plugin']);
  // A later metadata refresh must not retry the same failed mismatch.
  context.migrationRunning = false;
  context.pluginMigrateProcess.running = false;
  context.pluginMigrateProcess.command = [];
  context.queuePluginMigrations(metadata);
  assert.equal(context.pluginMigrateProcess.running, false);
}
console.log('migrate-folder-queue-test: ok');
assert.match(panel, /var metadata = root\.applyPluginMetadata[\s\S]*?root\.queuePluginMigrations\(metadata\)/);
assert.match(panel, /pluginMigrateProcess\.command = \["python3", root\.migrateScriptPath, "--from", next\.from, "--to", next\.to\]/);

