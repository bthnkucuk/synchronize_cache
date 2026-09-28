import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/features/session/model/user_names.dart';
import 'package:flutter/widgets.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// A name field, checked the way the backend checks names — the sign-in's
/// "Another name" and the "Sign in as" sheet. Its state is what is wrong
/// with the name, or `null`.
///
/// The field's controller lives here, owned by the view's
/// `BlocSignalProvider`, which closes it with the view: the view stays
/// stateless (ire keeps such state in signals made in `build`; a provider is
/// the bloc_signals way).
final class UserNameFieldCubit extends CubitSignal<String?> {
  new()
    : super(
        initialState: null,
        options: const SignalOptions(name: 'UserNameFieldCubit'),
      );

  /// The field's controller.
  final controller = TextEditingController();

  /// Whether [name] is one the backend takes; says what is wrong when it is
  /// not, and nothing when it is.
  bool check(String name) {
    final valid = normalizeUserName(name) != null;
    emit(valid ? null : 'A user name is $userNameRule.');
    return valid;
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    controller.dispose();
    await super.close();
  }
}
