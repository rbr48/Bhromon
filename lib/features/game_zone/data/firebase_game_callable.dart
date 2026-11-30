import 'package:cloud_functions/cloud_functions.dart';

/// Shared helper that invokes Bhromon's server-authoritative game Cloud
/// Functions in `asia-south1`.
class FirebaseGameCallable {
  FirebaseGameCallable({FirebaseFunctions? functions})
      : _functionsOverride = functions;

  final FirebaseFunctions? _functionsOverride;

  FirebaseFunctions get _functions =>
      _functionsOverride ??
      FirebaseFunctions.instanceFor(region: 'asia-south1');

  /// Calls the Cloud Function [name] with [payload] and returns its data.
  Future<dynamic> call(String name, Map<String, dynamic> payload) async {
    final result = await _functions.httpsCallable(name).call<dynamic>(payload);
    return result.data;
  }
}
