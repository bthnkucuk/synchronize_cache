// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, implicit_dynamic_list_literal

import 'dart:io';

import 'package:dart_frog/dart_frog.dart';


import '../routes/ws.dart' as ws;
import '../routes/reset.dart' as reset;
import '../routes/health.dart' as health;
import '../routes/batch.dart' as batch;
import '../routes/todos/index.dart' as todos_index;
import '../routes/todos/[id].dart' as todos_$id;
import '../routes/tags/index.dart' as tags_index;
import '../routes/tags/[id].dart' as tags_$id;
import '../routes/socket_io/index.dart' as socket_io_index;
import '../routes/simulate/throttle.dart' as simulate_throttle;
import '../routes/simulate/state.dart' as simulate_state;
import '../routes/simulate/seed.dart' as simulate_seed;
import '../routes/simulate/reminder.dart' as simulate_reminder;
import '../routes/simulate/refuse_feed.dart' as simulate_refuse_feed;
import '../routes/simulate/purge_tombstones.dart' as simulate_purge_tombstones;
import '../routes/simulate/prioritize.dart' as simulate_prioritize;
import '../routes/simulate/poison_row.dart' as simulate_poison_row;
import '../routes/simulate/poison_conflict.dart' as simulate_poison_conflict;
import '../routes/simulate/fail_writes.dart' as simulate_fail_writes;
import '../routes/simulate/fail_lists.dart' as simulate_fail_lists;
import '../routes/simulate/fail_attachments.dart' as simulate_fail_attachments;
import '../routes/simulate/empty_page.dart' as simulate_empty_page;
import '../routes/simulate/edit_note.dart' as simulate_edit_note;
import '../routes/simulate/edit.dart' as simulate_edit;
import '../routes/simulate/delay.dart' as simulate_delay;
import '../routes/simulate/complete.dart' as simulate_complete;
import '../routes/simulate/bare_conflict.dart' as simulate_bare_conflict;
import '../routes/simulate/attach.dart' as simulate_attach;
import '../routes/readings/index.dart' as readings_index;
import '../routes/readings/[id].dart' as readings_$id;
import '../routes/progress/index.dart' as progress_index;
import '../routes/progress/[id].dart' as progress_$id;
import '../routes/preferences/index.dart' as preferences_index;
import '../routes/preferences/[id].dart' as preferences_$id;
import '../routes/notes/index.dart' as notes_index;
import '../routes/notes/[id].dart' as notes_$id;
import '../routes/labels/index.dart' as labels_index;
import '../routes/labels/[id].dart' as labels_$id;
import '../routes/counters/index.dart' as counters_index;
import '../routes/counters/[id].dart' as counters_$id;
import '../routes/checklists/index.dart' as checklists_index;
import '../routes/checklists/[id].dart' as checklists_$id;
import '../routes/checklist_items/index.dart' as checklist_items_index;
import '../routes/checklist_items/[id].dart' as checklist_items_$id;
import '../routes/auth/me.dart' as auth_me;
import '../routes/auth/logout.dart' as auth_logout;
import '../routes/auth/login.dart' as auth_login;
import '../routes/attachments/[id].dart' as attachments_$id;

import '../routes/_middleware.dart' as middleware;

void main() async {
  final address = InternetAddress.tryParse('') ?? InternetAddress.anyIPv6;
  final port = int.tryParse(Platform.environment['PORT'] ?? '49933') ?? 49933;
  hotReload(() => createServer(address, port));
}

Future<HttpServer> createServer(InternetAddress address, int port) {
  final handler = Cascade().add(buildRootHandler()).handler;
  return serve(handler, address, port);
}

Handler buildRootHandler() {
  final pipeline = const Pipeline().addMiddleware(middleware.middleware);
  final router = Router()
    ..mount('/', (context) => buildHandler()(context))
    ..mount('/todos', (context) => buildTodosHandler()(context))
    ..mount('/tags', (context) => buildTagsHandler()(context))
    ..mount('/socket_io', (context) => buildSocketIoHandler()(context))
    ..mount('/simulate', (context) => buildSimulateHandler()(context))
    ..mount('/readings', (context) => buildReadingsHandler()(context))
    ..mount('/progress', (context) => buildProgressHandler()(context))
    ..mount('/preferences', (context) => buildPreferencesHandler()(context))
    ..mount('/notes', (context) => buildNotesHandler()(context))
    ..mount('/labels', (context) => buildLabelsHandler()(context))
    ..mount('/counters', (context) => buildCountersHandler()(context))
    ..mount('/checklists', (context) => buildChecklistsHandler()(context))
    ..mount('/checklist_items', (context) => buildChecklistItemsHandler()(context))
    ..mount('/auth', (context) => buildAuthHandler()(context))
    ..mount('/attachments', (context) => buildAttachmentsHandler()(context));
  return pipeline.addHandler(router);
}

Handler buildHandler() {
  final pipeline = const Pipeline();
  final router = Router()
    ..all('/batch', (context) => batch.onRequest(context,))..all('/health', (context) => health.onRequest(context,))..all('/reset', (context) => reset.onRequest(context,))..all('/ws', (context) => ws.onRequest(context,));
  return pipeline.addHandler(router);
}

