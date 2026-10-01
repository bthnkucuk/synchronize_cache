import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/features/session/data/auth_client.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show DatabaseOwnerException;

/// Why the session is not what was asked for — carried in `SessionState`
/// and shown on the sign-in, where it happened (ire: a `Message?` in state
/// for a message the screen renders inline).
sealed class SessionFailure extends Message {
  const new(super.localized, {super.message, super.code});
}

/// A sign-in the backend refused, or that did not get through.
final class SignInFailure extends SessionFailure {
  new(String userId, Object error)
    : super(
        switch (error) {
          // The server's own words, meant for the person signing in.
          AuthRefused(:final message) => message,
          // This device's database for them was first used by somebody
          // else: it is not opened (the library's owner check).
          DatabaseOwnerException(:final owner) =>
            "This device's data for $userId belongs to $owner, so it was "
                'not opened.',
          _ =>
            'Signing $userId in did not work: the server could not be '
                'reached, or this device could not open their data.',
        },
        message: '$error',
        code: 'sign-in-failed',
      );
}

/// Who was signed in when the app last ran could not be read; [details] is
/// what went wrong, for the log.
final class RestoreFailure extends SessionFailure {
  const new(String details)
    : super(
        'Who was signed in on this device could not be read.',
        message: details,
        code: 'restore-failed',
      );
}
