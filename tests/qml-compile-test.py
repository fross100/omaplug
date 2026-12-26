"""Catch QML compilation errors that import linting can miss."""
from pathlib import Path
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
compiler = Path("/usr/lib/qt6/qmlcachegen")
if not compiler.is_file():
    compiler = shutil.which("qmlcachegen")
if not compiler:
    print("qml-compile-test: skipped (requires qmlcachegen)")
    raise SystemExit(0)

with tempfile.TemporaryDirectory(prefix="omaplug-qml-") as directory:
    files = [root / "Panel.qml", root / "BarWidget.qml", *sorted((root / "panel").rglob("*.qml"))]
    for source in files:
        output = Path(directory) / (source.name + "c")
        subprocess.run([compiler, "-o", output, source], check=True, timeout=30)
print("qml-compile-test: ok")
