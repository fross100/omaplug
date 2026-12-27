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
  for (const name of ['parseCommandJson', 'applyPluginList', 'applyPluginMetadata', 'clearPluginEvidence', 'mergeMarketplaceMetadata', 'applyMarketplaceCatalog', 'basedOnFields', 'pluginIconFields', 'leadingIconGlyph']) {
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
  // Hostile/huge manifests, truncated fields, and git state in one fixture set.
  const hostileDir = path.join(temporary, '.config/omarchy/plugins/hostile.plugin');
  fs.mkdirSync(hostileDir, { recursive: true });
  fs.writeFileSync(path.join(hostileDir, 'manifest.json'), JSON.stringify({
    id: 'hostile.plugin', name: 'n'.repeat(300), version: 'v'.repeat(100),
    author: 'a'.repeat(300), description: 'd'.repeat(5000),
    kinds: ['k'.repeat(100)], basedOn: { author: 'b'.repeat(300), url: 'https://github.com/' + 'u'.repeat(600) }
  }));
  const hugeDir = path.join(temporary, '.config/omarchy/plugins/huge.plugin');
  fs.mkdirSync(hugeDir, { recursive: true });
  fs.writeFileSync(path.join(hugeDir, 'manifest.json'),
    JSON.stringify({ id: 'huge.plugin', description: 'x'.repeat(1048577) }));
  const gitDir = path.join(temporary, '.config/omarchy/plugins/git.plugin');
  fs.mkdirSync(gitDir, { recursive: true });
  const gitEnv = { ...process.env, HOME: temporary };
  const git = (...args) => execFileSync('git', ['-c', 'core.hooksPath=/dev/null',
    '-c', 'commit.gpgsign=false', '-C', gitDir, ...args], { env: gitEnv, encoding: 'utf8' }).trim();
  git('init', '-q', '-b', 'main');
  git('config', 'user.name', 'Omaplug Tests');
  git('config', 'user.email', 'omaplug-tests@example.invalid');
  fs.writeFileSync(path.join(gitDir, 'manifest.json'), JSON.stringify({ id: 'git.plugin' }));
  git('add', 'manifest.json');
  git('commit', '-qm', 'initial');
  const gitCommit = git('rev-parse', 'HEAD');
  fs.appendFileSync(path.join(gitDir, 'manifest.json'), '\n');

  // A relisted plugin can live in a folder named by its previous id.
  const legacyDir = path.join(temporary, '.config/omarchy/plugins/legacy-folder');
  fs.mkdirSync(legacyDir, { recursive: true });
  const legacyGit = (...args) => execFileSync('git', ['-c', 'core.hooksPath=/dev/null',
    '-c', 'commit.gpgsign=false', '-C', legacyDir, ...args], { env: gitEnv, encoding: 'utf8' }).trim();
  legacyGit('init', '-q', '-b', 'main');
  legacyGit('config', 'user.name', 'Omaplug Tests');
  legacyGit('config', 'user.email', 'omaplug-tests@example.invalid');
  fs.writeFileSync(path.join(legacyDir, 'manifest.json'), JSON.stringify({ id: 'legacy.plugin' }));
  legacyGit('add', 'manifest.json');
  legacyGit('commit', '-qm', 'initial');
  legacyGit('remote', 'add', 'origin', 'https://github.com/example/legacy.git');
  const legacyCommit = legacyGit('rev-parse', 'HEAD');
  // A checkout-local core.fsmonitor must never run during the metadata scan.
  const fsmonitorMarker = path.join(temporary, 'legacy-fsmonitor-ran');
  legacyGit('config', 'core.fsmonitor', 'touch ' + fsmonitorMarker);

  // A symlinked local checkout is listed for metadata, but its Git state is
  // not inspected (the update checker already treats symlinks as local).
  const linkedTarget = path.join(temporary, 'dev-linked');
  fs.mkdirSync(linkedTarget, { recursive: true });
  const linkedGit = (...args) => execFileSync('git', ['-c', 'core.hooksPath=/dev/null',
    '-c', 'commit.gpgsign=false', '-C', linkedTarget, ...args], { env: gitEnv, encoding: 'utf8' }).trim();
  linkedGit('init', '-q', '-b', 'main');
  linkedGit('config', 'user.name', 'Omaplug Tests');
  linkedGit('config', 'user.email', 'omaplug-tests@example.invalid');
  fs.writeFileSync(path.join(linkedTarget, 'manifest.json'), JSON.stringify({ id: 'linked.plugin' }));
  linkedGit('add', 'manifest.json');
  linkedGit('commit', '-qm', 'initial');
  linkedGit('remote', 'add', 'origin', 'https://github.com/example/linked.git');
  fs.symlinkSync(linkedTarget, path.join(temporary, '.config/omarchy/plugins/linked-folder'), 'dir');

  const catalog = JSON.stringify([
    { id: 'omarchy.clock', firstParty: true, enabled: true, kinds: ['bar-widget'] },
    { id: 'test.plugin', enabled: false, kinds: ['panel'] },
    { id: 'git.plugin', enabled: false, kinds: ['panel'] },
    { id: 'legacy.plugin', enabled: false, kinds: ['panel'] },
    { id: 'linked.plugin', enabled: false, kinds: ['panel'] },
    { id: 'catalog.only', enabled: true, kinds: ['panel'] }
  ]);
  context.marketplaceMap = {
    'test.plugin': { description: 'Marketplace description' },
    'catalog.only': { description: 'Cached description' }
  };

  // Repeat to cover a refresh after the marketplace has already loaded.
  let lastOutput = '';
  for (let refresh = 0; refresh < 2; refresh++) {
    context.applyPluginList(catalog);
    const [command, ...args] = context.pluginManifestProcess.command;
    const output = execFileSync(command, args, {
      env: { ...process.env, HOME: temporary }, encoding: 'utf8'
    });
    lastOutput = output;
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
  const metadataById = Object.fromEntries(lastOutput.trim().split('\n')
    .map(line => JSON.parse(line)).map(item => [item.id, item]));
  assert.equal(metadataById['hostile.plugin'].name.length, 128);
  assert.equal(metadataById['hostile.plugin'].version.length, 64);
  assert.equal(metadataById['hostile.plugin'].author.length, 128);
  assert.equal(metadataById['hostile.plugin'].description.length, 2048);
  assert.equal(metadataById['hostile.plugin'].kinds[0].length, 64);
  assert.equal(metadataById['hostile.plugin'].basedOn.author.length, 128);
  assert.equal(metadataById['hostile.plugin'].basedOn.url.length, 512);
  assert.equal(metadataById['huge.plugin'], undefined);
  assert.equal(metadataById['git.plugin'].commit, gitCommit);
  assert.equal(metadataById['git.plugin'].dirty, true);
  assert.equal(metadataById['git.plugin'].statusOk, true);
  assert.equal(context.pluginCommits['git.plugin'], gitCommit);
  assert.equal(context.pluginDirty['git.plugin'], true);
  assert.equal(context.pluginStatusOk['git.plugin'], true);
  assert.equal(context.pluginRepos['git.plugin'], undefined);
  // Folder-keyed repo/update data still attaches to the manifest-id row.
  assert.equal(metadataById['legacy.plugin'].repoKey, 'legacy-folder');
  assert.equal(metadataById['legacy.plugin'].repoUrl, 'https://github.com/example/legacy.git');
  assert.equal(metadataById['legacy.plugin'].statusOk, true);
  assert.equal(context.pluginCommits['legacy-folder'], legacyCommit);
  assert.equal(context.pluginRepos['legacy-folder'], 'https://github.com/example/legacy.git');
  assert.equal(context.pluginStatusOk['legacy-folder'], true);
  assert.equal(fs.existsSync(fsmonitorMarker), false,
    'plugin metadata scan ran checkout-configured core.fsmonitor');
  const legacyRow = context.pluginRows.find(row => row.id === 'legacy.plugin');
  assert.equal(legacyRow.sourceKey, 'legacy-folder');
  assert.equal(context.pluginCommits[legacyRow.sourceKey], legacyCommit);
  assert.equal(context.pluginRepos[legacyRow.sourceKey], 'https://github.com/example/legacy.git');
  assert.equal(context.pluginRows.find(row => row.id === 'test.plugin').sourceKey, 'test plugin');
  // Symlinked checkouts still list their manifest data, without Git probing.
  assert.equal(metadataById['linked.plugin'].repoKey, 'linked-folder');
  assert.equal(metadataById['linked.plugin'].repoUrl, '');
  assert.equal(metadataById['linked.plugin'].commit, '');
  assert.equal(metadataById['linked.plugin'].dirty, false);
  assert.equal(metadataById['linked.plugin'].statusOk, false);
  assert.equal(context.pluginRepos['linked-folder'], undefined);
  assert.equal(context.pluginCommits['linked-folder'], undefined);
  assert.equal(context.pluginStatusOk['linked-folder'], undefined);
  assert.equal(context.pluginRows.find(row => row.id === 'linked.plugin').sourceKey, 'linked-folder');
  context.clearPluginEvidence();
  assert.equal(Object.keys(context.pluginCommits).length, 0);
  assert.equal(Object.keys(context.pluginDirty).length, 0);
  assert.equal(Object.keys(context.pluginStatusOk).length, 0);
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
  context.updateDetails = {};
  assert.equal(context.verificationText('listed', 'folder'), 'Update Unverified');
  assert.equal(context.verificationText('unlisted', 'folder'), 'Not listed');
  context.updateStates.folder = 'CURRENT';
  assert.equal(context.verificationText('listed', 'folder'), 'Update Unverified');
  context.marketplaceMap.listed.verified = true;
  context.localStatusOk = { folder: true };
  assert.equal(context.verificationText('listed', 'folder'), 'Verified');
  // A failed status inspection is not a clean checkout.
  context.localStatusOk = {};
  assert.equal(context.verificationText('listed', 'folder'), 'Unverified');
  context.localStatusOk = { folder: true };
  context.localDirty = { folder: true };
  assert.equal(context.verificationText('listed', 'folder'), 'Modified');
  context.localDirty = {};
  // A newer update check reporting local changes overrides cached metadata.
  context.updateStates.folder = 'LOCAL_CHANGES';
  assert.equal(context.verificationText('listed', 'folder'), 'Modified');
  context.updateStates.folder = 'ERROR';
  context.updateDetails = { folder: 'inspect-failed' };
  assert.equal(context.verificationText('listed', 'folder'), 'Unverified');
  context.updateDetails = {};
  context.updateStates.folder = 'CURRENT';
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

  // Git HEAD can be read while git status fails; that must not look clean.
  const realGit = execFileSync('bash', ['-c', 'command -v git'], { encoding: 'utf8' }).trim();
  const fakeBin = path.join(temporary, 'fakebin');
  fs.mkdirSync(fakeBin, { recursive: true });
  fs.writeFileSync(path.join(fakeBin, 'git'), '#!/bin/bash\n' +
    'for a in "$@"; do\n  if [[ $a == status ]]; then exit 1; fi\ndone\n' +
    'exec ' + JSON.stringify(realGit) + ' "$@"\n', { mode: 0o755 });
  const failedOutput = execFileSync('python3', [path.join(__dirname, '..', 'plugin-metadata.py'), '/nonexistent'], {
    env: { ...process.env, HOME: temporary, PATH: fakeBin + ':' + process.env.PATH },
    encoding: 'utf8'
  });
  const failedMeta = Object.fromEntries(failedOutput.trim().split('\n')
    .map(line => JSON.parse(line)).map(item => [item.id, item]));
  assert.equal(failedMeta['legacy.plugin'].commit, legacyCommit);
  assert.equal(failedMeta['legacy.plugin'].dirty, false);
  assert.equal(failedMeta['legacy.plugin'].statusOk, false);
  console.log('status-failure-test: ok');
} finally {
  fs.rmSync(temporary, { recursive: true, force: true });
}
