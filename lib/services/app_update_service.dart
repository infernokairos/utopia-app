import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/m3_expressive_theme.dart';
import '../widgets/app_motion.dart';
import '../widgets/utopia_snackbar.dart';

/// Semantic version model that supports comparing versions like:
/// '4.2.0', '4.2.1', 'v4.3.0', '4.2.0+44', '4.2.0+45'
class AppVersion implements Comparable<AppVersion> {
  final List<int> parts;
  final int? buildNumber;
  final String raw;

  AppVersion({
    required this.parts,
    this.buildNumber,
    required this.raw,
  });

  factory AppVersion.parse(String versionStr) {
    final clean = versionStr.trim().replaceFirst(RegExp(r'^[vV]'), '');
    final plusSplit = clean.split('+');
    final versionPart = plusSplit[0];
    final buildPart = plusSplit.length > 1 ? int.tryParse(plusSplit[1]) : null;

    final parts = versionPart
        .split('.')
        .map((p) => int.tryParse(p.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();

    while (parts.length < 3) {
      parts.add(0);
    }

    return AppVersion(
      parts: parts,
      buildNumber: buildPart,
      raw: versionStr,
    );
  }

  @override
  int compareTo(AppVersion other) {
    final maxLen = math.max(parts.length, other.parts.length);
    for (int i = 0; i < maxLen; i++) {
      final a = i < parts.length ? parts[i] : 0;
      final b = i < other.parts.length ? other.parts[i] : 0;
      if (a != b) {
        return a.compareTo(b);
      }
    }
    if (buildNumber != null && other.buildNumber != null) {
      return buildNumber!.compareTo(other.buildNumber!);
    }
    return 0;
  }

  bool operator <(AppVersion other) => compareTo(other) < 0;
  bool operator <=(AppVersion other) => compareTo(other) <= 0;
  bool operator >(AppVersion other) => compareTo(other) > 0;
  bool operator >=(AppVersion other) => compareTo(other) >= 0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is AppVersion && compareTo(other) == 0);

  @override
  int get hashCode => parts.hashCode ^ (buildNumber?.hashCode ?? 0);

  @override
  String toString() => raw;
}

/// Parsed line item for the post-update release notes dialog.
class ReleaseFeatureLine {
  final String text;
  final bool isBullet;

  const ReleaseFeatureLine({
    required this.text,
    required this.isBullet,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ReleaseFeatureLine &&
          text == other.text &&
          isBullet == other.isBullet);

  @override
  int get hashCode => Object.hash(text, isBullet);
}

/// Metadata holding remote update configuration and current state
class UtopiaUpdateInfo {
  final String currentVersion;
  final String latestVersion;
  final String minSupportedVersion;
  final String title;
  final String message;
  final String storeUrl;
  final bool isForced;
  final bool hasUpdate;
  final bool enabled;
  final bool whatsNewEnabled;
  final String whatsNewFeatures;

  const UtopiaUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.minSupportedVersion,
    required this.title,
    required this.message,
    required this.storeUrl,
    required this.isForced,
    required this.hasUpdate,
    required this.enabled,
    this.whatsNewEnabled = true,
    this.whatsNewFeatures = '',
  });
}

class AppUpdateService {
  static const String defaultStoreUrl =
      'https://play.google.com/store/apps/details?id=com.superwave.utopia';
  static const String defaultMarketUrl =
      'market://details?id=com.superwave.utopia';

  /// Key used in SharedPreferences
  static const String _keyDismissedVersion = 'last_dismissed_update_version';
  static const String _keyDismissedTime = 'last_dismissed_update_time';
  static const String _keySeenWhatsNewVersion = 'last_seen_whats_new_version';

