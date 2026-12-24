const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.join(__dirname, '..');

function blocks(source, pattern) {
  const out = [];
  for (const match of source.matchAll(pattern)) {
    const start = match.index + match[0].lastIndexOf('{');
    let depth = 0;
    let i = start;
    for (; i < source.length; i++) {
      if (source[i] === '{') depth++;
      else if (source[i] === '}' && --depth === 0) break;
    }
    assert.ok(i < source.length, `unterminated ${match[1]} block`);
    out.push({
      kind: match[1],
      line: source.slice(0, start).split('\n').length,
      body: source.slice(start, i + 1)
    });
  }
  return out;
}

function qmlFiles(dir) {
  const out = [];
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) out.push(...qmlFiles(full));
    else if (entry.name.endsWith('.qml')) out.push(full);
  }
  return out;
}

let interactive = 0;
for (const file of [path.join(root, 'Panel.qml'), ...qmlFiles(path.join(root, 'panel'))]) {
  const source = fs.readFileSync(file, 'utf8');
  for (const block of blocks(source, /\b(Button|ToggleSwitch)\s*\{/g)) {
    const where = `${path.relative(root, file)}:${block.line}`;
    const body = block.body;
    if (block.kind === 'Button') {
      assert.match(body, /\bAccessible\.name:/, `${where} button needs Accessible.name`);
      assert.match(body, /\bAccessible\.role:\s*Accessible\.Button\b/, `${where} button needs Accessible.Button role`);
      assert.match(body, /\bfocusable:\s*true\b/, `${where} button needs focusable: true`);
    } else {
      assert.match(body, /\bAccessible\.name:/, `${where} toggle needs Accessible.name`);
      assert.match(body, /\bAccessible\.role:\s*Accessible\.CheckBox\b/, `${where} toggle needs Accessible.CheckBox role`);
      assert.match(body, /\bAccessible\.checkable:\s*true\b/, `${where} toggle needs Accessible.checkable`);
      assert.match(body, /\bAccessible\.checked:/, `${where} toggle needs Accessible.checked`);
      assert.match(body, /\bactiveFocusOnTab:/, `${where} toggle needs activeFocusOnTab`);
    }
    interactive++;
  }
}
assert.ok(interactive > 20, 'expected to find the panel interactive controls');

// Removing a shortcut clears the dialog's captured combo so it shows
// "No shortcut assigned..." instead of the removed chord.
const dialog = fs.readFileSync(path.join(root, 'panel/dialogs/Shortcut.qml'), 'utf8');
assert.match(dialog, /onSavedShortcutChanged:\s*if \(savedShortcut === ""\) capturedShortcut = ""/);
assert.match(dialog, /actionRequested\("test", ""\)/);
console.log('qml-a11y-test: ok');
