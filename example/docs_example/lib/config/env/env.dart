/// What a build is configured with: its `--dart-define`s, read once.
abstract final class Env {
  /// The backend of the demo app: the repository's demo server,
  /// `example/backend`.
  ///
  /// `--dart-define=BACKEND_URL=https://api.example.com` points a build
  /// somewhere else. Only `/app/**` talks to it — the landing page and the
  /// documentation work without any server.
  static const backendUrl = String.fromEnvironment(
    'BACKEND_URL',
    defaultValue: 'http://localhost:8080',
  );

  /// `--dart-define=DOCS_BASE_URL=https://…/assets/docs/` reads the pages
  /// from a server instead of the app bundle.
  static const docsBaseUrl = String.fromEnvironment('DOCS_BASE_URL');

  /// The device a native build pretends to be (`--dart-define=DEVICE=B`).
  /// A browser tab says it with `?device=` instead.
  static const device = String.fromEnvironment('DEVICE');

  /// Whether a debug build shows zenrouter's devtools launcher from the
  /// start (`--dart-define=ZENROUTER_DEVTOOLS=true`); Alt+Shift+Z toggles
  /// it either way.
  static const devtools = bool.fromEnvironment('ZENROUTER_DEVTOOLS');
}
