import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path_provider/path_provider.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:uuid/uuid.dart';

import '../utils/app_logger.dart';

/// Central media and file upload service for Bhromon.
///
/// Uploads and deletes media directly on Firebase Storage, while retaining
/// legacy VPS deletion support for older `bhromon.fun/media/...` URLs.
class MediaUploadService {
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

  static Future<Options> _authorizedOptions() async {
    final user = FirebaseAuth.instance.currentUser;
    final token = await user?.getIdToken();
    final headers = <String, String>{};
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return Options(headers: headers);
  }

  /// Mirrors `tourEmail()` in `storage.rules` so `tours/{tourId}/...` uploads
  /// carry the required `uploadedByEmail` custom metadata.
  static String? _currentUploaderEmail() {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return null;
    final email = user.email;
    if (email != null && email.isNotEmpty && user.emailVerified) {
      return email.toLowerCase();
    }
    return '${user.uid}@bhromon.app';
  }

  static SettableMetadata _firebaseMetadata(String contentType) {
    final uploader = _currentUploaderEmail();
    return SettableMetadata(
      contentType: contentType,
      customMetadata: uploader != null ? {'uploadedByEmail': uploader} : null,
    );
  }

  /// Maps legacy directory paths to match the security constraints in storage.rules.
  static String _mapStoragePath(String path) {
    if (path.startsWith('explorer_avatars/')) {
      final filename = path.substring('explorer_avatars/'.length);
      final parts = filename.split('_');
      if (parts.isNotEmpty) {
        final uid = parts[0];
        return 'explorer_profiles/$uid/avatar_${parts.sublist(1).join('_')}';
      }
    } else if (path.startsWith('explorer_covers/')) {
      final filename = path.substring('explorer_covers/'.length);
      final parts = filename.split('_');
      if (parts.isNotEmpty) {
        final uid = parts[0];
        return 'explorer_profiles/$uid/cover_${parts.sublist(1).join('_')}';
      }
    } else if (path.startsWith('voice_bios/')) {
      final parts = path.split('/');
      if (parts.length >= 3) {
        final uid = parts[1];
        return 'explorer_profiles/$uid/bio.m4a';
      }
    }
    return path;
  }

  static String _getContentTypeForExtension(String ext) {
    switch (ext.toLowerCase().replaceAll('.', '')) {
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      case 'gif':
        return 'image/gif';
      case 'mp4':
        return 'video/mp4';
      case 'm4a':
      case 'aac':
        return 'audio/mp4';
      case 'mp3':
        return 'audio/mpeg';
      case 'pdf':
        return 'application/pdf';
      default:
        return 'image/jpeg';
    }
  }

  /// Uploads bytes directly to Firebase Storage.
  static Future<String> _uploadBytesToFirebase({
    required List<int> bytes,
    required String path,
    String? contentType,
    void Function(double)? onProgress,
  }) async {
    final mappedPath = _mapStoragePath(path);
    final ref = FirebaseStorage.instance.ref().child(mappedPath);
    final ext = path.split('.').last.toLowerCase();
    final effectiveContentType =
        contentType ?? _getContentTypeForExtension(ext);

    final uploadTask = ref.putData(
      Uint8List.fromList(bytes),
      _firebaseMetadata(effectiveContentType),
    );

    if (onProgress != null) {
      uploadTask.snapshotEvents.listen((snap) {
        final total = snap.totalBytes;
        if (total > 0) {
          onProgress(snap.bytesTransferred / total);
        }
      });
    }

    await uploadTask;
    final downloadUrl = await ref.getDownloadURL();
    logInfo(
        'MediaUploadService uploaded bytes to Firebase Storage: $downloadUrl');
    return downloadUrl;
  }

  /// Uploads a file directly to Firebase Storage.
  static Future<String> _uploadFileToFirebase({
    required File file,
    required String path,
    void Function(double)? onProgress,
  }) async {
    final mappedPath = _mapStoragePath(path);
    final ref = FirebaseStorage.instance.ref().child(mappedPath);
    final ext = file.path.split('.').last.toLowerCase();
    final effectiveContentType = _getContentTypeForExtension(ext);

    final uploadTask = ref.putFile(
      file,
      _firebaseMetadata(effectiveContentType),
    );

    if (onProgress != null) {
      uploadTask.snapshotEvents.listen((snap) {
        final total = snap.totalBytes;
        if (total > 0) {
          onProgress(snap.bytesTransferred / total);
        }
      });
    }

    await uploadTask;
    final downloadUrl = await ref.getDownloadURL();
    logInfo(
        'MediaUploadService uploaded file to Firebase Storage: $downloadUrl');
    return downloadUrl;
  }

