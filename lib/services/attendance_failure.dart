import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

import 'attendance_service.dart';

enum AttendanceErrorCategory {
  noInternet,
  portalTimeout,
  portalUnreachable,
  serverError,
  invalidCredentials,
  authFlowError,
  dataFormatError,
  cancelled,
  unknown,
}

@immutable
class AttendanceNetworkDetails {
  const AttendanceNetworkDetails({
    required this.connectionLabels,
    required this.isDeviceOffline,
    this.portalDnsResolved,
    this.portalResolvedIp,
    this.generalInternetReachable,
    this.probeError,
  });

  final List<String> connectionLabels;
  final bool isDeviceOffline;
  final bool? portalDnsResolved;
  final String? portalResolvedIp;
  final bool? generalInternetReachable;
  final String? probeError;

  String get connectionSummary =>
      connectionLabels.isEmpty ? 'Unknown' : connectionLabels.join(', ');

  String get humanConnectionStatus {
    if (isDeviceOffline) return 'No internet (Wi-Fi / data off)';
    if (generalInternetReachable == false) {
      return 'Connected ($connectionSummary), but no internet';
    }
    if (connectionLabels.isEmpty) return 'Online';
    return 'Connected ($connectionSummary)';
  }

  String get dnsSummary {
    if (portalDnsResolved == null) return 'Not checked';
    if (portalDnsResolved == true) {
      return portalResolvedIp != null && portalResolvedIp!.isNotEmpty
          ? 'Resolved ($portalResolvedIp)'
          : 'Resolved';
    }
    return 'DNS lookup failed';
  }

  String? get internetSummary {
    if (generalInternetReachable == null) return null;
    return generalInternetReachable!
        ? 'Reachable (portal host issue)'
        : 'Unreachable (no internet)';
  }
}

@immutable
class AttendanceFailure implements Exception {
  const AttendanceFailure({
    required this.category,
    required this.title,
    required this.summary,
    required this.suggestion,
    required this.failedStage,
    required this.college,
    required this.portalHost,
    required this.timestamp,
    this.stepDetail,
    this.endpoint,
    this.httpStatusCode,
    this.redirectLocation,
    this.serverMessage,
    this.responseLatencyMs,
    this.rawError,
    this.networkDetails,
  });

  final AttendanceErrorCategory category;
  final String title;
  final String summary;
  final String suggestion;
  final AttendanceFetchStage failedStage;
  final String college;
  final String portalHost;
  final DateTime timestamp;
  final String? stepDetail;
  final String? endpoint;
  final int? httpStatusCode;
  final String? redirectLocation;
  final String? serverMessage;
  final int? responseLatencyMs;
  final String? rawError;
  final AttendanceNetworkDetails? networkDetails;

  bool get isCredentialIssue =>
      category == AttendanceErrorCategory.invalidCredentials;

  bool get isNetworkIssue =>
      category == AttendanceErrorCategory.noInternet;

  String get stageLabel => switch (failedStage) {
    AttendanceFetchStage.idle => 'Starting sync',
    AttendanceFetchStage.connecting => 'Connecting to college portal',
    AttendanceFetchStage.loadingPage => 'Opening login page',
    AttendanceFetchStage.solvingCaptcha => 'Security check',
    AttendanceFetchStage.captchaSolved => 'Security check passed',
    AttendanceFetchStage.signingIn => 'Signing into your account',
    AttendanceFetchStage.loginSuccess => 'Signed in',
    AttendanceFetchStage.fetchingMarks => 'Loading marks',
    AttendanceFetchStage.fetchingAttendance => 'Loading attendance',
    AttendanceFetchStage.parsing => 'Reading attendance',
    AttendanceFetchStage.recovering => 'Retrying',
    AttendanceFetchStage.completed => 'Done',
    AttendanceFetchStage.error => 'Failed',
  };

  String get humanPortalStatus {
    return switch (category) {
      AttendanceErrorCategory.noInternet => 'Could not reach (offline)',
      AttendanceErrorCategory.portalTimeout => 'Too slow / timed out',
      AttendanceErrorCategory.portalUnreachable => 'Not reachable right now',
      AttendanceErrorCategory.serverError => httpStatusCode != null
          ? 'College server error ($httpStatusCode)'
          : 'College server is down',
      AttendanceErrorCategory.invalidCredentials => 'Rejected roll number / password',
      AttendanceErrorCategory.authFlowError => 'Login check did not complete',
      AttendanceErrorCategory.dataFormatError => 'Signed in, but no attendance shown',
      AttendanceErrorCategory.cancelled => 'Stopped by you',
      AttendanceErrorCategory.unknown => 'Something went wrong',
    };
  }

