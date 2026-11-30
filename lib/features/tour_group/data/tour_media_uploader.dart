import 'dart:async';

import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart' show Uint8List, visibleForTesting;
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/utils/app_logger.dart';

import '../domain/services/media_rules.dart';
import 'tour_media_journal.dart';

/// Legacy retry count constant retained for compatibility.
const int kUploadAttempts = 3;

/// Whether a failed send is worth repeating: the connection dropped, timed out,
/// or a gateway was briefly unavailable. Client errors and cancellations are not.
bool isRetryableUploadError(DioException e) {
  switch (e.type) {
    case DioExceptionType.connectionError:
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.sendTimeout:
    case DioExceptionType.receiveTimeout:
      return true;
    case DioExceptionType.badResponse:
      final code = e.response?.statusCode ?? 0;
      return code == 502 || code == 503 || code == 504;
    default:
      return false;
  }
}

/// A user-facing upload failure. The message is shown as-is. [statusCode] is the
/// server's answer when it refused the upload, so the caller can say why.
class TourUploadException implements Exception {
  final String message;
  final int? statusCode;
  const TourUploadException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

/// Thrown by [TourMediaUpload.finish] after [TourMediaUpload.cancel].
class TourUploadCancelled implements Exception {
  const TourUploadCancelled();
}

/// One file on its way to Firebase Storage.
///
/// The file stays in the [TourMediaJournal] until [commit] (it was saved in a
/// post or story) or until [discard] removes it.
class TourMediaUpload {
  static const Duration _maxWait = Duration(minutes: 20);

  final List<TourMediaRef> _refHolder;
  TourMediaRef get ref => _refHolder[0];

  final TourMediaJournal _journal;
  final Future<String> Function() _finishFn;
  final Stream<double> _progressStream;
  final Future<void> Function() _cancelFn;
  bool _settled = false;
  String? _uploadedUrl;

  TourMediaUpload._({
    required TourMediaRef ref,
    required TourMediaJournal journal,
    required Future<String> Function() finishFn,
    required Stream<double> progressStream,
    required Future<void> Function() cancelFn,
    List<TourMediaRef>? refHolder,
  })  : _refHolder = refHolder ?? [ref],
        _journal = journal,
        _finishFn = finishFn,
        _progressStream = progressStream,
        _cancelFn = cancelFn;

  /// Progress from 0.0 to 1.0.
  Stream<double> get progress => _progressStream;

  /// Waits for the upload and returns its URL.
  Future<String> finish() async {
    try {
      final url = await _finishFn().timeout(_maxWait);
      _uploadedUrl = url;
      return url;
    } on TourUploadCancelled {
      rethrow;
    } on TimeoutException {
      await cancel();
      throw const TourUploadException(
          'আপলোড শেষ হয়নি। ইন্টারনেট সংযোগ দেখে আবার চেষ্টা করুন।');
    } catch (e) {
      if (e is TourUploadCancelled) rethrow;
      if (e is TourUploadException) rethrow;
      throw TourUploadException(
          'আপলোড ব্যর্থ হয়েছে: $e। ইন্টারনেট সংযোগ দেখে আবার চেষ্টা করুন।');
    } finally {
      _settled = true;
    }
  }

  Future<void> cancel() => _cancelFn();

  /// Called once the post or story that uses this file is saved. The file is
  /// no longer an orphan, so the journal forgets it.
  Future<void> commit() => _journal.resolve(ref.url);

