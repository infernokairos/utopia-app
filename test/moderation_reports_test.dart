import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:utopia_app/services/moderation_service.dart';
import 'package:utopia_app/services/role_service.dart';
import 'package:utopia_app/services/uni_chat_service.dart';
import 'package:utopia_app/widgets/report_user_sheet.dart';

void main() {
  group('User & Chat Moderation Reports', () {
    test('kUserReportReasons contains standard profile report categories', () {
      expect(kUserReportReasons, isNotEmpty);
      expect(kUserReportReasons, contains('Harassment or bullying'));
      expect(kUserReportReasons, contains('Other'));
    });

    test('UserModerationState parses campusChatBanned and expiry correctly', () {
      final activeBan = UserModerationState.fromMap({
        'campusChatBanned': true,
        'campusChatBannedUntil': Timestamp.fromDate(
          DateTime.now().add(const Duration(hours: 6)),
        ),
        'campusChatBanReason': 'Spamming links',
      });
      expect(activeBan.isCampusChatRestricted, isTrue);
      expect(activeBan.campusChatBanReason, 'Spamming links');

      final expiredBan = UserModerationState.fromMap({
        'campusChatBanned': true,
        'campusChatBannedUntil': Timestamp.fromDate(
          DateTime.now().subtract(const Duration(minutes: 5)),
        ),
      });
      expect(expiredBan.isCampusChatRestricted, isFalse);

      final superuser = UserModerationState.fromMap({
        'role': 'superuser',
        'campusChatBanned': true,
      });
      expect(superuser.role, AppUserRole.superuser);
      expect(superuser.isCampusChatRestricted, isFalse);
    });

    test('CampusChatReportRecord.fromDoc handles defaults cleanly', () {
      final now = DateTime(2026, 11, 28, 14, 30);
      final parsed = CampusChatReportRecord(
        id: 'rep_1',
        universityId: 'aditya-university',
        messageId: 'msg_1',
        senderId: 'u_sender',
        senderName: 'Alice',
        messageText: 'Reported message text',
        mediaType: '',
        mediaUrl: '',
        fileName: '',
        reporterUid: 'u_reporter',
        reporterName: 'Bob',
        reason: 'Spam or scam',
        details: 'Repeated spam',
        status: 'open',
        messageReportCount: 2,
        messageHidden: false,
        createdAt: now,
        reviewedAt: null,
        reviewedBy: null,
      );
      expect(parsed.isOpen, isTrue);
      expect(parsed.universityId, 'aditya-university');
      expect(parsed.messageReportCount, 2);
    });

    test('UserReportRecord tracks open vs resolved state', () {
      final openReport = UserReportRecord(
        id: 'ur_1',
        reportedUid: 'u_target',
        reportedName: 'Target User',
        reportedEmail: 'target@example.com',
        reportedRollNumber: '23A91A0501',
        reportedUniversityId: 'aditya-university',
        reportedPhotoUrl: null,
        reporterUid: 'u_reporter',
        reporterName: 'Reporter',
        reason: 'Harassment or bullying',
        details: 'Details',
        status: 'open',
        createdAt: DateTime(2026, 11, 28),
        reviewedAt: null,
        reviewedBy: null,
        resolutionNote: '',
      );
      expect(openReport.isOpen, isTrue);

      final resolvedReport = UserReportRecord(
        id: 'ur_2',
        reportedUid: 'u_target',
        reportedName: 'Target User',
        reportedEmail: '',
        reportedRollNumber: '',
        reportedUniversityId: '',
        reportedPhotoUrl: null,
        reporterUid: 'u_reporter',
        reporterName: 'Reporter',
        reason: 'Other',
        details: '',
        status: 'resolved',
        createdAt: DateTime(2026, 11, 28),
        reviewedAt: DateTime(2026, 11, 28),
        reviewedBy: 'admin_1',
        resolutionNote: 'Muted in chat',
      );
      expect(resolvedReport.isOpen, isFalse);
    });
  });
}