  String get categoryLabel => switch (category) {
    AttendanceErrorCategory.noInternet => 'Internet Issue',
    AttendanceErrorCategory.portalTimeout => 'Slow / Timed Out',
    AttendanceErrorCategory.portalUnreachable => 'Portal Unreachable',
    AttendanceErrorCategory.serverError => 'College Server Down',
    AttendanceErrorCategory.invalidCredentials => 'Wrong Login Details',
    AttendanceErrorCategory.authFlowError => 'Login Check Failed',
    AttendanceErrorCategory.dataFormatError => 'No Attendance Yet',
    AttendanceErrorCategory.cancelled => 'Cancelled',
    AttendanceErrorCategory.unknown => 'Sync Issue',
  };

  AttendanceFailure copyWith({
    AttendanceErrorCategory? category,
    String? title,
    String? summary,
    String? suggestion,
    AttendanceFetchStage? failedStage,
    String? stepDetail,
    String? endpoint,
    int? httpStatusCode,
    String? redirectLocation,
    String? serverMessage,
    int? responseLatencyMs,
    String? rawError,
    AttendanceNetworkDetails? networkDetails,
  }) {
    return AttendanceFailure(
      category: category ?? this.category,
      title: title ?? this.title,
      summary: summary ?? this.summary,
      suggestion: suggestion ?? this.suggestion,
      failedStage: failedStage ?? this.failedStage,
      college: college,
      portalHost: portalHost,
      timestamp: timestamp,
      stepDetail: stepDetail ?? this.stepDetail,
      endpoint: endpoint ?? this.endpoint,
      httpStatusCode: httpStatusCode ?? this.httpStatusCode,
      redirectLocation: redirectLocation ?? this.redirectLocation,
      serverMessage: serverMessage ?? this.serverMessage,
      responseLatencyMs: responseLatencyMs ?? this.responseLatencyMs,
      rawError: rawError ?? this.rawError,
      networkDetails: networkDetails ?? this.networkDetails,
    );
  }

  String toCopyableReport() {
    final buf = StringBuffer()
      ..writeln('UTOPIA Attendance Failure Report')
      ..writeln('Title: $title')
      ..writeln('Category: $categoryLabel')
      ..writeln('Summary: $summary')
      ..writeln('Failed Stage: $stageLabel')
      ..writeln('College: ${college.toUpperCase()} ($portalHost)')
      ..writeln('Time: ${timestamp.toIso8601String()}');

    if (stepDetail != null && stepDetail!.isNotEmpty) {
      buf.writeln('Step: $stepDetail');
    }
    if (endpoint != null && endpoint!.isNotEmpty) {
      buf.writeln('Endpoint: $endpoint');
    }
    if (httpStatusCode != null) {
      buf.writeln('HTTP Status: $httpStatusCode');
    }
    if (responseLatencyMs != null) {
      buf.writeln('Latency: ${responseLatencyMs}ms');
    }
    if (redirectLocation != null && redirectLocation!.isNotEmpty) {
      buf.writeln('Redirect: $redirectLocation');
    }
    if (serverMessage != null && serverMessage!.isNotEmpty) {
      buf.writeln('Server Message: $serverMessage');
    }
    if (networkDetails != null) {
      buf.writeln('Connection: ${networkDetails!.connectionSummary}');
      buf.writeln('Portal DNS: ${networkDetails!.dnsSummary}');
      final inet = networkDetails!.internetSummary;
      if (inet != null) {
        buf.writeln('General Internet: $inet');
      }
    }
    if (rawError != null && rawError!.isNotEmpty) {
      buf.writeln('Technical Error: $rawError');
    }
    buf.writeln('Suggestion: $suggestion');
    return buf.toString().trim();
  }

  @override
  String toString() => summary;
}

class AttendanceNetworkProbe {
  @visibleForTesting
  static Future<AttendanceNetworkDetails?> Function(String portalHost)?
  debugProbeOverride;

