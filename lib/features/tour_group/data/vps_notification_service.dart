import 'dart:async';

/// Legacy compatibility shim for group notification triggers.
///
/// All group push notifications (channels, moments posts, comments, reactions,
/// notices, ledger expenses, and SOS alerts) are now triggered automatically on
/// Firestore writes by Firebase Cloud Functions in `asia-south1`. These methods
/// remain as no-ops so existing repository call sites do not send duplicate or
/// redundant HTTP requests to the legacy VPS.
class VpsNotificationService {
  static final VpsNotificationService _instance =
      VpsNotificationService._internal();
  factory VpsNotificationService() => _instance;
  VpsNotificationService._internal();

  Future<void> notifySos({
    required String tourId,
    required String alertId,
    required String senderName,
  }) async {}

  Future<void> notifyChannelMessage({
    required String tourId,
    required String channelId,
    required String messageId,
    required String senderName,
    String text = '',
    List<String> mentions = const [],
    List<Map<String, dynamic>> attachments = const [],
    String kind = 'text',
  }) async {}

  Future<void> notifyPost({
    required String tourId,
    required String postId,
    required String authorName,
    String caption = '',
    bool isReel = false,
    String? imageUrl,
  }) async {}

  Future<void> notifyComment({
    required String tourId,
    required String postId,
    required String commentId,
    required String commenterName,
    required String text,
    String? postAuthorEmail,
  }) async {}

  Future<void> notifyReaction({
    required String tourId,
    required String postId,
    required String reactorName,
    String reaction = 'like',
    String? postAuthorEmail,
  }) async {}

  Future<void> notifyNotice({
    required String tourId,
    required String noticeId,
    required String title,
    String body = '',
    String priority = 'normal',
  }) async {}

  Future<void> notifyLedger({
    required String tourId,
    required String expenseId,
    required String payerName,
    required String title,
    required int amountPaisa,
  }) async {}
}
