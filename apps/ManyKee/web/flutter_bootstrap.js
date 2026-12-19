{{flutter_js}}
{{flutter_build_config}}

// CanvasKit loads from the build's own canvaskit/ directory. Vault entries
// can be in any script, so glyphs missing from the bundled Roboto still come
// from Flutter's default fallback font host (fonts.gstatic.com), and only
// when such a character is on screen.
_flutter.loader.load({
  config: {
    canvasKitBaseUrl: "canvaskit/",
  },
});
