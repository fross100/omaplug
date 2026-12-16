const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const vm = require('node:vm');
const { execFileSync } = require('node:child_process');

const source = fs.readFileSync(path.join(__dirname, '../Panel.qml'), 'utf8');
const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'omaplug-metadata-'));
try {
  const context = vm.createContext({
    console, pluginRows: [], marketplaceMap: {},
    pluginManifestProcess: {}, scanPluginRepos() {},
    Quickshell: { env: () => temporary },
    Qt: { resolvedUrl: (name) => 'file://' + path.join(__dirname, '..', name) }
  });
  context.root = context;
  context.Presentation = vm.createContext({});
  vm.runInContext(fs.readFileSync(path.join(__dirname, '../panel/Presentation.js'), 'utf8')
    .replace(/^\.pragma library\s*/, ''), context.Presentation);
  for (const name of ['parseCommandJson', 'applyPluginList', 'applyPluginMetadata', 'mergeMarketplaceMetadata', 'applyMarketplaceCatalog', 'basedOnFields', 'pluginIconFields', 'leadingIconGlyph']) {
    const start = source.indexOf('  function ' + name + '(');
    assert.notEqual(start, -1);
    const end = source.indexOf('\n  }', start) + 4;
    vm.runInContext(source.slice(start, end), context);
  }

  const manifests = [
    ['shell/plugins/panels/clock/clock.manifest.json', 'omarchy.clock'],
    ['.config/omarchy/plugins/test plugin/manifest.json', 'test.plugin']
  ];
  for (const [relative, id] of manifests) {
    const file = path.join(temporary, relative);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, JSON.stringify({
      id,
      description: 'Installed ' + id,
      ...(id === 'test.plugin'
        ? { basedOn: { author: '  Upstream Author  ', url: 'https://github.com/upstream/repo' } }
        : {})
    }));
  }
  const catalog = JSON.stringify([
    { id: 'omarchy.clock', firstParty: true, enabled: true, kinds: ['bar-widget'] },
    { id: 'test.plugin', enabled: false, kinds: ['panel'] },
    { id: 'catalog.only', enabled: true, kinds: ['panel'] }
  ]);
  context.marketplaceMap = {
    'test.plugin': { description: 'Marketplace description' },
    'catalog.only': { description: 'Cached description' }
  };

  // Repeat to cover a refresh after the marketplace has already loaded.
  for (let refresh = 0; refresh < 2; refresh++) {
    context.applyPluginList(catalog);
    const [command, ...args] = context.pluginManifestProcess.command;
    const output = execFileSync(command, args, {
      env: { ...process.env, HOME: temporary }, encoding: 'utf8'
    });
    context.applyPluginMetadata(output);
    const rows = Object.fromEntries(context.pluginRows.map(row => [row.id, row]));
    assert.equal(rows['omarchy.clock'].description, 'Installed omarchy.clock');
    assert.equal(rows['test.plugin'].description, 'Installed test.plugin');
    assert.equal(rows['catalog.only'].description, 'Cached description');
    assert.equal(rows['test.plugin'].enabled, false);
    assert.equal(rows['omarchy.clock'].enabled, true);
    assert.equal(rows['test.plugin'].basedOnAuthor, 'Upstream Author');
    assert.equal(rows['test.plugin'].basedOnUrl, 'https://github.com/upstream/repo');
    assert.equal(rows['omarchy.clock'].basedOnUrl, '');
    // A later marketplace response must not replace installed metadata.
    context.mergeMarketplaceMetadata(context.marketplaceMap);
    assert.equal(context.pluginRows.find(row => row.id === 'test.plugin').description,
      'Installed test.plugin');
    assert.equal(context.pluginRows.find(row => row.id === 'test.plugin').basedOnAuthor,
      'Upstream Author');
  }
  console.log('plugin-metadata-test: ok');
  const page = fs.readFileSync(path.join(__dirname, '../panel/updates/Page.qml'), 'utf8');
  const start = page.indexOf('  function verificationText(');
  vm.runInContext(page.slice(start, page.indexOf('\n  }', start) + 4), context);
  context.applyMarketplaceCatalog(JSON.stringify({ plugins: [{
    id: 'listed', verificationStatus: 'unverified',
    verificationSnapshotStatus: 'verified', verificationCoverage: 'update-unverified', verificationCommit: 'a'.repeat(40)
  }] }));
  assert.equal(context.marketplaceMap.listed.snapshotStatus, 'update-unverified');
  context.updateStates = { folder: 'UPDATE' };
  context.localCommits = { folder: 'a'.repeat(40) };
  context.incomingCommits = { folder: 'b'.repeat(40) };
  context.marketplaceFetching = false;
  context.marketplaceFetchFailed = false;
  assert.equal(context.verificationText('listed', 'folder'), 'Update Unverified');
  assert.equal(context.verificationText('unlisted', 'folder'), 'Not listed');
  context.updateStates.folder = 'CURRENT';
  assert.equal(context.verificationText('listed', 'folder'), 'Update Unverified');
  context.marketplaceMap.listed.verified = true;
  assert.equal(context.verificationText('listed', 'folder'), 'Verified');
  context.localCommits.folder = 'different';
  assert.equal(context.verificationText('listed', 'folder'), 'Update Unverified');
  context.marketplaceMap.listed.verified = false;
  context.marketplaceMap.listed.snapshotStatus = '';
  assert.equal(context.verificationText('listed', 'folder'), 'Unverified');
  context.updateStates.folder = 'UPDATE';
  assert.equal(context.verificationText('listed', 'folder'), 'Unverified');
  console.log('update-verification-test: ok');
  const reviewStart = source.indexOf('  function reviewVerificationStatus(');
  vm.runInContext(source.slice(reviewStart, source.indexOf('\n  }', reviewStart) + 4), context);
  context.reviewProcess = { running: false };
  context.installReviewEntry = () => ({ verified: true, snapshotCommit: 'abc' });
  context.reviewRepository = { commit: 'abc' };
  // Install clones HEAD, so the confirmation never claims the verified snapshot.
  assert.equal(context.reviewVerificationStatus(), 'Listed · installs HEAD');
  context.reviewRepository = { commit: 'def' };
  assert.equal(context.reviewVerificationStatus(), 'Update Unverified');
  context.reviewRepository = {};
  assert.equal(context.reviewVerificationStatus(), 'Unable to check');
  context.reviewProcess.running = true;
  assert.equal(context.reviewVerificationStatus(), 'Checking…');
  context.reviewProcess.running = false;
  context.installReviewEntry = () => ({ verified: false });
  assert.equal(context.reviewVerificationStatus(), 'Unverified');
  context.installReviewEntry = () => null;
  assert.equal(context.reviewVerificationStatus(), 'Not listed on Marketplace');
  const reopenStart = source.indexOf('  function keepOpenAcrossRebuild(');
  vm.runInContext(source.slice(reopenStart, source.indexOf('\n  }', reopenStart) + 4), context);
  context.keepOpenFlagWrite = {};
  context.pluginList = { contentY: 340 };
  context.searchText = 'clock';
  context.filterMode = 0;
  context.filterKind = 'bar-widget';
  context.layoutPageOpen = true;
  context.keepOpenAcrossRebuild();
  assert.equal(context.keepOpenFlagWrite.command.at(-2), 'layout');
  assert.deepEqual(JSON.parse(context.keepOpenFlagWrite.command.at(-1)),
    { scrollY: 340, searchText: 'clock', filterMode: 0, filterKind: 'bar-widget' });
  assert.equal(context.keepOpenFlagWrite.running, true);
  context.layoutPageOpen = false;
  context.keepOpenAcrossRebuild();
  assert.equal(context.keepOpenFlagWrite.command.at(-2), 'main');
  assert.match(source, /^    keepOpenFlagRead\.running = true$/m);
  console.log('panel-reopen-test: ok');
  const settingsStart = source.indexOf('  function persistAutoCheckSetting(');
  vm.runInContext(source.slice(settingsStart, source.indexOf('\n  }', settingsStart) + 4), context);
  context.autoCheckSettingsProcess = { running: false };
  context.moduleName = 'omaplug';
  context.persistAutoCheckSetting({ autoCheckUpdates: false });
  assert.deepEqual(Array.from(context.autoCheckSettingsProcess.command),
    ['omarchy', 'bar', 'set', 'omaplug', 'autoCheckUpdates', 'false', '--json']);
  assert.equal(context.autoCheckSettingsProcess.running, true);
  context.persistAutoCheckSetting({ autoCheckIntervalHours: 3 });
  assert.equal(context.autoCheckSettingsProcess.command[4], 'autoCheckUpdates');
  context.autoCheckSettingsProcess.running = false;
  context.persistAutoCheckSetting({ autoCheckIntervalHours: 3 });
  assert.deepEqual(Array.from(context.autoCheckSettingsProcess.command),
    ['omarchy', 'bar', 'set', 'omaplug', 'autoCheckIntervalHours', '3', '--json']);
  console.log('auto-check-settings-cli-test: ok');
} finally {
  fs.rmSync(temporary, { recursive: true, force: true });
}
