{{flutter_js}}
{{flutter_build_config}}

// The app's own CanvasKit, from the build next to main.dart.js
// (build/web/canvaskit/) — never the CDN's: an offline-first demo that
// cannot start without a CDN is not one. The same as building with
// `--no-web-resources-cdn`, for every build. The fonts are bundled too
// (pubspec.yaml), the web engine's fallback family included.
_flutter.loader.load({
  config: {
    canvasKitBaseUrl: "canvaskit/",
  },
  serviceWorkerSettings: {
    serviceWorkerVersion: {{flutter_service_worker_version}},
  },
});
