import 'package:zenrouter/zenrouter.dart';

/// The id of a route or a layout in the app's manifest.
///
/// Every feature declares an enum of its own ids and a manifest fragment of
/// its own; the enums all implement this, which is what lets the coordinator
/// compose the fragments into one graph — and a feature's layout name the
/// shell as its parent — while no feature can name another's routes by
/// accident.
abstract interface class RouteId {}

/// The codec of a fragment whose ids are [values]: an id travels as its
/// enum name, and the composed manifest scopes it by the fragment's name.
RouteIdCodec<RouteId> routeIdCodec<E extends Enum>(List<E> values) =>
    RouteIdCodec<RouteId>(
      encode: (id) => (id as Enum).name,
      decode: (wireId) => values.byName(wireId) as RouteId,
    );
