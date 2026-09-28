import 'package:docs_example/core/deferred_part.dart';
import 'package:docs_example/design/design.dart';
import 'package:flutter/widgets.dart';

/// While a part of the app downloads — the first visit to the demo, the
/// log or the design gallery on the web — the design's loading stamp at the
/// top of the window, over whatever is on screen: the page the reader is
/// leaving, or, when the app was opened at the part's URL, nothing yet.
///
/// Over every navigator, in `MaterialApp.router`'s `builder`, so it is
/// there before the site's frame is; it lets every tap through. A part that
/// does not arrive is said by the page that needed it (`PartFailedRoute`).
///
/// A download is a transient state ([AppSettled]): a part that arrives
/// within the design's delay — from the browser's cache, in a frame or two
/// — shows no stamp at all, and a stamp that shows stays the design's
/// minimum, naming the part it waited for.
final class PartLoadingStamp extends StatelessWidget {
  const new({super.key, required this.parts, required this.child});

  /// The parts to follow.
  final List<DeferredPart> parts;

  /// The app's navigators.
  final Widget child;

  static bool _downloading(String? label) => label != null;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge(parts),
    builder: (context, child) {
      final loading = parts
          .where((part) => part.state is PartLoading)
          .firstOrNull;
      return Stack(
        fit: StackFit.expand,
        children: [
          child!,
          AppSettled<String?>.quietFirst(
            value: loading?.label,
            isPending: _downloading,
            quiet: null,
            builder: (context, label) => label == null
                ? const SizedBox.shrink()
                : Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: SafeArea(
                        child: Padding(
                          padding: const .all(AppTokens.spaceMd),
                          child: Center(
                            child: Semantics(
                              liveRegion: true,
                              child: AppLoadingStamp('Loading $label'),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      );
    },
    child: child,
  );
}
