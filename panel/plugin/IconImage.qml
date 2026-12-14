import QtQuick

// A plugin's own icon image (manifest `icon` or a conventional icon.svg /
// icon.png, resolved by plugin-metadata.sh), filling its tile. Drawn only once
// it has loaded, so the glyph or initial underneath shows until then and stays
// if the file cannot be read.
Image {
  id: image

  // Absolute path, or "" for none.
  property string path: ""

  anchors.fill: parent
  visible: status === Image.Ready
  source: path === "" ? "" : "file://" + path.split("/").map(encodeURIComponent).join("/")
  // Decoded at twice the tile size at most, whatever the file declares.
  sourceSize.width: Math.ceil(width * 2)
  sourceSize.height: Math.ceil(height * 2)
  fillMode: Image.PreserveAspectFit
  asynchronous: true
  smooth: true
  mipmap: true
}