  /// Parses release feature text where lines starting with `-` (or `•`)
  /// become bullet items rendered with a dot.
  static List<ReleaseFeatureLine> parseReleaseFeatures(String raw) {
    final lines = raw.split(RegExp(r'\r?\n'));
    final result = <ReleaseFeatureLine>[];
    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.startsWith('-')) {
        final content = trimmed.replaceFirst(RegExp(r'^-+\s*'), '').trim();
        if (content.isNotEmpty) {
          result.add(ReleaseFeatureLine(text: content, isBullet: true));
        }
      } else if (trimmed.startsWith('•')) {
        final content = trimmed.substring(1).trim();
        if (content.isNotEmpty) {
          result.add(ReleaseFeatureLine(text: content, isBullet: true));
        }
      } else {
        result.add(ReleaseFeatureLine(text: trimmed, isBullet: false));
      }
    }
    return result;
  }

  /// Strips leading `v`/`V` and build metadata (`+...`) for display.
  static String formatVersionLabel(String version) {
    final clean = version
        .trim()
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split('+')
        .first
        .trim();
    return clean.isNotEmpty ? 'v$clean' : 'latest';
  }

  /// Attempts to perform a native Google Play In-App Update on Android devices.
  /// Returns true if a native Play Store update was initiated or completed.
  static Future<bool> tryGooglePlayUpdate({bool isForced = false}) async {
    if (kIsWeb || !Platform.isAndroid) return false;

    try {
      final updateInfo = await InAppUpdate.checkForUpdate();

      // If an update was already downloaded in background, complete it
      if (updateInfo.installStatus == InstallStatus.downloaded) {
        await InAppUpdate.completeFlexibleUpdate();
        return true;
      }

      if (updateInfo.updateAvailability == UpdateAvailability.updateAvailable) {
        if (isForced && updateInfo.immediateUpdateAllowed) {
          final result = await InAppUpdate.performImmediateUpdate();
          return result == AppUpdateResult.success;
        } else if (updateInfo.flexibleUpdateAllowed) {
          final result = await InAppUpdate.startFlexibleUpdate();
          if (result == AppUpdateResult.success) {
            await InAppUpdate.completeFlexibleUpdate();
          }
          return true;
        } else if (updateInfo.immediateUpdateAllowed) {
          final result = await InAppUpdate.performImmediateUpdate();
          return result == AppUpdateResult.success;
        }
      }
    } catch (e) {
      debugPrint('AppUpdateService: Google Play InAppUpdate unavailable: $e');
    }

    return false;
  }

  /// Diagnostic check for Google Play In-App Update availability
  static Future<String> checkGooglePlayUpdateStatus() async {
    if (kIsWeb || !Platform.isAndroid) {
      return 'Not on Android';
    }
    try {
      final info = await InAppUpdate.checkForUpdate();
      if (info.updateAvailability == UpdateAvailability.updateAvailable) {
        return 'Play Store update AVAILABLE (Code: ${info.availableVersionCode}, Immediate: ${info.immediateUpdateAllowed}, Flexible: ${info.flexibleUpdateAllowed})';
      } else if (info.updateAvailability == UpdateAvailability.updateNotAvailable) {
        return 'Play Core reports no update available (app version is up to date on Google Play)';
      } else {
        return 'Play Core availability status: ${info.updateAvailability}';
      }
    } catch (e) {
      return 'Play Core API returned error (normal in debug/sideloaded builds): $e';
    }
  }

  /// Fetch remote update information from Firestore and evaluate whether an update is required
  static Future<UtopiaUpdateInfo?> fetchUpdateInfo() async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final currentVersionStr = packageInfo.version;
      final currentBuildStr = packageInfo.buildNumber;
      final fullCurrentVersion = currentBuildStr.isNotEmpty
          ? '$currentVersionStr+$currentBuildStr'
          : currentVersionStr;

      final doc = await FirebaseFirestore.instance
          .collection('config')
          .doc('app_config')
          .get();

      if (!doc.exists || doc.data() == null) {
        return null;
      }

      final data = doc.data()!;
      final enabled = data['update_enabled'] as bool? ?? true;
      final rawLatest = (data['latest_version'] as String?)?.trim() ?? '';
      final latestVersionStr =
          rawLatest.isNotEmpty ? rawLatest : currentVersionStr;
      final minVersionStr =
          (data['min_supported_version'] as String?)?.trim() ?? '0.0.0';
      final title = data['update_title'] as String? ?? 'Update available';
      final message = data['update_message'] as String? ??
          'A new version of UTOPIA is available on Google Play with new features and performance improvements.';
      final storeUrl = (data['update_url'] as String?)?.trim().isNotEmpty == true
          ? (data['update_url'] as String).trim()
          : defaultStoreUrl;
      final forceAll = data['force_update'] as bool? ?? false;
      final whatsNewEnabled = data['whats_new_enabled'] as bool? ?? true;
      final whatsNewFeatures =
          (data['whats_new_features'] as String?)?.trim() ?? '';

      final currentVer = AppVersion.parse(fullCurrentVersion);
      final latestVer = AppVersion.parse(latestVersionStr);
      final minVer = AppVersion.parse(minVersionStr);

      final hasUpdate = currentVer < latestVer;
      final isBelowMin = currentVer < minVer;
      final isForced = forceAll || isBelowMin;

      return UtopiaUpdateInfo(
        currentVersion: currentVersionStr,
        latestVersion: latestVersionStr,
        minSupportedVersion: minVersionStr,
        title: title,
        message: message,
        storeUrl: storeUrl,
        isForced: isForced,
        hasUpdate: hasUpdate,
        enabled: enabled,
        whatsNewEnabled: whatsNewEnabled,
        whatsNewFeatures: whatsNewFeatures,
      );
    } catch (e) {
      debugPrint('AppUpdateService.fetchUpdateInfo error: $e');
      return null;
    }
  }

  /// Launch Google Play Store or custom download URL.
  ///
  /// Uses the HTTPS Play Store URL directly (preferring a non-browser app
  /// handoff first on Android) instead of trying `market://` first, because
  /// OEM app stores (e.g. Oppo/Realme/Xiaomi App Market) often hijack
  /// `market://` links and show "app is unpublished".
  static Future<bool> openStore({String? customUrl}) async {
    final targetUrl =
        (customUrl != null && customUrl.isNotEmpty) ? customUrl : defaultStoreUrl;

    try {
      final uri = Uri.parse(targetUrl);

      if (!kIsWeb && Platform.isAndroid && uri.host == 'play.google.com') {
        try {
          if (await launchUrl(
            uri,
            mode: LaunchMode.externalNonBrowserApplication,
          )) {
            return true;
          }
        } catch (_) {}
      }

      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        return true;
      }

      if (!kIsWeb && Platform.isAndroid && targetUrl == defaultStoreUrl) {
        final marketUri = Uri.parse(defaultMarketUrl);
        return await launchUrl(marketUri, mode: LaunchMode.externalApplication);
      }
      return false;
    } catch (e) {
      debugPrint('AppUpdateService.openStore error: $e');
      return false;
    }
  }

  /// Check for update and display dialog if an update is available, or show
  /// the post-update release features pop-up once the user is on the latest version.
  /// Returns true if a dialog was shown.
  /// Set [isManual] to true when called from Settings / Utopia screen.
  static Future<bool> checkForUpdate(
    BuildContext context, {
    bool isManual = false,
  }) async {
    // 1. First, attempt native Google Play In-App Update on Android
    if (!kIsWeb && Platform.isAndroid) {
      final playUpdated = await tryGooglePlayUpdate();
      if (playUpdated) {
        return false;
      }
    }

    // 2. Fetch remote update info from Firestore
    final info = await fetchUpdateInfo();
    if (info == null) {
      if (isManual && context.mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Unable to check for updates right now. Please try again later.',
          tone: UtopiaSnackBarTone.error,
        );
      }
      return false;
    }

    if (!info.hasUpdate) {
      if (isManual) {
        if (context.mounted) {
          if (!info.enabled) {
            showUtopiaSnackBar(
              context,
              message: 'Update checks are currently disabled.',
              tone: UtopiaSnackBarTone.info,
            );
          } else {
            showUtopiaSnackBar(
              context,
              message: 'You are on the latest version of UTOPIA (v${info.currentVersion})',
              tone: UtopiaSnackBarTone.success,
            );
          }
        }
        return false;
      }
      if (!context.mounted) return false;
      return await maybeShowWhatsNew(context, info);
    }

    if (!info.enabled) {
      if (isManual && context.mounted) {
        showUtopiaSnackBar(
          context,
          message: 'Update checks are currently disabled.',
          tone: UtopiaSnackBarTone.info,
        );
      }
      return false;
    }

    // If automatic check and not forced, check if user dismissed this update recently
    if (!isManual && !info.isForced) {
      final prefs = await SharedPreferences.getInstance();
      final lastDismissed = prefs.getString(_keyDismissedVersion);
      if (lastDismissed == info.latestVersion) {
        final lastDismissedTime = prefs.getInt(_keyDismissedTime) ?? 0;
        final diff = DateTime.now().millisecondsSinceEpoch - lastDismissedTime;
        // Don't reprompt within 24 hours of dismissal
        if (diff < const Duration(hours: 24).inMilliseconds) {
          return false;
        }
      }
    }

    if (context.mounted) {
      await showUpdateDialog(context, info);
      return true;
    }
    return false;
  }

  /// Shows the post-update release features pop-up once per release version.
  /// Persists the seen version before presenting the dialog so force-closing
  /// the app while it is open will not re-trigger it on the next launch.
  @visibleForTesting
  static Future<bool> maybeShowWhatsNew(
    BuildContext context,
    UtopiaUpdateInfo info,
  ) async {
    if (info.hasUpdate || !info.whatsNewEnabled) return false;
    final items = parseReleaseFeatures(info.whatsNewFeatures);
    if (items.isEmpty) return false;

    final releaseKey = (info.latestVersion.trim().isNotEmpty
            ? info.latestVersion
            : info.currentVersion)
        .trim()
        .replaceFirst(RegExp(r'^[vV]'), '');
    if (releaseKey.isEmpty) return false;

    final prefs = await SharedPreferences.getInstance();
    final lastSeen = prefs.getString(_keySeenWhatsNewVersion);
    if (lastSeen == releaseKey) return false;

    if (!context.mounted) return false;
    await prefs.setString(_keySeenWhatsNewVersion, releaseKey);
    if (!context.mounted) return false;
    await showWhatsNewDialog(
      context,
      version: info.currentVersion,
      featuresText: info.whatsNewFeatures,
    );
    return true;
  }

  /// Show minimal Interceptor-style Material 3 pop-up displaying the current
  /// release version and bulleted feature list after updating.
  static Future<void> showWhatsNewDialog(
    BuildContext context, {
    required String version,
    required String featuresText,
  }) async {
    final items = parseReleaseFeatures(featuresText);
    if (items.isEmpty) return;

    final versionLabel = formatVersionLabel(version);

    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) {
        final cs = Theme.of(dialogContext).colorScheme;

        return Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding:
              const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Container(
              decoration: BoxDecoration(
                color: cs.surfaceContainerHigh,
                borderRadius: M3Shapes.extraLargeRadius,
              ),
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Top Row: Squircle icon + release version pill
                  Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: cs.primaryContainer,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          Icons.auto_awesome_rounded,
                          size: 20,
                          color: cs.onPrimaryContainer,
                        ),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainer,
                          borderRadius: M3Shapes.fullRadius,
                        ),
                        child: Text(
                          versionLabel,
                          style: GoogleFonts.inter(
                            color: cs.onSurfaceVariant,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.1,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),

                  // Headline with Interceptor accent period
                  Text.rich(
                    TextSpan(
                      text: "what's new",
                      style: GoogleFonts.inter(
                        color: cs.onSurface,
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.8,
                      ),
                      children: [
                        TextSpan(
                          text: '.',
                          style: TextStyle(color: cs.primary),
                        ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 14),

                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 240),
                    child: SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (var i = 0; i < items.length; i++) ...[
                            if (i > 0) const SizedBox(height: 8),
                            if (items[i].isBullet)
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.only(top: 7.5),
                                    child: Container(
                                      width: 5,
                                      height: 5,
                                      decoration: BoxDecoration(
                                        color: cs.primary,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      items[i].text,
                                      style: GoogleFonts.inter(
                                        color: cs.onSurfaceVariant,
                                        fontSize: 13.5,
                                        height: 1.45,
                                      ),
                                    ),
                                  ),
                                ],
                              )
                            else
                              Text(
                                items[i].text,
                                style: GoogleFonts.inter(
                                  color: cs.onSurfaceVariant,
                                  fontSize: 13.5,
                                  height: 1.45,
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),

                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: cs.primary,
                        foregroundColor: cs.onPrimary,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        Navigator.pop(dialogContext);
                      },
                      child: Text(
                        'Got it',
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            )
                .animate()
                .fadeIn(
                  duration: 200.ms,
                  curve: M3Motion.emphasizedDecelerate,
                )
                .scale(
                  begin: const Offset(0.96, 0.96),
                  end: const Offset(1.0, 1.0),
                  duration: 240.ms,
                  curve: M3Motion.emphasizedDecelerate,
                ),
          ),
        );
      },
    );
  }

  /// Show minimal Interceptor-inspired Material 3 update dialog.
  static Future<void> showUpdateDialog(
    BuildContext context,
    UtopiaUpdateInfo info,
  ) async {
    final cleanTitle = info.title
        .replaceAll(
          RegExp(
            r'[\u{1F300}-\u{1F9FF}]|[\u{2600}-\u{26FF}]|[\u{2700}-\u{27BF}]',
            unicode: true,
          ),
          '',
        )
        .trim();
    final rawTitle =
        cleanTitle.isNotEmpty ? cleanTitle : 'Update available';
    final displayTitle = rawTitle.toLowerCase() == 'update available'
        ? 'update available'
        : rawTitle;
    final hasTrailingPunctuation = RegExp(r'[.!?]$').hasMatch(displayTitle);
    final versionLabel = info.latestVersion.startsWith('v')
        ? info.latestVersion
        : 'v${info.latestVersion}';

    await showDialog(
      context: context,
      barrierDismissible: !info.isForced,
      builder: (dialogContext) {
        final cs = Theme.of(dialogContext).colorScheme;
        final accentColor = info.isForced ? cs.error : cs.primary;
        final badgeBg =
            info.isForced ? cs.errorContainer : cs.primaryContainer;
        final badgeFg =
            info.isForced ? cs.onErrorContainer : cs.onPrimaryContainer;

        return PopScope(
          canPop: !info.isForced,
          child: Dialog(
            backgroundColor: Colors.transparent,
            elevation: 0,
            insetPadding:
                const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: Container(
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHigh,
                  borderRadius: M3Shapes.extraLargeRadius,
                ),
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Top Row: Squircle icon + version / required pill
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: badgeBg,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Icon(
                            Icons.system_update_rounded,
                            size: 20,
                            color: badgeFg,
                          ),
                        ),
                        const Spacer(),
                        if (info.isForced) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: cs.error.withValues(alpha: 0.14),
                              borderRadius: M3Shapes.fullRadius,
                            ),
                            child: Text(
                              'Required',
                              style: GoogleFonts.inter(
                                color: cs.error,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainer,
                            borderRadius: M3Shapes.fullRadius,
                          ),
                          child: Text(
                            versionLabel,
                            style: GoogleFonts.inter(
                              color: cs.onSurfaceVariant,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.1,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),

                    // Headline with Interceptor accent period
                    Text.rich(
                      TextSpan(
                        text: displayTitle,
                        style: GoogleFonts.inter(
                          color: cs.onSurface,
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.8,
                        ),
                        children: [
                          if (!hasTrailingPunctuation)
                            TextSpan(
                              text: '.',
                              style: TextStyle(color: accentColor),
                            ),
                        ],
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),

                    if (info.message.trim().isNotEmpty) ...[
                      const SizedBox(height: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 132),
                        child: SingleChildScrollView(
                          physics: const BouncingScrollPhysics(),
                          child: Text(
                            info.message.trim(),
                            style: GoogleFonts.inter(
                              color: cs.onSurfaceVariant,
                              fontSize: 13.5,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ),
                    ],

                    const SizedBox(height: 22),

                    // Action Buttons
                    Row(
                      children: [
                        if (!info.isForced) ...[
                          Expanded(
                            child: FilledButton.tonal(
                              style: FilledButton.styleFrom(
                                backgroundColor: cs.surfaceContainerHighest,
                                foregroundColor: cs.onSurface,
                                elevation: 0,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 14),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              onPressed: () async {
                                HapticFeedback.selectionClick();
                                final prefs =
                                    await SharedPreferences.getInstance();
                                await prefs.setString(
                                  _keyDismissedVersion,
                                  info.latestVersion,
                                );
                                await prefs.setInt(
                                  _keyDismissedTime,
                                  DateTime.now().millisecondsSinceEpoch,
                                );
                                if (dialogContext.mounted) {
                                  Navigator.pop(dialogContext);
                                }
                              },
                              child: Text(
                                'Later',
                                style: GoogleFonts.inter(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: accentColor,
                              foregroundColor:
                                  info.isForced ? cs.onError : cs.onPrimary,
                              elevation: 0,
                              padding:
                                  const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            onPressed: () {
                              HapticFeedback.lightImpact();
                              openStore(customUrl: info.storeUrl);
                              if (!info.isForced && dialogContext.mounted) {
                                Navigator.pop(dialogContext);
                              }
                            },
                            icon: const Icon(
                              Icons.arrow_outward_rounded,
                              size: 17,
                            ),
                            label: Text(
                              info.isForced ? 'Update now' : 'Update',
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              )
                  .animate()
                  .fadeIn(
                    duration: 200.ms,
                    curve: M3Motion.emphasizedDecelerate,
                  )
                  .scale(
                    begin: const Offset(0.96, 0.96),
                    end: const Offset(1.0, 1.0),
                    duration: 240.ms,
                    curve: M3Motion.emphasizedDecelerate,
                  ),
            ),
          ),
        );
      },
    );
  }
}
