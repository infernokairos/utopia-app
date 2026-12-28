import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

@immutable
class EmailSendResult {
  const EmailSendResult({
    required this.success,
    this.statusCode,
    this.errorMessage,
  });

  final bool success;
  final int? statusCode;
  final String? errorMessage;
}

class EmailService {
  static final EmailService _instance = EmailService._internal();
  factory EmailService() => _instance;
  EmailService._internal();

  static const String developerEmail = 'johnmosesg150@gmail.com';
  static const String _cloudMailEndpoint =
      'https://us-central1-utopia-app-33cf8.cloudfunctions.net/moderatorApi';
  static const String _serviceId = 'service_u0i4ddk';
  static const String _templateId = 'template_e9wgr9l';
  static const String _publicKey = 'zlrx3k4uIk-LoSc1Q';
  static const Duration _timeout = Duration(seconds: 15);

  @visibleForTesting
  static http.Client? debugHttpClientOverride;

  @visibleForTesting
  static Future<String?> Function()? debugIdTokenOverride;

  @visibleForTesting
  static Future<bool> Function(Uri uri)? debugMailLauncherOverride;

  static String _safeUserName(String raw) {
    final trimmed = raw.trim();
    return trimmed.isEmpty ? 'Student' : trimmed;
  }

  static String _safeUserEmail(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || !trimmed.contains('@')) {
      return 'noreply@utopia.app';
    }
    return trimmed;
  }

  Future<String?> _readFirebaseIdToken() async {
    final override = debugIdTokenOverride;
    if (override != null) {
      return override();
    }
    try {
      if (Firebase.apps.isEmpty) return null;
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return null;
      return await user.getIdToken().timeout(const Duration(seconds: 5));
    } catch (_) {
      return null;
    }
  }

  /// Sends an issue/support report email silently from inside the app.
  ///
  /// Uses the backend Resend Cloud Function when signed in, and falls back
  /// to EmailJS if needed.
  Future<EmailSendResult> sendIssueReportDetailed({
    required String userName,
    required String userEmail,
    required String title,
    required String description,
    required String imageUrls,
  }) async {
    final cleanName = _safeUserName(userName);
    final cleanEmail = _safeUserEmail(userEmail);
    final cleanTitle =
        title.trim().isEmpty ? 'UTOPIA Issue Report' : title.trim();
    final cleanDesc = description.trim();
    final cleanImgs = imageUrls.trim().isNotEmpty
        ? imageUrls.trim()
        : 'No images uploaded.';

    final client = debugHttpClientOverride ?? http.Client();
    final shouldClose = debugHttpClientOverride == null;

    EmailSendResult? cloudFailure;

    try {
      final idToken = await _readFirebaseIdToken();
      if (idToken != null && idToken.isNotEmpty) {
        try {
          final cloudRes = await client
              .post(
                Uri.parse(_cloudMailEndpoint),
                headers: {
                  'Authorization': 'Bearer $idToken',
                  'Content-Type': 'application/json',
                },
                body: jsonEncode({
                  'action': 'send_support_email',
                  'userName': cleanName,
                  'userEmail': cleanEmail,
                  'title': cleanTitle,
                  'description': cleanDesc,
                  'imageUrls': cleanImgs,
                }),
              )
              .timeout(_timeout);

          if (cloudRes.statusCode >= 200 && cloudRes.statusCode < 300) {
            Map<String, dynamic>? decoded;
            try {
              final raw = jsonDecode(cloudRes.body);
              if (raw is Map<String, dynamic>) decoded = raw;
            } catch (_) {}
            if (decoded == null || decoded['ok'] == true) {
              debugPrint('EmailService: Email sent via Cloud Function');
              return EmailSendResult(
                success: true,
                statusCode: cloudRes.statusCode,
              );
            }
            cloudFailure = EmailSendResult(
              success: false,
              statusCode: cloudRes.statusCode,
              errorMessage:
                  (decoded['error'] ?? 'Cloud mail failed').toString(),
            );
          } else {
            String msg = 'HTTP ${cloudRes.statusCode}';
            try {
              final raw = jsonDecode(cloudRes.body);
              if (raw is Map && raw['error'] != null) {
                msg = raw['error'].toString();
              }
            } catch (_) {}
            cloudFailure = EmailSendResult(
              success: false,
              statusCode: cloudRes.statusCode,
              errorMessage: msg,
            );
          }
        } catch (e) {
          cloudFailure = EmailSendResult(
            success: false,
            errorMessage: e.toString(),
          );
        }
        debugPrint(
          'EmailService: Cloud Function mail failed (${cloudFailure.errorMessage}); trying EmailJS fallback...',
        );
      }

      // Secondary fallback: EmailJS
      final url = Uri.parse('https://api.emailjs.com/api/v1.0/email/send');
      final response = await client
          .post(
            url,
            headers: const {
              'Content-Type': 'application/json',
              'origin': 'localhost',
            },
            body: jsonEncode({
              'service_id': _serviceId,
              'template_id': _templateId,
              'user_id': _publicKey,
              'template_params': {
                'user_name': cleanName,
                'user_email': cleanEmail,
                'issue_title': cleanTitle,
                'issue_description': cleanDesc,
                'image_urls': cleanImgs,
              },
            }),
          )
          .timeout(_timeout);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        debugPrint('EmailService: Email sent successfully via EmailJS');
        return EmailSendResult(
          success: true,
          statusCode: response.statusCode,
        );
      }

      final bodySnippet = response.body.trim();
      final emailJsReason = bodySnippet.isNotEmpty
          ? 'HTTP ${response.statusCode}: $bodySnippet'
          : 'HTTP ${response.statusCode}';
      debugPrint('EmailService: Failed to send email ($emailJsReason)');
      return EmailSendResult(
        success: false,
        statusCode: cloudFailure?.statusCode ?? response.statusCode,
        errorMessage: cloudFailure?.errorMessage ?? emailJsReason,
      );
    } on TimeoutException {
      debugPrint('EmailService: Request timed out');
      return EmailSendResult(
        success: false,
        errorMessage: cloudFailure?.errorMessage ?? 'Request timed out',
      );
    } catch (e) {
      debugPrint('EmailService: Error sending email: $e');
      return EmailSendResult(
        success: false,
        errorMessage: cloudFailure?.errorMessage ?? e.toString(),
      );
    } finally {
      if (shouldClose) {
        client.close();
      }
    }
  }

  /// Sends an issue report email from inside the app.
  Future<bool> sendIssueReport({
    required String userName,
    required String userEmail,
    required String title,
    required String description,
    required String imageUrls,
  }) async {
    final result = await sendIssueReportDetailed(
      userName: userName,
      userEmail: userEmail,
      title: title,
      description: description,
      imageUrls: imageUrls,
    );
    return result.success;
  }

  /// Opens the device's default email app pre-filled to [developerEmail].
  Future<bool> openMailApp({
    required String subject,
    required String body,
    String toEmail = developerEmail,
  }) async {
    final uri = Uri(
      scheme: 'mailto',
      path: toEmail,
      query:
          'subject=${Uri.encodeComponent(subject)}&body=${Uri.encodeComponent(body)}',
    );
    final override = debugMailLauncherOverride;
    if (override != null) {
      return override(uri);
    }
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (launched) return true;
      return await launchUrl(uri);
    } catch (e) {
      debugPrint('EmailService: Failed to open mail app: $e');
      return false;
    }
  }
}
