import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/design/design.dart';
import 'package:flutter/widgets.dart';

/// The Flutter side of a [Message]: showing it as the design's toast.
extension MessageToast on Message {
  /// Shows this message as an [AppToast] of its [importance] — with its
  /// [HasToastDetail.detail] as the second line. An empty message shows
  /// nothing.
  void showToast(BuildContext context) {
    final kind = switch (importance) {
      MessageImportance.info => AppToastKind.info,
      MessageImportance.success => AppToastKind.success,
      MessageImportance.warning => AppToastKind.warning,
      MessageImportance.error => AppToastKind.error,
      MessageImportance.empty => null,
    };
    if (kind == null) return;
    AppToast.show(
      context,
      localized,
      kind: kind,
      detail: switch (this) {
        final HasToastDetail message => message.detail,
        _ => null,
      },
    );
  }
}
