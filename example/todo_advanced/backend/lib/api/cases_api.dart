import 'package:dart_frog/dart_frog.dart';
import 'package:todo_advanced_backend/api/sync_api.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/models/case_record.dart';
import 'package:todo_advanced_backend/repositories/case_record_repository.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

/// The `/{kind}` endpoints of a case kind for the signed-in caller —
/// exactly `/todos`'s, over [CaseRecord]s.
SyncApi<CaseRecord> caseApi(RequestContext context, String kind) =>
    SyncApi<CaseRecord>(
      kind: kind,
      userId: context.read<AuthenticatedUser>().id,
      repository: context.read<CaseRecords>()[kind]!,
      simulations: context.read<SimulationService>(),
      parse: (id, userId, json, now) =>
          parseCaseRecord(kind, id, userId, json, now),
      notFoundMessage: 'Record not found',
    );

/// Reads [userId]'s record of [kind] out of a request body, or throws
/// [InvalidRecord]: the server's fields are the server's, the rest is kept
/// as it came, after [validateCaseRecord].
CaseRecord parseCaseRecord(
  String kind,
  String id,
  String userId,
  Map<String, dynamic> json,
  DateTime now,
) {
  final fields = {
    for (final MapEntry(:key, :value) in json.entries)
      if (!CaseRecord.serverFields.contains(key)) key: value,
  };
  validateCaseRecord(kind, fields);
  final deviceId = json['device_id'];
  return CaseRecord(
    id: id,
    userId: userId,
    fields: fields,
    updatedAt: now,
    deviceId: deviceId is String ? deviceId : null,
  );
}

/// The checks a case kind's record must pass — only what its clients could
/// not store otherwise: a name or a title (1 to [maxTitleLength]), a page
/// that is a count, a tally whose slots are counts.
void validateCaseRecord(String kind, Map<String, dynamic> fields) {
  switch (kind) {
    case 'tags' || 'counters':
      _text(fields, 'name');
    case 'progress':
      _text(fields, 'title');
      final page = fields['page'];
      if (page != null && (page is! int || page < 0)) {
        throw const InvalidRecord('page must be a whole number, 0 or more');
      }
    case 'preferences':
      final theme = fields['theme'];
      if (theme != null && theme is! String) {
        throw const InvalidRecord('theme must be a text');
      }
  }
  if (kind == 'counters') {
    final counts = fields['counts'];
    if (counts is! Map ||
        counts.values.any((count) => count is! int || count < 0)) {
      throw const InvalidRecord(
        'counts must be an object of whole numbers, 0 or more',
      );
    }
  }
}

void _text(Map<String, dynamic> fields, String name) {
  final value = fields[name];
  if (value is! String || value.isEmpty || value.length > maxTitleLength) {
    throw InvalidRecord(
      '$name is required and must be 1-$maxTitleLength characters',
    );
  }
}