  static Future<AttendanceNetworkDetails?> capture(String portalHost) async {
    final override = debugProbeOverride;
    if (override != null) {
      return override(portalHost);
    }
    if (kIsWeb) return null;

    final labels = <String>[];
    bool isDeviceOffline = false;

    try {
      final results = await Connectivity().checkConnectivity().timeout(
        const Duration(milliseconds: 800),
      );
      for (final r in results) {
        switch (r) {
          case ConnectivityResult.wifi:
            labels.add('Wi-Fi');
          case ConnectivityResult.mobile:
            labels.add('Mobile data');
          case ConnectivityResult.ethernet:
            labels.add('Ethernet');
          case ConnectivityResult.vpn:
            labels.add('VPN');
          case ConnectivityResult.bluetooth:
            labels.add('Bluetooth');
          case ConnectivityResult.other:
            labels.add('Other network');
          case ConnectivityResult.none:
            break;
        }
      }
      if (results.isEmpty ||
          (results.length == 1 && results.first == ConnectivityResult.none)) {
        isDeviceOffline = true;
        labels
          ..clear()
          ..add('Offline (No active network)');
      }
    } catch (_) {
      // Connectivity plugin may be unavailable in headless/unit-test environments.
    }

    if (isDeviceOffline) {
      return AttendanceNetworkDetails(
        connectionLabels: labels,
        isDeviceOffline: true,
        portalDnsResolved: false,
        generalInternetReachable: false,
      );
    }

    bool? portalDnsResolved;
    String? portalIp;
    bool? generalInternetReachable;
    String? probeError;

    try {
      final addrs = await InternetAddress.lookup(
        portalHost,
      ).timeout(const Duration(milliseconds: 1200));
      final valid = addrs.where((a) => a.address.isNotEmpty).toList();
      portalDnsResolved = valid.isNotEmpty;
      if (valid.isNotEmpty) {
        portalIp = valid.first.address;
      }
    } catch (e) {
      portalDnsResolved = false;
      probeError = e.toString();
    }

    if (portalDnsResolved != true) {
      try {
        final fallback = await InternetAddress.lookup(
          'dns.google',
        ).timeout(const Duration(milliseconds: 1200));
        generalInternetReachable = fallback.isNotEmpty;
      } catch (_) {
        generalInternetReachable = false;
      }
    }

    return AttendanceNetworkDetails(
      connectionLabels: labels,
      isDeviceOffline: generalInternetReachable == false && portalDnsResolved == false,
      portalDnsResolved: portalDnsResolved,
      portalResolvedIp: portalIp,
      generalInternetReachable: generalInternetReachable,
      probeError: probeError,
    );
  }
}

