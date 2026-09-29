/// What an armed delay applies to.
///
/// Attachment downloads are a scope of their own because they tell a
/// different story: "the document behind this note takes forever" must not
/// eat the delay a scenario armed for the next sync request, and a stalled
/// sync run must not eat the one armed for a download.
enum DelayTarget {
  /// Everything except the attachment downloads: `/todos`, `/notes`, the
  /// cases' and the feature tables' kinds, `/batch` and `/health`. The
  /// default, so the scenarios written before attachments existed behave
  /// exactly as they did.
  api,

  /// Only `GET /attachments/{id}`.
  attachments;

  /// The target a request for [path] belongs to, or `null` for a path no
  /// delay ever applies to: `/ws`, `/auth/*`, `/reset` and the hooks.
  ///
  /// Used by the delay middleware, which sees paths rather than routes.
  static DelayTarget? ofPath(String path) =>
      switch (Uri(path: path).pathSegments.firstOrNull) {
        'todos' ||
        'notes' ||
        'tags' ||
        'preferences' ||
        'progress' ||
        'counters' ||
        'labels' ||
        'checklists' ||
        'checklist_items' ||
        'readings' ||
        'batch' ||
        'health' => api,
        'attachments' => attachments,
        _ => null,
      };

  /// The target called [name], or `null` when there is no such target — the
  /// caller answers `400` and names the ones that exist.
  static DelayTarget? byName(String name) => values.asNameMap()[name];
}