  /// Uploads [file] with automatic image compression to Firebase Storage.
  static Future<String> uploadFile({
    required File file,
    required String path,
    void Function(double)? onProgress,
  }) async {
    if (kIsWeb) {
      throw UnsupportedError(
          'Direct File upload is not supported on web. Use uploadBytes instead.');
    }
    if (!file.existsSync()) {
      throw FileSystemException('File does not exist at path: ${file.path}');
    }

    File fileToUpload = file;
    final extension = file.path.split('.').last.toLowerCase();
    if (extension == 'jpg' || extension == 'jpeg' || extension == 'png') {
      try {
        final tempDir = await getTemporaryDirectory();
        final targetPath =
            '${tempDir.path}/compressed_${DateTime.now().millisecondsSinceEpoch}.$extension';

        final compressedFile = await FlutterImageCompress.compressAndGetFile(
          file.absolute.path,
          targetPath,
          quality: 75,
          format: extension == 'png' ? CompressFormat.png : CompressFormat.jpeg,
        );

        if (compressedFile != null) {
          final xfile = File(compressedFile.path);
          if (xfile.lengthSync() < file.lengthSync()) {
            fileToUpload = xfile;
          }
        }
      } catch (error, stackTrace) {
        logSkipped(error, stackTrace);
      }
    }

    return _uploadFileToFirebase(
      file: fileToUpload,
      path: path,
      onProgress: onProgress,
    );
  }

  /// Uploads raw bytes (cross-platform, works on Web, Android, iOS) to Firebase Storage.
  static Future<String> uploadBytes({
    required List<int> bytes,
    required String path,
    String? contentType,
    void Function(double)? onProgress,
  }) {
    return _uploadBytesToFirebase(
      bytes: bytes,
      path: path,
      contentType: contentType,
      onProgress: onProgress,
    );
  }

  /// Uploads an [XFile] (from ImagePicker or file picker) cross-platform to Firebase Storage.
  static Future<String> uploadXFile({
    required XFile file,
    required String tourOrChatId,
    required String folder,
    void Function(double)? onProgress,
  }) async {
    final ext = file.name.split('.').last.toLowerCase();
    final uniqueName = '${const Uuid().v4().replaceAll('-', '')}.$ext';
    final storagePath = folder == 'chat_media'
        ? 'chat_attachments/$tourOrChatId/$uniqueName'
        : folder.startsWith('chat_')
            ? '$folder/$tourOrChatId/$uniqueName'
            : 'tours/$tourOrChatId/$folder/$uniqueName';

    if (kIsWeb) {
      final bytes = await file.readAsBytes();
      return _uploadBytesToFirebase(
        bytes: bytes,
        path: storagePath,
        contentType: _getContentTypeForExtension(ext),
        onProgress: onProgress,
      );
    }
    return uploadFile(
      file: File(file.path),
      path: storagePath,
      onProgress: onProgress,
    );
  }

  /// Deletes a file from Firebase Storage (or legacy VPS storage).
  static Future<void> deleteFile({required String path}) async {
    try {
      if (path.startsWith('gs://') ||
          path.contains('firebasestorage.googleapis.com') ||
          path.contains('storage.googleapis.com')) {
        await FirebaseStorage.instance.refFromURL(path).delete();
        logInfo('MediaUploadService deleted Firebase media: $path');
        return;
      }

      if (path.contains('/media/')) {
        // Legacy VPS storage URL: https://bhromon.fun/media/{tourId}/{folder}/{filename}
        final uri = Uri.tryParse(path);
        if (uri != null && uri.pathSegments.length >= 4) {
          final tourId = uri.pathSegments[1];
          final folder = uri.pathSegments[2];
          final filename = uri.pathSegments[3];
          final options = await _authorizedOptions();
          await _dio.delete<void>(
            '$deleteBaseUrl/$tourId/$folder/$filename',
            options: options,
          );
          logInfo('MediaUploadService deleted legacy VPS media: $path');
        }
      }
    } catch (e, st) {
      logWarning('MediaUploadService Delete Error (Path: $path)', e, st);
    }
  }
}