class AttendanceFailureClassifier {
  static String sanitizeText(String? input, {int maxLen = 220}) {
    if (input == null) return '';
    var cleaned = input
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.length > maxLen) {
      cleaned = '${cleaned.substring(0, maxLen - 3)}...';
    }
    return cleaned;
  }

  static AttendanceFailure classify(
    Object error, {
    required String college,
    required AttendanceFetchStage stage,
    String portalHost = AttendanceService.portalHost,
    String? stepDetail,
    String? endpoint,
    int? httpStatusCode,
    String? redirectLocation,
    String? serverMessage,
    int? responseLatencyMs,
    AttendanceNetworkDetails? networkDetails,
  }) {
    if (error is AttendanceFailure) {
      return error.copyWith(
        failedStage: error.failedStage == AttendanceFetchStage.idle
            ? stage
            : error.failedStage,
        stepDetail: error.stepDetail ?? stepDetail,
        endpoint: error.endpoint ?? endpoint,
        httpStatusCode: error.httpStatusCode ?? httpStatusCode,
        redirectLocation: error.redirectLocation ?? redirectLocation,
        serverMessage: error.serverMessage ?? serverMessage,
        responseLatencyMs: error.responseLatencyMs ?? responseLatencyMs,
        networkDetails: error.networkDetails ?? networkDetails,
      );
    }

    final now = DateTime.now();
    final raw = error.toString().replaceFirst('Exception: ', '').trim();
    final lower = raw.toLowerCase();

    if (lower.contains('cancelled')) {
      return AttendanceFailure(
        category: AttendanceErrorCategory.cancelled,
        title: 'Sync cancelled',
        summary: 'Attendance sync was cancelled before it finished.',
        suggestion: 'Tap Sync whenever you want to try again.',
        failedStage: stage,
        college: college,
        portalHost: portalHost,
        timestamp: now,
        stepDetail: stepDetail,
        endpoint: endpoint,
        rawError: raw,
        networkDetails: networkDetails,
      );
    }

    if (error is TimeoutException ||
        lower.contains('timed out') ||
        lower.contains('timeout')) {
      final isCaptchaTimeout = stage == AttendanceFetchStage.solvingCaptcha ||
          lower.contains('verification');
      return AttendanceFailure(
        category: isCaptchaTimeout
            ? AttendanceErrorCategory.authFlowError
            : AttendanceErrorCategory.portalTimeout,
        title: isCaptchaTimeout
            ? 'Security check took too long'
            : 'College portal took too long',
        summary: isCaptchaTimeout
            ? 'The portal’s security check did not finish in time.'
            : 'The college website did not respond in time.',
        suggestion: isCaptchaTimeout
            ? 'Check that your internet is stable, turn off any VPN or ad-blocker if enabled, and tap Retry.'
            : 'Your internet is likely fine, but the college portal is slow right now. Wait a moment and tap Retry.',
        failedStage: stage,
        college: college,
        portalHost: portalHost,
        timestamp: now,
        stepDetail: stepDetail,
        endpoint: endpoint,
        httpStatusCode: httpStatusCode,
        serverMessage: serverMessage,
        responseLatencyMs: responseLatencyMs,
        rawError: raw,
        networkDetails: networkDetails,
      );
    }

    if (error is SocketException ||
        lower.contains('failed host lookup') ||
        lower.contains('socketexception') ||
        lower.contains('network is unreachable') ||
        lower.contains('err_internet_disconnected') ||
        lower.contains('err_name_not_resolved')) {
      final isDnsOrOffline = networkDetails?.isDeviceOffline == true ||
          networkDetails?.generalInternetReachable == false ||
          lower.contains('failed host lookup') ||
          lower.contains('network is unreachable') ||
          lower.contains('err_internet_disconnected') ||
          lower.contains('err_name_not_resolved');
      final hostOnlyIssue =
          networkDetails?.generalInternetReachable == true &&
          networkDetails?.portalDnsResolved == false;

      if (isDnsOrOffline && !hostOnlyIssue) {
        return AttendanceFailure(
          category: AttendanceErrorCategory.noInternet,
          title: 'No internet connection',
          summary: 'Your phone could not connect to the internet.',
          suggestion:
              'Turn on Wi-Fi or mobile data, disable Airplane mode or VPN, and tap Retry.',
          failedStage: stage,
          college: college,
          portalHost: portalHost,
          timestamp: now,
          stepDetail: stepDetail,
          endpoint: endpoint,
          serverMessage: serverMessage,
          rawError: raw,
          networkDetails: networkDetails,
        );
      }

      return AttendanceFailure(
        category: AttendanceErrorCategory.portalUnreachable,
        title: 'College portal unreachable',
        summary: hostOnlyIssue
            ? 'Your internet is working, but the college website cannot be reached right now.'
            : 'Could not connect to the college website.',
        suggestion:
            'If you are using a VPN or private DNS, try turning it off. Otherwise the college website may be down — try again shortly.',
        failedStage: stage,
        college: college,
        portalHost: portalHost,
        timestamp: now,
        stepDetail: stepDetail,
        endpoint: endpoint,
        serverMessage: serverMessage,
        rawError: raw,
        networkDetails: networkDetails,
      );
    }

    if (error is HandshakeException ||
        error is TlsException ||
        lower.contains('ssl') ||
        lower.contains('certificate')) {
      return AttendanceFailure(
        category: AttendanceErrorCategory.portalUnreachable,
        title: 'Connection blocked or unsafe',
        summary: 'Could not open a secure connection to the college website.',
        suggestion:
            'Check if your phone date/time is correct, or switch off public Wi-Fi / proxy and try again.',
        failedStage: stage,
        college: college,
        portalHost: portalHost,
        timestamp: now,
        stepDetail: stepDetail,
        endpoint: endpoint,
        serverMessage: serverMessage,
        rawError: raw,
        networkDetails: networkDetails,
      );
    }

    if (httpStatusCode != null && httpStatusCode >= 500) {
      return AttendanceFailure(
        category: AttendanceErrorCategory.serverError,
        title: 'College portal is down',
        summary:
            'The college website is having a server problem right now (Error $httpStatusCode).',
        suggestion:
            'This is on the college website’s side — your account is fine. Try again in a few minutes.',
        failedStage: stage,
        college: college,
        portalHost: portalHost,
        timestamp: now,
        stepDetail: stepDetail,
        endpoint: endpoint,
        httpStatusCode: httpStatusCode,
        serverMessage: serverMessage,
        responseLatencyMs: responseLatencyMs,
        rawError: raw,
        networkDetails: networkDetails,
      );
    }

    if (lower.contains('invalid credentials') ||
        lower.contains('incorrect') ||
        lower.contains('wrong password') ||
        lower.contains('wrong user')) {
      return AttendanceFailure(
        category: AttendanceErrorCategory.invalidCredentials,
        title: 'Wrong roll number or password',
        summary: 'The college portal did not accept your login details.',
        suggestion:
            'Check your roll number, portal password, and make sure ${college.toUpperCase()} is the right college.',
        failedStage: stage,
        college: college,
        portalHost: portalHost,
        timestamp: now,
        stepDetail: stepDetail,
        endpoint: endpoint,
        httpStatusCode: httpStatusCode,
        serverMessage: serverMessage,
        rawError: raw,
        networkDetails: networkDetails,
      );
    }

    if (lower.contains('redirected too many times') ||
        lower.contains('tokens were not found') ||
        lower.contains('auth token') ||
        lower.contains('login form did not load') ||
        lower.contains('could not sign in')) {
      return AttendanceFailure(
        category: AttendanceErrorCategory.authFlowError,
        title: 'Could not finish sign-in',
        summary:
            'The college login page did not respond normally during sign-in.',
        suggestion:
            'Tap Retry to start fresh. If it keeps happening, the college portal may be under maintenance.',
        failedStage: stage,
        college: college,
        portalHost: portalHost,
        timestamp: now,
        stepDetail: stepDetail,
        endpoint: endpoint,
        httpStatusCode: httpStatusCode,
        redirectLocation: redirectLocation,
        serverMessage: serverMessage,
        rawError: raw,
        networkDetails: networkDetails,
      );
    }

    if (error is FormatException ||
        lower.contains('not found in the portal response') ||
        lower.contains('no profile data') ||
        lower.contains('not published yet')) {
      return AttendanceFailure(
        category: AttendanceErrorCategory.dataFormatError,
        title: 'Attendance not available yet',
        summary:
            'Signed into your account, but no attendance records were shown by the portal.',
        suggestion:
            'Your attendance for this semester may not be uploaded yet. Try again later.',
        failedStage: stage,
        college: college,
        portalHost: portalHost,
        timestamp: now,
        stepDetail: stepDetail,
        endpoint: endpoint,
        httpStatusCode: httpStatusCode,
        serverMessage: serverMessage,
        rawError: raw,
        networkDetails: networkDetails,
      );
    }

    if (lower.contains('could not reach')) {
      return AttendanceFailure(
        category: AttendanceErrorCategory.portalUnreachable,
        title: 'College portal unreachable',
        summary: 'Could not reach the college website right now.',
        suggestion:
            'Check your Wi-Fi or mobile data. If your internet works, the college portal may be temporarily down.',
        failedStage: stage,
        college: college,
        portalHost: portalHost,
        timestamp: now,
        stepDetail: stepDetail,
        endpoint: endpoint,
        httpStatusCode: httpStatusCode,
        serverMessage: serverMessage,
        rawError: raw,
        networkDetails: networkDetails,
      );
    }

    return AttendanceFailure(
      category: AttendanceErrorCategory.unknown,
      title: 'Could not load attendance',
      summary: 'Something unexpected interrupted attendance sync.',
      suggestion: 'Tap Retry to try loading your attendance again.',
      failedStage: stage,
      college: college,
      portalHost: portalHost,
      timestamp: now,
      stepDetail: stepDetail,
      endpoint: endpoint,
      httpStatusCode: httpStatusCode,
      redirectLocation: redirectLocation,
      serverMessage: serverMessage,
      responseLatencyMs: responseLatencyMs,
      rawError: raw,
      networkDetails: networkDetails,
    );
  }

  static Future<AttendanceFailure> enrichWithNetwork(
    AttendanceFailure failure,
  ) async {
    if (failure.networkDetails != null ||
        failure.category == AttendanceErrorCategory.cancelled) {
      return failure;
    }
    final net = await AttendanceNetworkProbe.capture(failure.portalHost);
    if (net == null) return failure;

    // Refine generic unreachable/timeout when device is definitively offline.
    if (net.isDeviceOffline &&
        (failure.category == AttendanceErrorCategory.portalUnreachable ||
            failure.category == AttendanceErrorCategory.portalTimeout ||
            failure.category == AttendanceErrorCategory.unknown)) {
      return failure.copyWith(
        category: AttendanceErrorCategory.noInternet,
        title: 'No internet connection',
        summary: 'Your phone is offline right now.',
        suggestion: 'Turn on Wi-Fi or mobile data and tap Retry.',
        networkDetails: net,
      );
    }

    // Refine host-only DNS failure when general internet works.
    if (net.generalInternetReachable == true &&
        net.portalDnsResolved == false &&
        failure.category == AttendanceErrorCategory.noInternet) {
      return failure.copyWith(
        category: AttendanceErrorCategory.portalUnreachable,
        title: 'College portal unreachable',
        summary:
            'Your internet works, but the college website cannot be reached right now.',
        suggestion:
            'Try turning off any VPN or private DNS. Otherwise the college website may be down — try again shortly.',
        networkDetails: net,
      );
    }

    return failure.copyWith(networkDetails: net);
  }
}