  /// Removes the file because the post or story that needed it was not saved.
  Future<void> discard() async {
    await cancel();
    await _journal.markDelete(ref);
    final target = _uploadedUrl ?? ref.url;
    final gone = await TourMediaUploader.deleteMedia(target);
    if (gone && _settled) {
      await _journal.resolve(ref.url);
    }
  }
}

class TourMediaUploader {
  static const String baseUrl = 'https://bhromon.fun';
  static const String uploadUrl = '$baseUrl/api/media/upload';
  static const String deleteBaseUrl = '$baseUrl/api/media/media';

  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 30),
      sendTimeout: const Duration(minutes: 20),
      receiveTimeout: const Duration(minutes: 5),
    ),
  );

  static Future<Options> _authorized() async {
    final user = FirebaseAuth.instance.currentUser;
    final token = await user?.getIdToken();
    final headers = <String, String>{};
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return Options(headers: headers);
  }

  static String _uploaderEmail() {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null && user.email != null && user.emailVerified) {
      return user.email!.toLowerCase();
    }
    return '${user?.uid ?? 'unknown'}@bhromon.app';
  }

  /// Compresses JPEG/PNG/WebP images above 250 KB to max 1920×1920 at quality 82
  /// before uploading. Returns the original bytes if compression fails or does
  /// not reduce size, so uploads never fail or bloat due to compression.
  @visibleForTesting
  static Future<Uint8List> compressImageIfNeeded(
    Uint8List rawBytes, {
    required String contentType,
    required String extension,
    int minBytesToCompress = 250 * 1024,
  }) async {
    if (!contentType.startsWith('image/') ||
        rawBytes.length <= minBytesToCompress) {
      return rawBytes;
    }

    final ext = extension.toLowerCase();
    final CompressFormat? format = switch (ext) {
      'jpg' || 'jpeg' => CompressFormat.jpeg,
      'png' => CompressFormat.png,
      'webp' => CompressFormat.webp,
      _ => null,
    };
    if (format == null) return rawBytes;

    try {
      final compressed = await FlutterImageCompress.compressWithList(
        rawBytes,
        minWidth: 1920,
        minHeight: 1920,
        quality: 82,
        format: format,
      );
      if (compressed.isNotEmpty && compressed.length < rawBytes.length) {
        logInfo(
          '[TourMediaUploader] Compressed $ext image: '
          '${(rawBytes.length / 1024).toStringAsFixed(0)} KB -> '
          '${(compressed.length / 1024).toStringAsFixed(0)} KB',
        );
        return compressed;
      }
    } catch (e, st) {
      logWarning('[TourMediaUploader] Image compression skipped', e, st);
    }
    return rawBytes;
  }

  /// Uploads [file] to Firebase Storage under `tours/{tourId}/{folder}/`.
  /// Size and type are checked before anything is sent.
  static Future<TourMediaUpload> start({
    required String tourId,
    required String folder,
    required XFile file,
    required String contentType,
    required String extension,
    required int maxBytes,
    TourMediaJournal? journal,
  }) async {
    final size = await file.length();
    if (size == 0) {
      throw const TourUploadException('ফাইলটি খালি। অন্য ফাইল বাছাই করুন।');
    }
    if (size > maxBytes) {
      throw TourUploadException(
          'ফাইলটি খুব বড় (${formatMegabytes(size)})। সর্বোচ্চ ${formatMegabytes(maxBytes)} হতে পারে।');
    }

    final store = journal ?? TourMediaJournal.instance;
    final objectId = const Uuid().v4().replaceAll('-', '');
    final ext = extension.toLowerCase();
    final filename = '$objectId.$ext';
    final ref = TourMediaRef(
      tourId: tourId,
      folder: folder,
      filename: filename,
    );
    final refHolder = <TourMediaRef>[ref];
    await store.recordPending(ref);

    final storageRef =
        FirebaseStorage.instance.ref().child('tours/$tourId/$folder/$filename');
    final metadata = SettableMetadata(
      contentType: contentType,
      customMetadata: {'uploadedByEmail': _uploaderEmail()},
    );

    final rawBytes = await file.readAsBytes();
    final bytes = await compressImageIfNeeded(
      rawBytes,
      contentType: contentType,
      extension: ext,
    );
    final uploadTask = storageRef.putData(bytes, metadata);

    double currentProgress = 0.0;
    var cancelled = false;
    late final StreamController<double> progressController;
    progressController = StreamController<double>.broadcast(
      onListen: () {
        if (!progressController.isClosed) {
          progressController.add(currentProgress);
        }
      },
    );

    final sub = uploadTask.snapshotEvents.listen(
      (snap) {
        if (snap.totalBytes > 0) {
          currentProgress = snap.bytesTransferred / snap.totalBytes;
          if (!progressController.isClosed) {
            progressController.add(currentProgress);
          }
        }
      },
      onError: (_) {},
    );

    Future<String> executeUpload() async {
      try {
        await uploadTask;
        if (cancelled) throw const TourUploadCancelled();
        final url = await storageRef.getDownloadURL();
        currentProgress = 1.0;
        if (!progressController.isClosed) {
          progressController.add(1.0);
        }
        return url;
      } on FirebaseException catch (e) {
        if (cancelled || e.code == 'canceled') {
          throw const TourUploadCancelled();
        }
        throw TourUploadException(
          'আপলোড ব্যর্থ হয়েছে: ${e.message ?? e.code}',
        );
      } finally {
        await sub.cancel();
        if (!progressController.isClosed) {
          await progressController.close();
        }
      }
    }

    return TourMediaUpload._(
      ref: ref,
      journal: store,
      finishFn: executeUpload,
      progressStream: progressController.stream,
      cancelFn: () async {
        cancelled = true;
        await uploadTask.cancel();
      },
      refHolder: refHolder,
    );
  }

  /// Copies a file into `tours/{tourId}/{folder}/` on Firebase Storage (for
  /// reshares) and returns its new download URL. Falls back to legacy VPS copy
  /// for older `bhromon.fun/media/` URLs.
  static Future<String> copyMedia({
    required String tourId,
    required String sourceUrl,
    required String folder,
  }) async {
    if (sourceUrl.contains('firebasestorage.googleapis.com') ||
        sourceUrl.startsWith('gs://')) {
      final srcRef = FirebaseStorage.instance.refFromURL(sourceUrl);
      final meta = await srcRef.getMetadata();
      final bytes = await srcRef.getData();
      if (bytes == null) {
        throw const TourUploadException('সার্ভার থেকে ফাইল পড়া যায়নি।');
      }
      final nameParts = srcRef.name.split('.');
      final ext = nameParts.length > 1 ? nameParts.last.toLowerCase() : 'jpg';
      final newName = '${const Uuid().v4().replaceAll('-', '')}.$ext';
      final dstRef = FirebaseStorage.instance
          .ref()
          .child('tours/$tourId/$folder/$newName');
      await dstRef.putData(
        bytes,
        SettableMetadata(
          contentType: meta.contentType ?? 'application/octet-stream',
          customMetadata: {'uploadedByEmail': _uploaderEmail()},
        ),
      );
      return dstRef.getDownloadURL();
    }

    final options = await _authorized();
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '$baseUrl/api/media/copy',
        data: {'tourId': tourId, 'folder': folder, 'sourceUrl': sourceUrl},
        options: options,
      );
      final url = response.data?['url'];
      if (url is! String || url.isEmpty) {
        throw const TourUploadException(
            'সার্ভার থেকে সঠিক ইউআরএল পাওয়া যায়নি।');
      }
      return url;
    } on DioException catch (e) {
      final msg = e.response?.data is Map
          ? (e.response!.data as Map)['detail']?.toString()
          : e.message;
      throw TourUploadException(
        'কপি করা যায়নি: ${msg ?? "নেটওয়ার্ক সমস্যা"}',
        statusCode: e.response?.statusCode,
      );
    }
  }

  /// Removes a file from Firebase Storage or legacy VPS storage.
  /// Returns true when the file is gone, including when it was never there.
  static Future<bool> deleteMedia(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return true;

    if (url.contains('firebasestorage.googleapis.com') ||
        url.startsWith('gs://')) {
      try {
        await FirebaseStorage.instance.refFromURL(url).delete();
        return true;
      } catch (e, st) {
        logWarning('[TourMediaUploader] Could not delete Firebase media ($url)',
            e, st);
        return false;
      }
    }

    if (uri.path.startsWith('/media/')) {
      // ['media', tourId, folder, filename]
      final segments = uri.pathSegments;
      if (segments.length < 4) return true;
      try {
        final options = await _authorized();
        final response = await _dio.delete<dynamic>(
          '$deleteBaseUrl/${segments[1]}/${segments[2]}/${segments[3]}',
          options: options,
        );
        return response.statusCode == 200;
      } catch (e, st) {
        logWarning('[TourMediaUploader] Could not delete media ($url)', e, st);
        return false;
      }
    }

    return true;
  }
}
