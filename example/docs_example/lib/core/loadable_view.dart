import 'package:docs_example/core/loadable.dart';
import 'package:docs_example/design/design.dart';
import 'package:flutter/widgets.dart';

/// A [Loadable] on screen, by the design's rule of transient states
/// ([AppPending]): what is read within [AppMotion.pendingDelay] is simply
/// there; a longer read shows the loading stamp saying [label] for at least
/// [AppMotion.pendingMinimum], then cross-fades to what it read. The empty
/// state is only what a finished read found ([loaded] gets the value, empty
/// or not), never a frame on the way.
///
/// Give the widgets [loaded] builds for different states keys of their own
/// — the empty state, the list — and a list that empties fades into its
/// empty state; a failure is keyed apart already.
final class LoadableView<T> extends StatelessWidget {
  const new({
    super.key,
    required this.value,
    required this.label,
    required this.loaded,
    required this.failed,
    this.placeholder,
  });

  /// What is read, where it stands.
  final Loadable<T> value;

  /// What the loading stamp says: "Loading the todos".
  final String label;

  /// What shows the value read.
  final Widget Function(BuildContext context, T value) loaded;

  /// What says the read failed.
  final Widget Function(BuildContext context, Object error) failed;

  /// What stands in while it is read, in place of the loading stamp.
  final Widget? placeholder;

  @override
  Widget build(BuildContext context) {
    final value = this.value;
    return AppPending(
      pending: value is Loading<T>,
      label: label,
      placeholder: placeholder,
      builder: (context) => switch (value) {
        Loaded(:final value) => loaded(context, value),
        LoadFailed(:final error) => KeyedSubtree(
          key: const ValueKey<Symbol>(#failed),
          child: failed(context, error),
        ),
        // Never built: nothing is pending when the builder is called.
        Loading() => const SizedBox.shrink(),
      },
    );
  }
}
