// A plugin's own icon: the manifest's `icon` (one Nerd Font glyph, or an .svg
// or .png inside the plugin folder), else a conventional icon file. Runs
// plugin-metadata.sh on fixture plugins and feeds its output to the panel's
// own functions, so both halves are checked together.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const vm = require('node:vm');
const { execFileSync } = require('node:child_process');

const root = path.join(__dirname, '..');
const source = fs.readFileSync(path.join(root, 'Panel.qml'), 'utf8');
const home = fs.mkdtempSync(path.join(os.tmpdir(), 'omaplug-icons-'));
const svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 8 8"><rect width="8" height="8"/></svg>';

function plugin(id, manifest, files = {}) {
  const dir = path.join(home, '.config/omarchy/plugins', id);
  fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(path.join(dir, 'manifest.json'), JSON.stringify({ id, name: id, ...manifest }));
  for (const [name, content] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(dir, name)), { recursive: true });
    fs.writeFileSync(path.join(dir, name), content);
  }
  return dir;
}

try {
  const glyph = '󱓙';
  const declared = plugin('declared.image', { icon: 'art/logo.svg' }, { 'art/logo.svg': svg, 'icon.png': 'x' });
  const conventional = plugin('conventional', {}, { 'icon.svg': svg, 'icon.png': 'x' });
  const assets = plugin('assets.only', {}, { 'assets/icon.png': 'png' });
  plugin('glyph', { icon: glyph }, { 'icon.svg': svg });
  plugin('glyph.with.text', { icon: glyph + ' 42%' });
  plugin('emoji', { icon: '😀' });
  plugin('declared.missing', { icon: 'nope.svg' }, { 'icon.svg': svg });
  plugin('escapes', { icon: '../conventional/icon.svg' });
  plugin('absolute', { icon: path.join(conventional, 'icon.svg') });
  plugin('wrong.type', { icon: 'notes.txt' }, { 'notes.txt': 'x' });
  plugin('too.big', {}, { 'icon.svg': 'x'.repeat(262145) });
  plugin('empty', {}, { 'icon.svg': '' });
  const linked = plugin('linked', {});
  fs.symlinkSync(path.join(conventional, 'icon.svg'), path.join(linked, 'icon.svg'));
  plugin('no.icon', {});
  plugin('object.icon', { icon: { path: 'icon.svg' } }, { 'icon.svg': svg });

  const output = execFileSync('bash', [path.join(root, 'plugin-metadata.sh'), path.join(home, 'no-omarchy')], {
    env: { ...process.env, HOME: home }, encoding: 'utf8'
  });

  const context = vm.createContext({ pluginIcons: {} });
  context.root = context;
  for (const name of ['leadingIconGlyph', 'pluginIconFields', 'iconFileFor', 'iconFor', 'liveGlyphFor', 'liveGlyphForUncached']) {
    const start = source.indexOf('  function ' + name + '(');
    assert.notEqual(start, -1, name);
    vm.runInContext(source.slice(start, source.indexOf('\n  }', start) + 4), context);
  }
  context._glyphCache = {};
  for (const line of output.trim().split('\n')) {
    const item = JSON.parse(line);
    context.pluginIcons[item.id] = context.pluginIconFields(item);
  }
  const file = (id) => context.iconFileFor(id);

  assert.equal(file('declared.image'), fs.realpathSync(path.join(declared, 'art/logo.svg')));
  assert.equal(file('conventional'), fs.realpathSync(path.join(conventional, 'icon.svg')));
  assert.equal(file('assets.only'), fs.realpathSync(path.join(assets, 'assets/icon.png')));
  // A glyph is the author's choice: no file is looked for, and it wins over the built-in map.
  assert.equal(file('glyph'), '');
  assert.equal(context.iconFor('glyph'), glyph);
  // Only exactly one Nerd Font glyph is a glyph; text and emoji are not.
  assert.equal(context.iconFor('glyph.with.text'), '');
  assert.equal(context.iconFor('emoji'), '');
  // A declared icon that cannot be used is not replaced by a guess.
  assert.equal(file('declared.missing'), '');
  for (const id of ['escapes', 'absolute', 'wrong.type', 'too.big', 'empty', 'linked', 'no.icon', 'emoji'])
    assert.equal(file(id), '', id);
  // A non-string icon is ignored, so the conventional file still counts.
  assert.equal(file('object.icon'), fs.realpathSync(path.join(home, '.config/omarchy/plugins/object.icon/icon.svg')));
  // The panel re-checks the shape of whatever the helper printed.
  assert.equal(context.pluginIconFields({ iconFile: 'relative.svg' }).file, '');
  assert.equal(context.pluginIconFields({ iconFile: '/a/b.svg\n/c.svg' }).file, '');
  assert.equal(context.pluginIconFields({ iconFile: '/a/b.gif' }).file, '');
  // Plugins without an icon of their own keep the built-in map.
  assert.equal(context.iconFor('omarchy.bar'), '');
  console.log('plugin-icon-test: ok');
} finally {
  fs.rmSync(home, { recursive: true, force: true });
}
