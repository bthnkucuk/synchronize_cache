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
/// that is a count, a tally whose slots are counts; a checklist item's
/// place in its checklist, a reading's number.
void validateCaseRecord(String kind, Map<String, dynamic> fields) {
  switch (kind) {
    case 'tags' || 'counters' || 'labels':
      _text(fields, 'name');
    case 'checklists':
      _text(fields, 'title');
    case 'checklist_items':
      _text(fields, 'title');
      final checklist = fields['checklist_id'];
      final position = fields['position'];
      if (checklist is! String || checklist.isEmpty) {
        throw const InvalidRecord('checklist_id is required');
      }
      if (position is! int || position < 1) {
        throw const InvalidRecord('position must be a whole number, 1 or more');
      }
    case 'readings':
      final sensor = fields['sensor'];
      final value = fields['value'];
      if (sensor is! String || sensor.isEmpty) {
        throw const InvalidRecord('sensor is required');
      }
      if (value is! num || !value.isFinite) {
        throw const InvalidRecord('value must be a number');
      }
      if (value < minReading || value > maxReading) {
        throw const InvalidRecord(
          'value must be between $minReading and $maxReading',
        );
      }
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

/// The values a reading may have: a thermometer's degrees, a hygrometer's
/// per cent — anything outside is a broken sensor, refused.
const minReading = -100;
const maxReading = 100;

void _text(Map<String, dynamic> fields, String name) {
  final value = fields[name];
  if (value is! String || value.isEmpty || value.length > maxTitleLength) {
    throw InvalidRecord(
      '$name is required and must be 1-$maxTitleLength characters',
    );
  }
}
