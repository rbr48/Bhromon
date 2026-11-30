import 'package:cloud_functions/cloud_functions.dart';

/// What came of an admin's reminder to the members who have not answered a notice.
enum NoticePingStatus {
  /// The reminder went out.
  sent,

  /// A reminder went out recently; [NoticePingResult.retryAfter] says how long to wait.
  tooSoon,

  /// Everyone has answered, so there is nobody to remind.
  nobodyWaiting,

  /// The notice no longer takes answers: it is archived, gone, or never asked for one.
  closed,

  /// The request failed: no connection, no permission, or a server error.
  failed,
}

/// The outcome of [NoticePingClient.ping].
class NoticePingResult {
  const NoticePingResult(
    this.status, {
    this.waiting = 0,
    this.retryAfter = Duration.zero,
  });

  final NoticePingStatus status;

  /// How many members were reminded, when [status] is [NoticePingStatus.sent].
  final int waiting;

  /// How long until the next reminder may go out, when [status] is
  /// [NoticePingStatus.tooSoon].
  final Duration retryAfter;

  /// Maps the `pingTourNotice` Cloud Function payload into a [NoticePingResult].
  static NoticePingResult fromCallableData(Object? data) {
    if (data is! Map) {
      return const NoticePingResult(NoticePingStatus.failed);
    }
    final status = data['status'];
    if (status == 'sent') {
      final waiting = data['waiting'];
      return NoticePingResult(
        NoticePingStatus.sent,
        waiting:
            waiting is int ? waiting : (waiting is num ? waiting.toInt() : 0),
      );
    }
    if (status == 'refused') {
      final reason = data['reason'];
      if (reason == 'too_soon') {
        final seconds = data['retryAfter'];
        return NoticePingResult(
          NoticePingStatus.tooSoon,
          retryAfter: Duration(
            seconds: seconds is int
                ? seconds
                : (seconds is num ? seconds.toInt() : 0),
          ),
        );
      }
      if (reason == 'nobody_waiting') {
        return const NoticePingResult(NoticePingStatus.nobodyWaiting);
      }
      if (reason == 'archived' ||
          reason == 'not_found' ||
          reason == 'no_answer_needed') {
        return const NoticePingResult(NoticePingStatus.closed);
      }
    }
    return const NoticePingResult(NoticePingStatus.failed);
  }
}

/// Asks the `pingTourNotice` Cloud Function to remind a notice's waiting
/// members now. Only an owner or admin of the group may; the server checks
/// that, and sends one reminder per notice every 30 minutes at most.
class NoticePingClient {
  NoticePingClient({FirebaseFunctions? functions})
      : _functionsOverride = functions;

  final FirebaseFunctions? _functionsOverride;

  FirebaseFunctions get _functions =>
      _functionsOverride ??
      FirebaseFunctions.instanceFor(region: 'asia-south1');

  Future<NoticePingResult> ping({
    required String tourId,
    required String noticeId,
  }) async {
    try {
      final response =
          await _functions.httpsCallable('pingTourNotice').call<dynamic>({
        'tourId': tourId,
        'noticeId': noticeId,
      });
      return NoticePingResult.fromCallableData(response.data);
    } on Exception {
      return const NoticePingResult(NoticePingStatus.failed);
    }
  }
}