Handler buildTodosHandler() {
  final pipeline = const Pipeline();
  final router = Router()
    ..all('/<id>', (context,id,) => todos_$id.onRequest(context,id,))..all('/', (context) => todos_index.onRequest(context,));
  return pipeline.addHandler(router);
}

Handler buildTagsHandler() {
  final pipeline = const Pipeline();
  final router = Router()
    ..all('/<id>', (context,id,) => tags_$id.onRequest(context,id,))..all('/', (context) => tags_index.onRequest(context,));
  return pipeline.addHandler(router);
}

Handler buildSocketIoHandler() {
  final pipeline = const Pipeline();
  final router = Router()
    ..all('/', (context) => socket_io_index.onRequest(context,));
  return pipeline.addHandler(router);
}

Handler buildSimulateHandler() {
  final pipeline = const Pipeline();
  final router = Router()
    ..all('/attach', (context) => simulate_attach.onRequest(context,))..all('/bare_conflict', (context) => simulate_bare_conflict.onRequest(context,))..all('/complete', (context) => simulate_complete.onRequest(context,))..all('/delay', (context) => simulate_delay.onRequest(context,))..all('/edit', (context) => simulate_edit.onRequest(context,))..all('/edit_note', (context) => simulate_edit_note.onRequest(context,))..all('/empty_page', (context) => simulate_empty_page.onRequest(context,))..all('/fail_attachments', (context) => simulate_fail_attachments.onRequest(context,))..all('/fail_lists', (context) => simulate_fail_lists.onRequest(context,))..all('/fail_writes', (context) => simulate_fail_writes.onRequest(context,))..all('/poison_conflict', (context) => simulate_poison_conflict.onRequest(context,))..all('/poison_row', (context) => simulate_poison_row.onRequest(context,))..all('/prioritize', (context) => simulate_prioritize.onRequest(context,))..all('/purge_tombstones', (context) => simulate_purge_tombstones.onRequest(context,))..all('/refuse_feed', (context) => simulate_refuse_feed.onRequest(context,))..all('/reminder', (context) => simulate_reminder.onRequest(context,))..all('/seed', (context) => simulate_seed.onRequest(context,))..all('/state', (context) => simulate_state.onRequest(context,))..all('/throttle', (context) => simulate_throttle.onRequest(context,));
  return pipeline.addHandler(router);
}

Handler buildReadingsHandler() {
  final pipeline = const Pipeline();
  final router = Router()
    ..all('/<id>', (context,id,) => readings_$id.onRequest(context,id,))..all('/', (context) => readings_index.onRequest(context,));
  return pipeline.addHandler(router);
}

Handler buildProgressHandler() {
  final pipeline = const Pipeline();
  final router = Router()
    ..all('/<id>', (context,id,) => progress_$id.onRequest(context,id,))..all('/', (context) => progress_index.onRequest(context,));
  return pipeline.addHandler(router);
}

Handler buildPreferencesHandler() {
  final pipeline = const Pipeline();
  final router = Router()
    ..all('/<id>', (context,id,) => preferences_$id.onRequest(context,id,))..all('/', (context) => preferences_index.onRequest(context,));
  return pipeline.addHandler(router);
}

Handler buildNotesHandler() {
  final pipeline = const Pipeline();
  final router = Router()
    ..all('/<id>', (context,id,) => notes_$id.onRequest(context,id,))..all('/', (context) => notes_index.onRequest(context,));
  return pipeline.addHandler(router);
}

Handler buildLabelsHandler() {
  final pipeline = const Pipeline();
  final router = Router()
    ..all('/<id>', (context,id,) => labels_$id.onRequest(context,id,))..all('/', (context) => labels_index.onRequest(context,));
  return pipeline.addHandler(router);
}

Handler buildCountersHandler() {
  final pipeline = const Pipeline();
  final router = Router()
    ..all('/<id>', (context,id,) => counters_$id.onRequest(context,id,))..all('/', (context) => counters_index.onRequest(context,));
  return pipeline.addHandler(router);
}

Handler buildChecklistsHandler() {
  final pipeline = const Pipeline();
  final router = Router()
    ..all('/<id>', (context,id,) => checklists_$id.onRequest(context,id,))..all('/', (context) => checklists_index.onRequest(context,));
  return pipeline.addHandler(router);
}

Handler buildChecklistItemsHandler() {
  final pipeline = const Pipeline();
  final router = Router()
    ..all('/<id>', (context,id,) => checklist_items_$id.onRequest(context,id,))..all('/', (context) => checklist_items_index.onRequest(context,));
  return pipeline.addHandler(router);
}

Handler buildAuthHandler() {
  final pipeline = const Pipeline();
  final router = Router()
    ..all('/login', (context) => auth_login.onRequest(context,))..all('/logout', (context) => auth_logout.onRequest(context,))..all('/me', (context) => auth_me.onRequest(context,));
  return pipeline.addHandler(router);
}

Handler buildAttachmentsHandler() {
  final pipeline = const Pipeline();
  final router = Router()
    ..all('/<id>', (context,id,) => attachments_$id.onRequest(context,id,));
  return pipeline.addHandler(router);
}

