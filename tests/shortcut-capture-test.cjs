const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const source = fs.readFileSync(path.join(__dirname, '../panel/dialogs/Shortcut.qml'), 'utf8');
const pressed = source.match(/Keys\.onPressed: function\(event\) \{([\s\S]*?)\n        \}\n        Keys\.onReleased/)[1];
const released = source.match(/Keys\.onReleased: function\(event\) \{([\s\S]*?)\n        \}/)[1];
const Qt = {Key_A: 65, Key_Z: 90, Key_0: 48, Key_9: 57, Key_F1: 0x1000030,
  Key_F12: 0x100003b, MetaModifier: 0x10000000, ControlModifier: 0x04000000,
  AltModifier: 0x08000000, ShiftModifier: 0x02000000, KeypadModifier: 0x20000000,
  GroupSwitchModifier: 0x40000000, NoModifier: 0, Key_Space: 32, Key_Slash: 47, Key_Question: 63};
['Escape', 'Tab', 'Backtab', 'Backspace', 'Return', 'Enter', 'Insert', 'Delete'].forEach((k, i) => Qt['Key_' + k] = 0x1000000 + i);
['Home', 'End', 'Left', 'Up', 'Right', 'Down', 'PageUp', 'PageDown'].forEach((k, i) => Qt['Key_' + k] = 0x1000010 + i);
Object.assign(Qt, {
  Key_Period: 0x2e, Key_Comma: 0x2c, Key_Minus: 0x2d, Key_Equal: 0x3d,
  Key_BracketLeft: 0x5b, Key_BracketRight: 0x5d, Key_Semicolon: 0x3b,
  Key_Apostrophe: 0x27, Key_QuoteLeft: 0x60, Key_Backslash: 0x5c,
  Key_Exclam: 0x21, Key_At: 0x40, Key_NumberSign: 0x23, Key_Dollar: 0x24,
  Key_Percent: 0x25, Key_AsciiCircum: 0x5e, Key_Ampersand: 0x26, Key_Asterisk: 0x2a,
  Key_ParenLeft: 0x28, Key_ParenRight: 0x29, Key_Underscore: 0x5f, Key_Plus: 0x2b,
  Key_BraceLeft: 0x7b, Key_BraceRight: 0x7d, Key_Bar: 0x7c, Key_Colon: 0x3a,
  Key_Quotedbl: 0x22, Key_Less: 0x3c, Key_Greater: 0x3e, Key_AsciiTilde: 0x7e
});
const saves = [];
const dialog = {running: false, capturedShortcut: '', actionRequested: (...args) => saves.push(args), closeRequested: () => saves.push(['close'])};
const context = vm.createContext({Qt, dialog, captureBox: {heldKey: 0}, shortcutInhibitor: {active: true}});
vm.runInContext(`function press(event) {${pressed}}; function release(event) {${released}}`, context);
const chord = {key: 80, modifiers: Qt.MetaModifier | Qt.ControlModifier, isAutoRepeat: false};
context.press(chord);
assert.deepEqual(saves, [['save', 'SUPER + CTRL + P']]);
context.press(chord);
assert.equal(saves.length, 1); // Holding a chord must not save repeatedly.
context.release(chord);
context.press({...chord, isAutoRepeat: true});
assert.equal(saves.length, 1);
context.shortcutInhibitor.active = false;
context.press(chord);
assert.equal(saves.length, 1); // Never save if compositor capture is unavailable.
context.shortcutInhibitor.active = true;
context.press({...chord, modifiers: 0});
assert.equal(saves.length, 1);
context.press({...chord, key: Qt.Key_F1, modifiers: Qt.AltModifier});
assert.deepEqual(saves[1], ['save', 'ALT + F1']);
context.release({key: Qt.Key_F1});
context.press({key: Qt.Key_Escape, modifiers: 0});
assert.deepEqual(saves[2], ['close']);
console.log('shortcut-capture-test: ok');

context.press({key: Qt.Key_Question, modifiers: Qt.MetaModifier});
assert.deepEqual(saves[3], ['save', 'SUPER + SHIFT + SLASH']);
context.release({key: Qt.Key_Question});

// Unshifted and shifted punctuation map to Hyprland/XKB key names.
context.press({key: Qt.Key_Period, modifiers: Qt.MetaModifier});
assert.deepEqual(saves[4], ['save', 'SUPER + PERIOD']);
context.release({key: Qt.Key_Period});
context.press({key: Qt.Key_Exclam, modifiers: Qt.MetaModifier | Qt.ShiftModifier});
assert.deepEqual(saves[5], ['save', 'SUPER + SHIFT + 1']);
context.release({key: Qt.Key_Exclam});
context.press({key: Qt.Key_Colon, modifiers: Qt.ControlModifier | Qt.AltModifier | Qt.ShiftModifier});
assert.deepEqual(saves[6], ['save', 'CTRL + ALT + SHIFT + SEMICOLON']);
context.release({key: Qt.Key_Colon});

// Feed the real process response handler a conflict, then a successful replacement.
const panel = fs.readFileSync(path.join(__dirname, '../Panel.qml'), 'utf8');
const handler = panel.match(/property Process shortcutProcess: Process \{[\s\S]*?onExited: function\(exitCode\) \{([\s\S]*?)\n    \}\n  \}/)[1];
const state = {shortcutSaved: '', shortcutPending: '', shortcutResult: ''};
const output = {text: JSON.stringify({shortcut: '', pendingShortcut: 'SUPER + SHIFT + SLASH', message: 'Already assigned to Passwords.'})};
const response = vm.createContext({root: state, shortcutOutput: output, action: 'save'});
vm.runInContext(`function exited(exitCode) {${handler}}`, response);
response.exited(0);
assert.equal(state.shortcutPending, 'SUPER + SHIFT + SLASH');
assert.equal(state.shortcutSaved, '');
response.action = 'replace';
output.text = JSON.stringify({shortcut: 'SUPER + SHIFT + SLASH', message: 'Shortcut saved.'});
response.exited(0);
assert.equal(state.shortcutPending, '');
assert.equal(state.shortcutSaved, 'SUPER + SHIFT + SLASH');
