import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:encrypt/encrypt.dart' as encrypt;
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' hide Cookie;
import '../main.dart' show navigatorKey;
import '../widgets/portal_webview_login_sheet.dart';
import 'attendance_cache_service.dart';
import 'attendance_service.dart';

class _CachedAusSession {
  const _CachedAusSession({
    required this.rollNumber,
    required this.passwordHash,
    required this.cookies,
    required this.userAgent,
    required this.authenticatedAt,
  });

  final String rollNumber;
  final int passwordHash;
  final Map<String, String> cookies;
  final String userAgent;
  final DateTime authenticatedAt;

  bool get isFresh =>
      DateTime.now().difference(authenticatedAt) < const Duration(minutes: 10);
}

class _WebViewLoginResult {
  const _WebViewLoginResult({
    required this.cookies,
    required this.userAgent,
  });

  final Map<String, String> cookies;
  final String userAgent;
}

class AusAttendanceService {
  static const String _portalHost = AttendanceService.portalHost;
  static const String _aesSecret = '8701661282118308';
  static const String _prefix = '/aus';
  static const String _loginPath = '$_prefix/default.aspx';
  static const String _studentMasterPath = '$_prefix/StudentMaster.aspx';

  static const Duration _timeout = Duration(seconds: 20);
  static const Duration _webViewTimeout = Duration(seconds: 35);
  static const String _defaultUserAgent =
      'Mozilla/5.0 (Linux; Android 14; vivo I2305) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/123.0.0.0 Mobile Safari/537.36';

  static _CachedAusSession? _cachedSession;
  static Future<void>? _loginMutex;
  static Future<_CachedAusSession>? _inFlightLogin;
  static String? _inFlightLoginKey;
  static String? _activeLoginRoll;
  static VoidCallback? _activeCancelCallback;
  static int _sessionEpoch = 0;

  @visibleForTesting
  static Future<Map<String, String>> Function(
    String rollNumber,
    String password, {
    AttendanceStatusCallback? onStatus,
  })? debugWebViewLoginOverride;

  @visibleForTesting
  static Future<Map<String, String>> ensureSessionForTest(
    String rollNumber,
    String password, {
    bool forceRefresh = false,
    AttendanceStatusCallback? onStatus,
  }) async {
    final session = await _ensureAuthenticatedSession(
      rollNumber,
      password,
      forceRefresh: forceRefresh,
      onStatus: onStatus,
    );
    return Map<String, String>.from(session.cookies);
  }

  static void _emit(
    AttendanceStatusCallback? onStatus,
    AttendanceFetchStage stage,
    String message,
    String rollNumber,
  ) {
    if (onStatus == null) return;
    onStatus(
      AttendanceFetchStatus(
        stage: stage,
        message: message,
        rollNumber: rollNumber,
        college: 'aus',
        timestamp: DateTime.now(),
      ),
    );
  }

  /// Clears cached AUS session cookies and WebView cookies for the portal host.
  static Future<void> clearSessionCache({String? rollNumber}) async {
    final normalized = rollNumber?.trim().toUpperCase();
    final isAll = normalized == null || normalized.isEmpty;
    final matchesCached = !isAll && _cachedSession?.rollNumber == normalized;
    final matchesInFlight =
        !isAll && (_inFlightLoginKey?.startsWith('$normalized|') ?? false);
    final matchesActive = !isAll && _activeLoginRoll == normalized;

    if (isAll || matchesCached || matchesInFlight || matchesActive) {
      if (isAll || matchesCached) {
        _cachedSession = null;
      }
      _sessionEpoch += 1;
      _activeCancelCallback?.call();
    }
    try {
      if (InAppWebViewPlatform.instance != null) {
        await CookieManager.instance().deleteCookies(
          url: WebUri('https://$_portalHost'),
        );
      }
    } catch (e) {
      debugPrint('[AusAttendanceService] clearSessionCache cookie error: $e');
    }
  }

  static Future<T> _withLoginMutex<T>(Future<T> Function() action) {
    final previous = _loginMutex ?? Future<void>.value();
    final gate = Completer<void>();
    _loginMutex = gate.future;
    return previous.catchError((_) {}).then((_) async {
      try {
        return await action();
      } finally {
        if (!gate.isCompleted) {
          gate.complete();
        }
        if (identical(_loginMutex, gate.future)) {
          _loginMutex = null;
        }
      }
    });
  }

  static Future<String> _encryptPassword(String password) async {
    final key = encrypt.Key.fromUtf8(_aesSecret);
    final iv = encrypt.IV.fromUtf8(_aesSecret);
    final aes = encrypt.Encrypter(
      encrypt.AES(key, mode: encrypt.AESMode.cbc, padding: 'PKCS7'),
    );
    return aes.encrypt(password, iv: iv).base64;
  }

  static bool _looksLikeCredentialError(String text) {
    final lower = text.toLowerCase();
    return lower.contains('invalid') ||
        lower.contains('incorrect') ||
        lower.contains('wrong password') ||
        lower.contains('wrong user') ||
        lower.contains('does not match') ||
        lower.contains('not match') ||
        lower.contains('check userid') ||
        lower.contains('check username');
  }

  static bool _looksLikeLoginHtml(String html) {
    final lower = html.toLowerCase();
    final hasUserInput = lower.contains('txtuserid') || lower.contains('txtid2');
    final hasPwdInput =
        lower.contains('txtpassword') || lower.contains('txtpwd2');
    return hasUserInput && hasPwdInput;
  }

  static Future<_CachedAusSession> _ensureAuthenticatedSession(
    String rollNumber,
    String password, {
    bool forceRefresh = false,
    AttendanceStatusCallback? onStatus,
  }) async {
    final normalizedRoll = rollNumber.trim().toUpperCase();
    final passwordHash = password.hashCode;
    final loginKey = '$normalizedRoll|$passwordHash';

    final cached = _cachedSession;
    if (!forceRefresh &&
        cached != null &&
        cached.rollNumber == normalizedRoll &&
        cached.passwordHash == passwordHash &&
        cached.isFresh) {
      debugPrint(
        '[AusAttendanceService] Reusing cached session for $normalizedRoll',
      );
      _emit(
        onStatus,
        AttendanceFetchStage.loginSuccess,
        'Using active session',
        normalizedRoll,
      );
      return cached;
    }

    final existingInFlight = _inFlightLogin;
    if (!forceRefresh &&
        existingInFlight != null &&
        _inFlightLoginKey == loginKey) {
      debugPrint(
        '[AusAttendanceService] Joining active WebView login for $normalizedRoll',
      );
      return existingInFlight;
    }

    final epochAtStart = _sessionEpoch;
    final Future<_CachedAusSession> task = _withLoginMutex(() async {
      // Re-check inside the mutex in case another queued caller just signed in.
      final freshCached = _cachedSession;
      if (!forceRefresh &&
          freshCached != null &&
          freshCached.rollNumber == normalizedRoll &&
          freshCached.passwordHash == passwordHash &&
          freshCached.isFresh) {
        _emit(
          onStatus,
          AttendanceFetchStage.loginSuccess,
          'Using active session',
          normalizedRoll,
        );
        return freshCached;
      }

      if (forceRefresh) {
        _cachedSession = null;
      }

      final result = await _loginViaWebViewWithRecovery(
        rollNumber.trim(),
        password,
        epochAtStart: epochAtStart,
        onStatus: onStatus,
      );

      final sessionId = result.cookies['ASP.NET_SessionId'];
      final frmAuth = result.cookies['frmAuth'];
      if (sessionId == null ||
          sessionId.isEmpty ||
          frmAuth == null ||
          frmAuth.isEmpty) {
        throw AttendanceFailure(
          category: AttendanceErrorCategory.authFlowError,
          title: 'Could not finish sign-in',
          summary: 'The college website did not complete your login session.',
          suggestion:
              'Tap Try again. If it keeps happening, check your roll number and password.',
          failedStage: AttendanceFetchStage.signingIn,
          college: 'aus',
          portalHost: _portalHost,
          timestamp: DateTime.now(),
          stepDetail: 'Verify AUS login cookies',
          endpoint: _loginPath,
          serverMessage: 'Missing session or auth cookie after login',
        );
      }

      final session = _CachedAusSession(
        rollNumber: normalizedRoll,
        passwordHash: passwordHash,
        cookies: Map<String, String>.from(result.cookies),
        userAgent: result.userAgent,
        authenticatedAt: DateTime.now(),
      );
      if (epochAtStart == _sessionEpoch) {
        _cachedSession = session;
      }
      return session;
    });

    _inFlightLoginKey = loginKey;
    _inFlightLogin = task;
    unawaited(
      task.whenComplete(() {
        if (identical(_inFlightLogin, task)) {
          _inFlightLogin = null;
          _inFlightLoginKey = null;
        }
      }).then<void>((_) {}, onError: (_) {}),
    );
    return task;
  }

  static Future<_WebViewLoginResult> _loginViaWebViewWithRecovery(
    String rollNumber,
    String password, {
    required int epochAtStart,
    AttendanceStatusCallback? onStatus,
  }) async {
    Object? lastError;
    for (int attempt = 1; attempt <= 2; attempt++) {
      if (epochAtStart != _sessionEpoch) {
        throw Exception('Connection cancelled');
      }
      if (attempt > 1) {
        _emit(
          onStatus,
          AttendanceFetchStage.recovering,
          'Retrying portal connection',
          rollNumber,
        );
        await Future<void>.delayed(const Duration(milliseconds: 650));
        if (epochAtStart != _sessionEpoch) {
          throw Exception('Connection cancelled');
        }
      }

      try {
        final override = debugWebViewLoginOverride;
        if (override != null) {
          final cookies = await override(
            rollNumber,
            password,
            onStatus: onStatus,
          );
          return _WebViewLoginResult(
            cookies: cookies,
            userAgent: _defaultUserAgent,
          );
        }

        if (InAppWebViewPlatform.instance == null) {
          throw AttendanceFailure(
            category: AttendanceErrorCategory.unknown,
            title: 'WebView unavailable on this phone',
            summary:
                'Android System WebView is disabled or not available on this device.',
            suggestion:
                'Enable or update Android System WebView / Google Chrome in Play Store, then tap Retry.',
            failedStage: AttendanceFetchStage.connecting,
            college: 'aus',
            portalHost: _portalHost,
            timestamp: DateTime.now(),
            stepDetail: 'InAppWebViewPlatform.instance check',
            endpoint: _loginPath,
          );
        }

        try {
          await CookieManager.instance().deleteCookies(
            url: WebUri('https://$_portalHost'),
          );
        } catch (e) {
          debugPrint('[AusAttendanceService] Cookie clear warning: $e');
        }

        return await _loginViaWebView(
          rollNumber,
          password,
          epochAtStart: epochAtStart,
          onStatus: onStatus,
        );
      } catch (e) {
        lastError = e;
        final msg = e.toString();
        final isNonRetryable = e is FormatException ||
            (e is AttendanceFailure &&
                (e.category == AttendanceErrorCategory.invalidCredentials ||
                    e.category == AttendanceErrorCategory.cancelled ||
                    e.stepDetail == 'InAppWebViewPlatform.instance check')) ||
            msg.contains('Invalid credentials') ||
            msg.contains('Connection cancelled');
        if (isNonRetryable || attempt >= 2) {
          final canShowVisibleFallback = attempt >= 2 &&
              debugWebViewLoginOverride == null &&
              epochAtStart == _sessionEpoch &&
              e is AttendanceFailure &&
              (e.category == AttendanceErrorCategory.authFlowError ||
                  e.category == AttendanceErrorCategory.portalTimeout);
          if (canShowVisibleFallback) {
            final fallbackResult = await _tryInteractiveWebViewFallback(
              rollNumber,
              password,
              onStatus: onStatus,
            );
            if (fallbackResult != null) {
              return fallbackResult;
            }
          }
          rethrow;
        }
        debugPrint(
          '[AusAttendanceService] Login attempt $attempt failed ($e); performing clean auto-recovery retry...',
        );
      }
    }
    throw lastError ?? Exception('Could not sign in to the college portal');
  }

  static Future<_WebViewLoginResult?> _tryInteractiveWebViewFallback(
    String rollNumber,
    String password, {
    AttendanceStatusCallback? onStatus,
  }) async {
    final ctx = navigatorKey.currentContext;
    if (ctx == null || !ctx.mounted || InAppWebViewPlatform.instance == null) {
      return null;
    }
    _emit(
      onStatus,
      AttendanceFetchStage.solvingCaptcha,
      'Opening portal check',
      rollNumber,
    );
    final encryptedPwd = await _encryptPassword(password);
    if (!ctx.mounted) return null;

    final result = await showPortalWebViewLoginSheet(
      ctx,
      portalHost: _portalHost,
      loginPath: _loginPath,
      college: 'aus',
      rollNumber: rollNumber,
      encryptedPassword: encryptedPwd,
      defaultUserAgent: _defaultUserAgent,
    );
    if (result == null) {
      return null;
    }
    _emit(
      onStatus,
      AttendanceFetchStage.loginSuccess,
      'Login successful',
      rollNumber,
    );
    return _WebViewLoginResult(
      cookies: result.cookies,
      userAgent: result.userAgent,
    );
  }

  static Future<_WebViewLoginResult> _loginViaWebView(
    String rollNumber,
    String password, {
    required int epochAtStart,
    AttendanceStatusCallback? onStatus,
  }) async {
    debugPrint('[AusAttendanceService] _loginViaWebView: started for $rollNumber');
    final completer = Completer<_WebViewLoginResult>();
    final encryptedPassword = await _encryptPassword(password);

    HeadlessInAppWebView? headlessWebView;
    Timer? timeoutTimer;
    bool isDisposed = false;
    bool isHandlingDefaultPage = false;
    bool hasCompletedAuth = false;
    int submitAttempts = 0;
    const int maxSubmitAttempts = 2;
    String? portalErrorMessage;
    AttendanceFetchStage currentStage = AttendanceFetchStage.loadingPage;
    late final VoidCallback cancelCallback;

    void emitLoginStage(AttendanceFetchStage stage, String message) {
      currentStage = stage;
      _emit(onStatus, stage, message, rollNumber);
    }

    void safeCleanup() {
      if (isDisposed) return;
      isDisposed = true;
      timeoutTimer?.cancel();
      timeoutTimer = null;
      if (identical(_activeCancelCallback, cancelCallback)) {
        _activeCancelCallback = null;
        _activeLoginRoll = null;
      }
      final view = headlessWebView;
      headlessWebView = null;
      if (view != null) {
        try {
          view.dispose();
          debugPrint('[AusAttendanceService] WebView disposed cleanly.');
        } catch (e) {
          debugPrint('[AusAttendanceService] WebView dispose error: $e');
        }
      }
    }

    void finishSuccess(Map<String, String> cookies, String ua) {
      if (completer.isCompleted) return;
      hasCompletedAuth = true;
      completer.complete(
        _WebViewLoginResult(cookies: cookies, userAgent: ua),
      );
      unawaited(Future<void>.delayed(const Duration(milliseconds: 50), safeCleanup));
    }

    void finishError(Object error) {
      if (completer.isCompleted) return;
      completer.completeError(error);
      unawaited(Future<void>.delayed(const Duration(milliseconds: 50), safeCleanup));
    }

    cancelCallback = () {
      finishError(Exception('Connection cancelled'));
    };
    _activeLoginRoll = rollNumber.trim().toUpperCase();
    _activeCancelCallback = cancelCallback;

    timeoutTimer = Timer(_webViewTimeout, () {
      debugPrint('[AusAttendanceService] _loginViaWebView: timeout reached');
      finishError(
        AttendanceFailure(
          category: currentStage == AttendanceFetchStage.solvingCaptcha
              ? AttendanceErrorCategory.authFlowError
              : AttendanceErrorCategory.portalTimeout,
          title: currentStage == AttendanceFetchStage.solvingCaptcha
              ? 'Security check took too long'
              : 'College portal took too long',
          summary: currentStage == AttendanceFetchStage.solvingCaptcha
              ? 'The portal’s security check did not finish in time.'
              : 'The college website took too long to respond.',
          suggestion:
              'Check your internet speed or turn off any VPN, then tap Retry.',
          failedStage: currentStage,
          college: 'aus',
          portalHost: _portalHost,
          timestamp: DateTime.now(),
          stepDetail: 'WebView login ($_loginPath)',
          endpoint: _loginPath,
          serverMessage: portalErrorMessage,
        ),
      );
    });

    emitLoginStage(
      AttendanceFetchStage.loadingPage,
      'Opening login page',
    );

    headlessWebView = HeadlessInAppWebView(
      initialSize: const Size(360, 800),
      initialUrlRequest: URLRequest(
        url: WebUri('https://$_portalHost$_loginPath'),
      ),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        domStorageEnabled: true,
        databaseEnabled: true,
        thirdPartyCookiesEnabled: true,
        javaScriptCanOpenWindowsAutomatically: true,
      ),
      onJsAlert: (controller, jsAlertRequest) async {
        final msg = (jsAlertRequest.message ?? '').trim();
        debugPrint('[AusAttendanceService] WebView JS Alert: $msg');
        if (msg.isNotEmpty) {
          portalErrorMessage = msg;
          if (_looksLikeCredentialError(msg)) {
            finishError(
              AttendanceFailure(
                category: AttendanceErrorCategory.invalidCredentials,
                title: 'Wrong roll number or password',
                summary: msg,
                suggestion:
                    'Check your AUS roll number and portal password, then tap Retry.',
                failedStage: AttendanceFetchStage.signingIn,
                college: 'aus',
                portalHost: _portalHost,
                timestamp: DateTime.now(),
                stepDetail: 'WebView JS alert',
                endpoint: _loginPath,
                serverMessage: msg,
              ),
            );
          }
        }
        return JsAlertResponse(
          handledByClient: true,
          action: JsAlertResponseAction.CONFIRM,
        );
      },
      onJsConfirm: (controller, jsConfirmRequest) async {
        return JsConfirmResponse(
          handledByClient: true,
          action: JsConfirmResponseAction.CANCEL,
        );
      },
      onLoadStart: (controller, url) {
        if (isDisposed || completer.isCompleted) return;
        debugPrint('[AusAttendanceService] WebView LoadStart: $url');
      },
      onLoadStop: (controller, url) async {
        if (isDisposed || completer.isCompleted || hasCompletedAuth) return;
        if (epochAtStart != _sessionEpoch) {
          finishError(Exception('Connection cancelled'));
          return;
        }

        final currentUrl = url?.toString() ?? '';
        final lowerUrl = currentUrl.toLowerCase();
        debugPrint('[AusAttendanceService] WebView LoadStop: $currentUrl');

        if (lowerUrl.contains('studentmaster.aspx')) {
          if (completer.isCompleted || hasCompletedAuth) return;
          _emit(
            onStatus,
            AttendanceFetchStage.loginSuccess,
            'Login successful',
            rollNumber,
          );
          try {
            final uaRaw = await controller.evaluateJavascript(
              source: 'navigator.userAgent',
            );
            final resolvedUa =
                (uaRaw != null && uaRaw.toString().trim().isNotEmpty)
                    ? uaRaw.toString().trim()
                    : _defaultUserAgent;

            final cookieManager = CookieManager.instance();
            var cookiesList = await cookieManager.getCookies(
              url: WebUri('https://$_portalHost'),
            );
            if (cookiesList.isEmpty) {
              cookiesList = await cookieManager.getCookies(
                url: WebUri(currentUrl),
              );
            }
            final extractedCookies = <String, String>{};
            for (final cookie in cookiesList) {
              extractedCookies[cookie.name] = cookie.value.toString();
            }
            debugPrint(
              '[AusAttendanceService] WebView cookies: ${extractedCookies.keys.toList()}',
            );

            final sessionId = extractedCookies['ASP.NET_SessionId'];
            final frmAuth = extractedCookies['frmAuth'];

            if (sessionId == null ||
                sessionId.isEmpty ||
                frmAuth == null ||
                frmAuth.isEmpty) {
              finishError(
                AttendanceFailure(
                  category: AttendanceErrorCategory.authFlowError,
                  title: 'Could not finish sign-in',
                  summary:
                      'Reached the portal, but your login session did not stick.',
                  suggestion:
                      'Tap Try again, or re-enter your roll number and password.',
                  failedStage: AttendanceFetchStage.signingIn,
                  college: 'aus',
                  portalHost: _portalHost,
                  timestamp: DateTime.now(),
                  stepDetail: 'WebView StudentMaster cookie check',
                  endpoint: _studentMasterPath,
                  serverMessage: 'Missing ASP.NET_SessionId or frmAuth cookie',
                ),
              );
            } else {
              finishSuccess(extractedCookies, resolvedUa);
            }
          } catch (e) {
            debugPrint('[AusAttendanceService] Cookie extraction error: $e');
            finishError(e);
          }
          return;
        }

        final isLoginOrGateUrl = lowerUrl.contains('default.aspx') ||
            lowerUrl.endsWith('/aus') ||
            lowerUrl.endsWith('/aus/');
        if (isLoginOrGateUrl) {
          if (isHandlingDefaultPage) {
            debugPrint(
              '[AusAttendanceService] Ignoring duplicate onLoadStop while login page handler is active.',
            );
            return;
          }
          isHandlingDefaultPage = true;
          try {
            if (submitAttempts > 0) {
              await Future<void>.delayed(const Duration(milliseconds: 250));
              if (isDisposed || completer.isCompleted || hasCompletedAuth) {
                return;
              }
              if (portalErrorMessage != null &&
                  _looksLikeCredentialError(portalErrorMessage!)) {
                finishError(
                  AttendanceFailure(
                    category: AttendanceErrorCategory.invalidCredentials,
                    title: 'Wrong roll number or password',
                    summary: portalErrorMessage!,
                    suggestion:
                        'Check your AUS roll number and portal password, then tap Retry.',
                    failedStage: AttendanceFetchStage.signingIn,
                    college: 'aus',
                    portalHost: _portalHost,
                    timestamp: DateTime.now(),
                    stepDetail: 'WebView login response',
                    endpoint: _loginPath,
                    serverMessage: portalErrorMessage,
                  ),
                );
                return;
              }

              final domErrRaw = await controller.evaluateJavascript(
                source: '''
                  (function() {
                    var selectors = ['#lblMsg', '#lblError', '#lblStatus', '.alert', '.error', '.text-danger', 'span[id*="lbl"]'];
                    for (var i = 0; i < selectors.length; i++) {
                      var nodes = document.querySelectorAll(selectors[i]);
                      for (var j = 0; j < nodes.length; j++) {
                        var t = (nodes[j].innerText || nodes[j].textContent || '').trim();
                        if (t.length > 0 && /invalid|incorrect|wrong|match|fail|error/i.test(t)) {
                          return t;
                        }
                      }
                    }
                    return '';
                  })();
                ''',
              );
              final domErr = (domErrRaw ?? '').toString().trim();
              if (domErr.isNotEmpty) {
                portalErrorMessage = domErr;
                if (_looksLikeCredentialError(domErr)) {
                  finishError(
                    AttendanceFailure(
                      category: AttendanceErrorCategory.invalidCredentials,
                      title: 'Wrong roll number or password',
                      summary: domErr,
                      suggestion:
                          'Check your AUS roll number and portal password, then tap Retry.',
                      failedStage: AttendanceFetchStage.signingIn,
                      college: 'aus',
                      portalHost: _portalHost,
                      timestamp: DateTime.now(),
                      stepDetail: 'WebView login DOM message',
                      endpoint: _loginPath,
                      serverMessage: domErr,
                    ),
                  );
                  return;
                }
              }

              if (submitAttempts >= maxSubmitAttempts) {
                finishError(
                  AttendanceFailure(
                    category: AttendanceErrorCategory.authFlowError,
                    title: 'Could not finish sign-in',
                    summary: portalErrorMessage != null &&
                            portalErrorMessage!.isNotEmpty
                        ? portalErrorMessage!
                        : 'The college login page did not sign in after trying twice.',
                    suggestion:
                        'Double-check your password or try again in a few minutes.',
                    failedStage: AttendanceFetchStage.signingIn,
                    college: 'aus',
                    portalHost: _portalHost,
                    timestamp: DateTime.now(),
                    stepDetail: 'WebView login submit ($submitAttempts attempts)',
                    endpoint: _loginPath,
                    serverMessage: portalErrorMessage,
                  ),
                );
                return;
              }

              emitLoginStage(
                AttendanceFetchStage.recovering,
                'Retrying sign in',
              );
              await Future<void>.delayed(const Duration(milliseconds: 500));
              if (isDisposed || completer.isCompleted || hasCompletedAuth) {
                return;
              }
            }

            // 1. Wait for username & password inputs to be present in DOM
            bool isFormReady = false;
            const checkFormJs = '''
              (function() {
                var u = document.querySelector('#txtUserId, #txtId2, #txtid2, [id*="txtUserId"], [id*="txtId2"]');
                var p = document.querySelector('#txtPassword, #txtPwd2, #txtpwd2, [id*="txtPassword"], [id*="txtPwd2"]');
                return !!(u && p);
              })();
            ''';
            for (int i = 0; i < 36; i++) {
              if (isDisposed || completer.isCompleted || hasCompletedAuth) {
                return;
              }
              if (epochAtStart != _sessionEpoch) {
                finishError(Exception('Connection cancelled'));
                return;
              }
              final res = await controller.evaluateJavascript(
                source: checkFormJs,
              );
              if (res == true) {
                isFormReady = true;
                break;
              }
              await Future<void>.delayed(const Duration(milliseconds: 250));
            }

            if (!isFormReady) {
              final current = (await controller.getUrl())?.toString().toLowerCase() ?? '';
              if (current.contains('studentmaster.aspx')) {
                return;
              }
              finishError(
                AttendanceFailure(
                  category: AttendanceErrorCategory.authFlowError,
                  title: 'Login page did not load',
                  summary:
                      'Opened the college portal, but the login box did not show up.',
                  suggestion:
                      'The college website may be under maintenance. Try again in a few minutes.',
                  failedStage: AttendanceFetchStage.loadingPage,
                  college: 'aus',
                  portalHost: _portalHost,
                  timestamp: DateTime.now(),
                  stepDetail: 'WebView wait for login form',
                  endpoint: _loginPath,
                  serverMessage: portalErrorMessage,
                ),
              );
              return;
            }

            if (isDisposed || completer.isCompleted || hasCompletedAuth) return;

            // 2. Check if Turnstile captcha widget is present on the page
            const checkTurnstilePresence = '''
              (function() {
                return document.querySelector('.cf-turnstile') !== null ||
                       document.querySelector('iframe[src*="challenges.cloudflare.com"]') !== null ||
                       document.querySelector('iframe[src*="turnstile"]') !== null ||
                       document.querySelector('[name="cf-turnstile-response"]') !== null ||
                       document.querySelector('[id^="cf-chl-widget-"]') !== null;
              })();
            ''';
            final hasTurnstile = await controller.evaluateJavascript(
                  source: checkTurnstilePresence,
                ) ==
                true;
            debugPrint('[AusAttendanceService] WebView hasTurnstile: $hasTurnstile');

            if (hasTurnstile) {
              String turnstileToken = '';
              const checkTokenJs =
                  'var el = document.querySelector(\'[name="cf-turnstile-response"]\'); el ? el.value : "";';
              final immediateToken = await controller.evaluateJavascript(
                source: checkTokenJs,
              );
              if (immediateToken != null &&
                  immediateToken.toString().trim().isNotEmpty) {
                turnstileToken = immediateToken.toString().trim();
              } else {
                emitLoginStage(
                  AttendanceFetchStage.solvingCaptcha,
                  'Solving captcha',
                );
                for (int i = 0; i < 45; i++) {
                  if (isDisposed || completer.isCompleted || hasCompletedAuth) {
                    return;
                  }
                  if (epochAtStart != _sessionEpoch) {
                    finishError(Exception('Connection cancelled'));
                    return;
                  }
                  await Future<void>.delayed(const Duration(milliseconds: 350));
                  if (isDisposed || completer.isCompleted || hasCompletedAuth) {
                    return;
                  }
                  final tokenRes = await controller.evaluateJavascript(
                    source: checkTokenJs,
                  );
                  if (tokenRes != null &&
                      tokenRes.toString().trim().isNotEmpty) {
                    turnstileToken = tokenRes.toString().trim();
                    break;
                  }
                }
              }

              if (turnstileToken.isEmpty) {
                finishError(
                  AttendanceFailure(
                    category: AttendanceErrorCategory.authFlowError,
                    title: 'Security check took too long',
                    summary:
                        'The portal’s security check did not complete in time.',
                    suggestion:
                        'Make sure your connection is stable, turn off any ad-blocker or VPN, and tap Retry.',
                    failedStage: AttendanceFetchStage.solvingCaptcha,
                    college: 'aus',
                    portalHost: _portalHost,
                    timestamp: DateTime.now(),
                    stepDetail: 'WebView Turnstile token wait',
                    endpoint: _loginPath,
                    serverMessage: 'cf-turnstile-response stayed empty',
                  ),
                );
                return;
              }

              emitLoginStage(
                AttendanceFetchStage.captchaSolved,
                'Captcha solved',
              );
              await Future<void>.delayed(const Duration(milliseconds: 160));
            }

            if (isDisposed || completer.isCompleted || hasCompletedAuth) {
              return;
            }
            if (epochAtStart != _sessionEpoch) {
              finishError(Exception('Connection cancelled'));
              return;
            }

            emitLoginStage(
              AttendanceFetchStage.signingIn,
              'Signing in',
            );
            submitAttempts += 1;

            final encodedRoll = jsonEncode(rollNumber.trim());
            final encodedPwd = jsonEncode(encryptedPassword);
            final jsCode = '''
              (function() {
                var txtUserId = document.querySelector('#txtUserId') || document.querySelector('#txtId2') || document.querySelector('#txtid2') || document.querySelector('[id*="txtUserId"]') || document.querySelector('[id*="txtId2"]');
                var txtPassword = document.querySelector('#txtPassword') || document.querySelector('#txtPwd2') || document.querySelector('#txtpwd2') || document.querySelector('[id*="txtPassword"]') || document.querySelector('[id*="txtPwd2"]');
                var hdnpwd = document.querySelector('#hdnpwd') || document.querySelector('#hdnpwd1') || document.querySelector('#hdnpwd2') || document.querySelector('#hdnpwd3') || document.querySelector('[id*="hdnpwd"]');
                var rbtStudent = document.querySelector('#rbtStudent') || document.querySelector('#rbtStudent2') || document.querySelector('[id*="rbtStudent"]');

                if (txtUserId) txtUserId.value = $encodedRoll;
                if (txtPassword) txtPassword.value = $encodedPwd;
                if (hdnpwd) hdnpwd.value = $encodedPwd;
                if (rbtStudent) rbtStudent.checked = true;

                var loginBtn = document.querySelector('#btnLogin') || document.querySelector('[id*="btnLogin"]') || document.querySelector('#imgBtn2') || document.querySelector('[id*="imgBtn2"]');
                if (loginBtn) {
                  loginBtn.click();
                } else if (typeof __doPostBack === 'function') {
                  __doPostBack('btnLogin', '');
                } else {
                  var form = document.querySelector('form');
                  if (form) form.submit();
                }
              })();
            ''';

            await controller.evaluateJavascript(source: jsCode);
            debugPrint(
              '[AusAttendanceService] WebView credentials submitted (attempt $submitAttempts).',
            );
          } catch (e) {
            debugPrint('[AusAttendanceService] Login page handling error: $e');
            if (!completer.isCompleted && !hasCompletedAuth) {
              finishError(
                AttendanceFailure(
                  category: AttendanceErrorCategory.authFlowError,
                  title: 'Could not finish sign-in',
                  summary:
                      'The college login page did not respond normally while signing in.',
                  suggestion:
                      'Tap Try again. If the issue persists, the portal may be under maintenance.',
                  failedStage: currentStage,
                  college: 'aus',
                  portalHost: _portalHost,
                  timestamp: DateTime.now(),
                  stepDetail: 'WebView login JS submit',
                  endpoint: _loginPath,
                  rawError: e.toString(),
                ),
              );
            }
          } finally {
            isHandlingDefaultPage = false;
          }
        }
      },
      onReceivedServerTrustAuthRequest: (controller, challenge) async {
        final host = challenge.protectionSpace.host;
        if (AttendanceService.isAllowedPortalCertificateHost(host)) {
          final sslError = challenge.protectionSpace.sslError;
          debugPrint(
            '[AusAttendanceService] Allowing portal SSL challenge for $host '
            '(${sslError?.message ?? sslError?.code})',
          );
          return ServerTrustAuthResponse(
            action: ServerTrustAuthResponseAction.PROCEED,
          );
        }
        return ServerTrustAuthResponse(
          action: ServerTrustAuthResponseAction.CANCEL,
        );
      },
      onReceivedError: (controller, request, error) {
        debugPrint(
          '[AusAttendanceService] WebView Error: ${error.description} (type: ${error.type}, mainFrame: ${request.isForMainFrame})',
        );
        if (isDisposed || completer.isCompleted || hasCompletedAuth) return;
        final desc = error.description.toUpperCase();
        final isAborted = error.type == WebResourceErrorType.CANCELLED ||
            desc.contains('ERR_ABORTED') ||
            desc.contains('-999');
        if (request.isForMainFrame == true && !isAborted) {
          final isOfflineOrDns = error.type == WebResourceErrorType.HOST_LOOKUP ||
              desc.contains('ERR_INTERNET_DISCONNECTED') ||
              desc.contains('ERR_NAME_NOT_RESOLVED') ||
              desc.contains('ERR_NETWORK_CHANGED');
          final isTimeout = error.type == WebResourceErrorType.TIMEOUT ||
              desc.contains('TIMED_OUT');
          finishError(
            AttendanceFailure(
              category: isOfflineOrDns
                  ? AttendanceErrorCategory.noInternet
                  : (isTimeout
                      ? AttendanceErrorCategory.portalTimeout
                      : AttendanceErrorCategory.portalUnreachable),
              title: isOfflineOrDns
                  ? 'No internet connection'
                  : (isTimeout ? 'College portal took too long' : 'College portal unreachable'),
              summary: isOfflineOrDns
                  ? 'Your phone could not connect to the internet or reach the college website.'
                  : 'The college website failed to load right now.',
              suggestion: isOfflineOrDns
                  ? 'Turn on Wi-Fi or mobile data, disable Airplane mode or VPN, and tap Retry.'
                  : 'The college website may be slow or down. Try again shortly.',
              failedStage: currentStage,
              college: 'aus',
              portalHost: _portalHost,
              timestamp: DateTime.now(),
              stepDetail: 'WebView main frame load',
              endpoint: request.url.path.isNotEmpty ? request.url.path : _loginPath,
              serverMessage: '${error.type}: ${error.description}',
            ),
          );
        }
      },
      onReceivedHttpError: (controller, request, errorResponse) {
        final code = errorResponse.statusCode ?? 0;
        debugPrint(
          '[AusAttendanceService] WebView HTTP Error: $code - ${errorResponse.reasonPhrase}',
        );
        if (isDisposed || completer.isCompleted || hasCompletedAuth) return;
        if (request.isForMainFrame == true && code >= 500) {
          finishError(
            AttendanceFailure(
              category: AttendanceErrorCategory.serverError,
              title: 'College portal is down',
              summary:
                  'The college website is having a server problem right now (Error $code).',
              suggestion:
                  'This is on the college website’s side — your account is fine. Try again in a few minutes.',
              failedStage: currentStage,
              college: 'aus',
              portalHost: _portalHost,
              timestamp: DateTime.now(),
              stepDetail: 'WebView HTTP response',
              endpoint: request.url.path.isNotEmpty ? request.url.path : _loginPath,
              httpStatusCode: code,
              serverMessage: errorResponse.reasonPhrase,
            ),
          );
        }
      },
      onRenderProcessGone: (controller, detail) {
        debugPrint(
          '[AusAttendanceService] WebView render process gone (didCrash=${detail.didCrash})',
        );
        if (isDisposed || completer.isCompleted || hasCompletedAuth) return;
        finishError(
          AttendanceFailure(
            category: AttendanceErrorCategory.authFlowError,
            title: 'Browser check crashed on this phone',
            summary:
                'The device closed the background browser while loading the portal.',
            suggestion:
                'Tap Retry to verify using the interactive portal window.',
            failedStage: currentStage,
            college: 'aus',
            portalHost: _portalHost,
            timestamp: DateTime.now(),
            stepDetail:
                'WebView render process gone (didCrash=${detail.didCrash})',
            endpoint: _loginPath,
          ),
        );
      },
      onConsoleMessage: (controller, consoleMessage) {
        debugPrint(
          '[AusAttendanceService] WebView Console: [${consoleMessage.messageLevel}] ${consoleMessage.message}',
        );
      },
    );

    try {
      await headlessWebView!.run();
      debugPrint('[AusAttendanceService] WebView headless run initiated.');
    } catch (e) {
      debugPrint('[AusAttendanceService] WebView run() error: $e');
      finishError(e);
    }

    return completer.future;
  }

  static Future<Map<String, dynamic>> fetchAttendance(
    String rollNumber,
    String password, {
    String fromDate = '',
    String toDate = '',
    AttendanceStatusCallback? onStatus,
  }) async {
    final normalizedRoll = rollNumber.trim();
    final client = AttendanceService.createPortalHttpClient(timeout: _timeout);
    try {
      var session = await _ensureAuthenticatedSession(
        normalizedRoll,
        password,
        onStatus: onStatus,
      );
      var cookies = Map<String, String>.from(session.cookies);
      var userAgent = session.userAgent;

      _emit(
        onStatus,
        AttendanceFetchStage.fetchingAttendance,
        'Loading student profile',
        normalizedRoll,
      );

      final profilePath = '$_prefix/Academics/StudentProfile.aspx?scrid=17';
      await _sendRequest(
        client,
        method: 'GET',
        path: _studentMasterPath,
        cookies: cookies,
        followRedirects: true,
        userAgent: userAgent,
      );

      var profilePageResponse = await _sendRequest(
        client,
        method: 'GET',
        path: profilePath,
        cookies: cookies,
        followRedirects: true,
        userAgent: userAgent,
      );

      // Auto-fix expired cached session if portal redirected back to login page.
      if (profilePageResponse.statusCode == HttpStatus.unauthorized ||
          _looksLikeLoginHtml(profilePageResponse.body)) {
        debugPrint(
          '[AusAttendanceService] Cached session expired; refreshing session...',
        );
        _emit(
          onStatus,
          AttendanceFetchStage.recovering,
          'Session expired, refreshing',
          normalizedRoll,
        );
        session = await _ensureAuthenticatedSession(
          normalizedRoll,
          password,
          forceRefresh: true,
          onStatus: onStatus,
        );
        cookies = Map<String, String>.from(session.cookies);
        userAgent = session.userAgent;

        _emit(
          onStatus,
          AttendanceFetchStage.fetchingAttendance,
          'Loading student profile',
          normalizedRoll,
        );
        await _sendRequest(
          client,
          method: 'GET',
          path: _studentMasterPath,
          cookies: cookies,
          followRedirects: true,
          userAgent: userAgent,
        );
        profilePageResponse = await _sendRequest(
          client,
          method: 'GET',
          path: profilePath,
          cookies: cookies,
          followRedirects: true,
          userAgent: userAgent,
        );
      }

      final rollNoMatch = RegExp(
              r'id="ctl00_CapPlaceHolder_txtRollNo"[^>]*value="([^"]+)"')
          .firstMatch(profilePageResponse.body);
      final rollNo = rollNoMatch?.group(1) ?? normalizedRoll;

      final authToken = cookies['AuthToken'] ?? cookies['authtoken'] ?? '';

      _emit(
        onStatus,
        AttendanceFetchStage.fetchingAttendance,
        'Fetching attendance',
        normalizedRoll,
      );
      final showResp = await _sendRequest(
        client,
        method: 'POST',
        path: '$_prefix/Academics/studentprofile.aspx/ShowStudentProfileNew',
        cookies: cookies,
        followRedirects: false,
        contentType: 'application/json; charset=UTF-8',
        body: jsonEncode({'RollNo': rollNo, 'isImageDisplay': false}),
        userAgent: userAgent,
        extraHeaders: {
          'Origin': 'https://$_portalHost',
          HttpHeaders.refererHeader: 'https://$_portalHost$profilePath',
          'X-Requested-With': 'XMLHttpRequest',
          'X-Auth-Token': authToken,
          'Accept': 'application/json, text/javascript, */*',
          'Sec-Fetch-Dest': 'empty',
          'Sec-Fetch-Mode': 'cors',
          'Sec-Fetch-Site': 'same-origin'
        },
      );
      _debugResponse('POST ShowStudentProfileNew', showResp.statusCode, showResp.body);

      // ── Fetch Academic Marks Report (scrid=15) ──
      Map<String, dynamic>? academicInsights;
      try {
        _emit(
          onStatus,
          AttendanceFetchStage.fetchingMarks,
          'Fetching marks',
          normalizedRoll,
        );
        final marksReportPath = '$_prefix/Academics/StudentMarksReport.aspx?scrid=15';
        await _sendRequest(
          client,
          method: 'GET',
          path: marksReportPath,
          cookies: cookies,
          followRedirects: true,
          userAgent: userAgent,
          extraHeaders: {
            HttpHeaders.refererHeader: 'https://$_portalHost$_studentMasterPath',
            'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          },
        );

        final marksAuthToken =
            cookies['AuthToken'] ?? cookies['authtoken'] ?? '';

        final marksPostResp = await _sendRequest(
          client,
          method: 'POST',
          path: '$_prefix/Academics/StudentMarksReport.aspx/ShowMarks',
          cookies: cookies,
          followRedirects: false,
          contentType: 'application/json; charset=UTF-8',
          body: jsonEncode({}),
          userAgent: userAgent,
          extraHeaders: {
            'Origin': 'https://$_portalHost',
            HttpHeaders.refererHeader: 'https://$_portalHost$marksReportPath',
            'X-Requested-With': 'XMLHttpRequest',
            'X-Auth-Token': marksAuthToken,
            'Accept': 'application/json, text/javascript, */*',
            'Sec-Fetch-Dest': 'empty',
            'Sec-Fetch-Mode': 'cors',
            'Sec-Fetch-Site': 'same-origin',
          },
        );

        _debugResponse('POST ShowMarks', marksPostResp.statusCode, marksPostResp.body);

        String marksHtml = '';
        if (marksPostResp.statusCode == HttpStatus.ok && marksPostResp.body.isNotEmpty) {
          try {
            final decoded = jsonDecode(marksPostResp.body);
            if (decoded is Map && decoded.containsKey('d')) {
              marksHtml = decoded['d'] as String? ?? '';
            } else {
              marksHtml = marksPostResp.body;
            }
          } catch (_) {
            marksHtml = marksPostResp.body;
          }
        }

        if (marksHtml.isNotEmpty) {
          academicInsights = _parseAcademicMarks(marksHtml);
          debugPrint(
            '[AusAttendanceService] Academic insights parsed: CGPA=${academicInsights?['cgpa']}, Semesters=${(academicInsights?['semesters'] as List?)?.length}',
          );
        }
      } catch (marksErr) {
        debugPrint('[AusAttendanceService] Failed to fetch StudentMarksReport: $marksErr');
      }

      if (showResp.statusCode == HttpStatus.unauthorized) {
        _cachedSession = null;
        throw AttendanceFailure(
          category: AttendanceErrorCategory.authFlowError,
          title: 'Session expired or not ready',
          summary:
              'The portal rejected the session, or your attendance is not published yet.',
          suggestion:
              'Tap Retry to sign in again. If it keeps happening, check back once attendance is uploaded.',
          failedStage: AttendanceFetchStage.fetchingAttendance,
          college: 'aus',
          portalHost: _portalHost,
          timestamp: DateTime.now(),
          stepDetail: 'POST ShowStudentProfileNew',
          endpoint: '$_prefix/Academics/studentprofile.aspx/ShowStudentProfileNew',
          httpStatusCode: showResp.statusCode,
        );
      }
      if (showResp.statusCode != HttpStatus.ok) {
        throw AttendanceFailure(
          category: showResp.statusCode >= 500
              ? AttendanceErrorCategory.serverError
              : AttendanceErrorCategory.unknown,
          title: showResp.statusCode >= 500
              ? 'College portal is down'
              : 'Could not load attendance',
          summary: showResp.statusCode >= 500
              ? 'The college website had a server problem (Error ${showResp.statusCode}).'
              : 'The college portal did not send your attendance data.',
          suggestion: showResp.statusCode >= 500
              ? 'This is on the college website’s side — try again in a few minutes.'
              : 'Tap Retry to try again.',
          failedStage: AttendanceFetchStage.fetchingAttendance,
          college: 'aus',
          portalHost: _portalHost,
          timestamp: DateTime.now(),
          stepDetail: 'POST ShowStudentProfileNew',
          endpoint: '$_prefix/Academics/studentprofile.aspx/ShowStudentProfileNew',
          httpStatusCode: showResp.statusCode,
          serverMessage: AttendanceFailureClassifier.sanitizeText(
            showResp.body,
            maxLen: 140,
          ),
        );
      }

      _emit(
        onStatus,
        AttendanceFetchStage.parsing,
        'Parsing records',
        normalizedRoll,
      );

      String profileHtml;
      try {
        final decoded = jsonDecode(showResp.body) as Map<String, dynamic>;
        profileHtml = decoded['d'] as String? ?? '';
      } catch (_) {
        profileHtml = showResp.body;
      }

      if (profileHtml.isEmpty && academicInsights == null) {
        throw AttendanceFailure(
          category: AttendanceErrorCategory.dataFormatError,
          title: 'Attendance not available yet',
          summary:
              'Signed in fine, but the portal returned an empty attendance page.',
          suggestion:
              'Your attendance for this semester may not be uploaded yet. Try again later.',
          failedStage: AttendanceFetchStage.parsing,
          college: 'aus',
          portalHost: _portalHost,
          timestamp: DateTime.now(),
          stepDetail: 'Parse ShowStudentProfileNew',
          endpoint: '$_prefix/Academics/studentprofile.aspx/ShowStudentProfileNew',
          httpStatusCode: showResp.statusCode,
        );
      }

      int profileSectionStart = profileHtml.indexOf("<div id='divProfile_Present'>");
      if (profileSectionStart == -1) {
        profileSectionStart = profileHtml.indexOf('<div id="divProfile_Present">');
      }
      if (profileSectionStart == -1) {
        final m = RegExp(r'''<div[^>]*id=["']divProfile_Present["'][^>]*>''', caseSensitive: false).firstMatch(profileHtml);
        if (m != null) profileSectionStart = m.start;
      }

      Map<String, dynamic> parsedMap = {};
      if (profileSectionStart != -1) {
        final profileSectionEnd = profileHtml.indexOf("</div>", profileSectionStart);
        final profileSection = profileSectionEnd != -1
            ? profileHtml.substring(profileSectionStart, profileSectionEnd)
            : profileHtml.substring(profileSectionStart);

        final tableStart = profileSection.indexOf('<table');
        if (tableStart != -1) {
          final tableEnd = profileSection.indexOf('</table>', tableStart);
          final tableHtml = tableEnd != -1
              ? profileSection.substring(tableStart, tableEnd + 8)
              : profileSection.substring(tableStart);
          parsedMap = Map<String, dynamic>.from(_parseAttendanceHtml(tableHtml));
        }
      }

      final bioDataStart = profileHtml.indexOf('>Name<');
      String studentNameFromHtml = '';
      if (bioDataStart != -1) {
        final afterName = profileHtml.substring(bioDataStart);
        final nameTdMatch = RegExp(
          r"<td[^>]*colspan=['" '"' r"]?3['" '"' r"]?[^>]*>([^<]+)</td>",
          caseSensitive: false,
        ).firstMatch(afterName);
        if (nameTdMatch != null) {
          studentNameFromHtml = _cleanHtmlText(nameTdMatch.group(1) ?? '');
        }
      }

      if (studentNameFromHtml.isNotEmpty) {
        parsedMap['studentName'] = studentNameFromHtml;
      }

      final branchFromBio = _extractBioTableField(profileHtml, 'Branch');
      if (branchFromBio != null && branchFromBio.isNotEmpty) {
        parsedMap['branch'] = branchFromBio;
      }
      final semFromBio = _extractBioTableField(profileHtml, 'Semester');
      if (semFromBio != null && semFromBio.isNotEmpty) {
        parsedMap['semester'] = semFromBio;
      }

      if (academicInsights != null) {
        parsedMap['academicInsights'] = academicInsights;
      }

      // Refresh cached session timestamp & updated cookies on success
      if (_cachedSession?.rollNumber == normalizedRoll.toUpperCase()) {
        _cachedSession = _CachedAusSession(
          rollNumber: normalizedRoll.toUpperCase(),
          passwordHash: password.hashCode,
          cookies: Map<String, String>.from(cookies),
          userAgent: userAgent,
          authenticatedAt: DateTime.now(),
        );
      }

      final hasReport = parsedMap['hasReport'] as bool? ?? false;
      final subjectsList = parsedMap['subjects'] as List? ?? [];
      if (subjectsList.isEmpty && !hasReport) {
        if (academicInsights != null) {
          unawaited(AttendanceCacheService.saveAcademicInsights(
            rollNumber: rollNumber,
            academicInsights: academicInsights,
          ));

          final cached = await AttendanceCacheService.load(rollNumber);
          if (cached != null && (cached.data['subjects'] as List? ?? []).isNotEmpty) {
            final merged = Map<String, dynamic>.from(cached.data);
            merged['academicInsights'] = academicInsights;
            merged['attendanceUnavailable'] = true;
            merged['fromCache'] = true;
            return merged;
          }

          parsedMap['overallPercentage'] = 0.0;
          parsedMap['totalClasses'] = 0;
          parsedMap['totalAttended'] = 0;
          parsedMap['subjects'] = <Map<String, dynamic>>[];
          parsedMap['attendanceUnavailable'] = true;
          return parsedMap;
        }
        throw AttendanceFailure(
          category: AttendanceErrorCategory.dataFormatError,
          title: 'Attendance not available yet',
          summary:
              'Signed in fine, but no attendance records were shown by the portal.',
          suggestion:
              'Your attendance for this semester may not be uploaded yet. Try again later.',
          failedStage: AttendanceFetchStage.parsing,
          college: 'aus',
          portalHost: _portalHost,
          timestamp: DateTime.now(),
          stepDetail: 'Parse attendance table',
          endpoint: '$_prefix/Academics/studentprofile.aspx/ShowStudentProfileNew',
          httpStatusCode: showResp.statusCode,
        );
      }
      return parsedMap;
    } on AttendanceFailure {
      rethrow;
    } on SocketException {
      rethrow;
    } on TimeoutException {
      rethrow;
    } on HandshakeException {
      rethrow;
    } on FormatException {
      rethrow;
    } catch (e) {
      if (e is Exception &&
          (e.toString().contains('Invalid credentials') ||
              e.toString().contains('Attendance data was not found') ||
              e.toString().contains('Attendance records not published') ||
              e.toString().contains('Could not fetch attendance') ||
              e.toString().contains('Could not sign in') ||
              e.toString().contains('Could not reach') ||
              e.toString().contains('verification timed out') ||
              e.toString().contains('timed out') ||
              e.toString().contains('did not load') ||
              e.toString().contains('temporarily unavailable'))) {
        rethrow;
      }
      throw AttendanceFailureClassifier.classify(
        e,
        college: 'aus',
        stage: AttendanceFetchStage.fetchingAttendance,
      );
    } finally {
      client.close(force: true);
    }
  }

  static Future<_PortalResponse> _sendRequest(
    HttpClient client, {
    required String method,
    required String path,
    required Map<String, String> cookies,
    required bool followRedirects,
    String userAgent = _defaultUserAgent,
    String? body,
    String? contentType,
    Map<String, String>? extraHeaders,
  }) async {
    var currentUri = Uri.parse('https://$_portalHost$path');
    var currentMethod = method;
    var redirectCount = 0;

    while (true) {
      final reqSw = Stopwatch()..start();
      final HttpClientResponse response;
      final String responseBody;
      try {
        final request = await _openRequest(client, currentMethod, currentUri)
            .timeout(_timeout);
        request.followRedirects = false;
        request.headers.set(HttpHeaders.userAgentHeader, userAgent);
        request.headers.set(
          HttpHeaders.acceptHeader,
          'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        );
        request.headers.set(HttpHeaders.acceptLanguageHeader, 'en-IN,en;q=0.9');
        if (cookies.isNotEmpty) {
          request.headers.set(HttpHeaders.cookieHeader, _cookieHeader(cookies));
        }
        if (contentType != null) {
          request.headers.set(HttpHeaders.contentTypeHeader, contentType);
        }
        extraHeaders?.forEach(request.headers.set);
        if (body != null) {
          final bytes = utf8.encode(body);
          request.contentLength = bytes.length;
          request.add(bytes);
        }

        response = await request.close().timeout(_timeout);
        responseBody = await _readResponseBody(response).timeout(_timeout);
      } catch (e) {
        reqSw.stop();
        throw AttendanceFailureClassifier.classify(
          e,
          college: 'aus',
          stage: AttendanceFetchStage.fetchingAttendance,
          stepDetail: '$currentMethod ${currentUri.path}',
          endpoint: currentUri.path,
          responseLatencyMs: reqSw.elapsedMilliseconds,
        );
      }
      reqSw.stop();
      _captureCookies(response.cookies, cookies);

      if (!followRedirects || !_isRedirect(response.statusCode)) {
        return _PortalResponse(
          statusCode: response.statusCode,
          body: responseBody,
          location: response.headers.value(HttpHeaders.locationHeader),
        );
      }

      final location = response.headers.value(HttpHeaders.locationHeader);
      if (location == null || location.isEmpty) {
        return _PortalResponse(
          statusCode: response.statusCode,
          body: responseBody,
        );
      }
      if (redirectCount >= 8) {
        throw AttendanceFailure(
          category: AttendanceErrorCategory.authFlowError,
          title: 'Portal kept reloading',
          summary: 'The college website got stuck redirecting and never finished loading.',
          suggestion: 'Wait a moment and tap Retry to start fresh.',
          failedStage: AttendanceFetchStage.fetchingAttendance,
          college: 'aus',
          portalHost: _portalHost,
          timestamp: DateTime.now(),
          stepDetail: '$currentMethod ${currentUri.path}',
          endpoint: currentUri.path,
          httpStatusCode: response.statusCode,
          redirectLocation: location,
        );
      }

      currentUri = currentUri.resolve(location);
      currentMethod = 'GET';
      redirectCount += 1;
    }
  }

  static Future<HttpClientRequest> _openRequest(
    HttpClient client,
    String method,
    Uri uri,
  ) {
    switch (method.toUpperCase()) {
      case 'POST':
        return client.postUrl(uri);
      case 'GET':
      default:
        return client.getUrl(uri);
    }
  }

  static bool _isRedirect(int statusCode) {
    return statusCode == HttpStatus.movedPermanently ||
        statusCode == HttpStatus.found ||
        statusCode == HttpStatus.movedTemporarily ||
        statusCode == HttpStatus.seeOther ||
        statusCode == HttpStatus.temporaryRedirect ||
        statusCode == HttpStatus.permanentRedirect;
  }

  static void _captureCookies(
    List<Cookie> responseCookies,
    Map<String, String> cookies,
  ) {
    for (final cookie in responseCookies) {
      cookies[cookie.name] = cookie.value;
    }
  }

  static String _cookieHeader(Map<String, String> cookies) {
    return cookies.entries
        .map((entry) => '${entry.key}=${entry.value}')
        .join('; ');
  }

  static Map<String, dynamic>? _parseAcademicMarks(String html) {
    if (html.isEmpty) return null;

    try {
      double? cgpa;
      int? passedTotal;
      int? failedTotal;
      String? creditsTotal;
      String? overallResult;

      final semesters = <Map<String, dynamic>>[];
      String? currentSemTitle;
      String? currentSemRoman;
      var currentCourses = <Map<String, dynamic>>[];

      final rowMatches = RegExp(r'<tr[^>]*>(.*?)</tr>', caseSensitive: false, dotAll: true)
          .allMatches(html)
          .toList();

      for (final row in rowMatches) {
        final trHtml = row.group(1) ?? '';
        final trClean = _cleanHtmlText(trHtml);
        final cells = RegExp(r'<t[dh][^>]*>(.*?)</t[dh]>', caseSensitive: false, dotAll: true)
            .allMatches(trHtml)
            .map((c) => _cleanHtmlText(c.group(1) ?? ''))
            .where((c) => c.isNotEmpty)
            .toList();

        if (cells.isEmpty) continue;

        // 1. Overall Summary table rows (Passed, Failed, CGPA, Credits, Result)
        if (cells.length >= 2) {
          final label = cells[0].toLowerCase().trim();
          final val = cells[1].trim();
          if (label == 'cgpa') {
            cgpa = double.tryParse(val);
          } else if (label == 'passed') {
            passedTotal = int.tryParse(val);
          } else if (label == 'failed') {
            failedTotal = int.tryParse(val);
          } else if (label == 'credits') {
            creditsTotal = val;
          } else if (label == 'result') {
            overallResult = val;
          }
        }

        // 2. Semester Title row (e.g. "I Semester", "II Semester")
        final semTitleMatch = RegExp(r'^([I|V|X\d]+)\s*Semester', caseSensitive: false)
            .firstMatch(trClean.trim());
        if (semTitleMatch != null && !trClean.contains('Summary')) {
          currentSemRoman = semTitleMatch.group(1);
          currentSemTitle = '$currentSemRoman Semester';
          currentCourses = [];
          continue;
        }

        // 3. Course row (cell 0 is numeric S.No and row has >= 7 cells)
        if (cells.length >= 7) {
          final sNo = int.tryParse(cells[0]);
          if (sNo != null) {
            final courseCode = cells[1];
            final courseName = cells[2];
            String session = '';
            String grade = '';
            String points = '';
            String credits = '';
            String result = '';

            if (cells.length >= 8) {
              session = cells[3];
              grade = cells[4];
              points = cells[5];
              credits = cells[6];
              result = cells[7];
            } else {
              grade = cells[3];
              points = cells[4];
              credits = cells[5];
              result = cells[6];
            }

            currentCourses.add({
              'sNo': sNo,
              'courseCode': courseCode,
              'courseName': courseName,
              'session': session,
              'grade': grade,
              'points': points,
              'credits': credits,
              'result': result,
            });
            continue;
          }
        }

        // 4. Semester Summary row (e.g. "I Semester Summary Passed:8, Failed:0 Result:Pass SGPA:7.89")
        if (trClean.contains('Semester Summary')) {
          final summaryMatch = RegExp(
            r'([I|V|X\d]+)\s*Semester\s*Summary.*?Passed\s*:\s*([0-9]+).*?Failed\s*:\s*([0-9]+).*?Result\s*:\s*([A-Za-z]+).*?SGPA\s*:\s*([0-9]+(\.[0-9]+)?)',
            caseSensitive: false,
          ).firstMatch(trClean);

          if (summaryMatch != null) {
            final roman = summaryMatch.group(1) ?? (currentSemRoman ?? '');
            final semPassed = int.tryParse(summaryMatch.group(2) ?? '0') ?? 0;
            final semFailed = int.tryParse(summaryMatch.group(3) ?? '0') ?? 0;
            final semRes = summaryMatch.group(4) ?? 'Pass';
            final semSgpa = double.tryParse(summaryMatch.group(5) ?? '0') ?? 0.0;

            semesters.add({
              'title': currentSemTitle ?? '$roman Semester',
              'roman': roman,
              'sgpa': semSgpa,
              'passed': semPassed,
              'failed': semFailed,
              'result': semRes,
              'courses': List<Map<String, dynamic>>.from(currentCourses),
            });
            currentCourses = [];
            currentSemTitle = null;
            currentSemRoman = null;
          }
        }
      }

      // Global clean-text fallbacks if any fields were missed
      final cleanAll = _cleanHtmlText(html);
      if (cgpa == null) {
        final m = RegExp(r'CGPA\s*[:\s]*([0-9]+\.[0-9]+|[0-9]+)', caseSensitive: false)
            .firstMatch(cleanAll);
        if (m != null) cgpa = double.tryParse(m.group(1) ?? '');
      }
      if (passedTotal == null) {
        final m = RegExp(r'Passed\s*[:\s]*([0-9]+)', caseSensitive: false).firstMatch(cleanAll);
        if (m != null) passedTotal = int.tryParse(m.group(1) ?? '');
      }
      if (failedTotal == null) {
        final m = RegExp(r'Failed\s*[:\s]*([0-9]+)', caseSensitive: false).firstMatch(cleanAll);
        if (m != null) failedTotal = int.tryParse(m.group(1) ?? '');
      }
      if (creditsTotal == null) {
        final m = RegExp(r'Credits\s*[:\s]*([0-9]+/[0-9]+|[0-9]+(\.[0-9]+)?)', caseSensitive: false)
            .firstMatch(cleanAll);
        if (m != null) creditsTotal = m.group(1);
      }
      if (overallResult == null) {
        final m = RegExp(r'Result\s*[:\s]*([A-Za-z]+)', caseSensitive: false).firstMatch(cleanAll);
        if (m != null) overallResult = m.group(1);
      }

      debugPrint('[AusAttendanceService] _parseAcademicMarks success: CGPA=$cgpa, Semesters=${semesters.length}, Passed=$passedTotal, Failed=$failedTotal');

      if (cgpa != null || semesters.isNotEmpty) {
        return {
          'cgpa': cgpa ?? (semesters.isNotEmpty ? semesters.last['sgpa'] : 0.0),
          'passed': passedTotal ?? semesters.fold<int>(0, (sum, s) => sum + (s['passed'] as int? ?? 0)),
          'failed': failedTotal ?? semesters.fold<int>(0, (sum, s) => sum + (s['failed'] as int? ?? 0)),
          'credits': creditsTotal ?? '',
          'result': overallResult ?? 'Pass',
          'semesters': semesters,
        };
      }
      return null;
    } catch (e) {
      debugPrint('[AusAttendanceService] _parseAcademicMarks error: $e');
      return null;
    }
  }

  static Map<String, dynamic> _parseAttendanceHtml(String html) {
    final subjects = <Map<String, dynamic>>[];
    int? totalHeldFromReport;
    int? totalAttendedFromReport;
    double? totalPercentageFromReport;
    var hasReport = false;

    String tableHtml = html;
    final tblReportMatch = RegExp(
      r'''<table[^>]*id=["']tblReport["'][^>]*>(.*?)</table>''',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(html);
    if (tblReportMatch != null) {
      tableHtml = tblReportMatch.group(1) ?? html;
    }

    final plainText = _cleanHtmlText(tableHtml);
    final studentName = _extractLabeledValue(plainText, 'Student Name');
    final branch = _extractLabeledValue(plainText, 'Branch');
    final semester = _extractLabeledValue(plainText, 'Semester');
    final rowMatches = RegExp(
      r'<tr[^>]*>(.*?)</tr>',
      caseSensitive: false,
      dotAll: true,
    ).allMatches(tableHtml);

    int? subjectIdx;
    int? heldIdx;
    int? attendIdx;
    int? percentIdx;

    for (final row in rowMatches.toList()) {
      final rowHtml = row.group(1) ?? '';

      final isHeaderRow = RegExp(
        r'<th\b',
        caseSensitive: false,
      ).hasMatch(rowHtml);

      final cellMatches = RegExp(
        r'<t[dh][^>]*>(.*?)</t[dh]>',
        caseSensitive: false,
        dotAll: true,
      ).allMatches(rowHtml);

      final cleanedCells = cellMatches
          .map((c) => _cleanHtmlText(c.group(1) ?? ''))
          .toList();

      if (isHeaderRow) {
        for (int i = 0; i < cleanedCells.length; i++) {
          final lower = cleanedCells[i].toLowerCase().trim();
          if (lower.contains('subject') ||
              lower.contains('course') ||
              lower.contains('paper')) {
            subjectIdx = i;
          } else if (lower.contains('held')) {
            heldIdx = i;
          } else if (lower.contains('attend') &&
              !lower.contains('attendance')) {
            attendIdx = i;
          } else if (lower == '%' || lower.contains('percent')) {
            percentIdx = i;
          }
        }
        continue;
      }

      if (cleanedCells.where((c) => c.isNotEmpty).length < 3) continue;

      String? subjectName;
      int? totalClasses;
      int? attendedClasses;
      double? percentage;

      if (subjectIdx != null && heldIdx != null && attendIdx != null) {
        if (subjectIdx < cleanedCells.length) {
          final s = cleanedCells[subjectIdx].trim();
          if (s.isNotEmpty) subjectName = s;
        }
        if (heldIdx < cleanedCells.length) {
          totalClasses = int.tryParse(cleanedCells[heldIdx].trim());
        }
        if (attendIdx < cleanedCells.length) {
          attendedClasses = int.tryParse(cleanedCells[attendIdx].trim());
        }
        if (percentIdx != null && percentIdx < cleanedCells.length) {
          final raw = cleanedCells[percentIdx].trim();
          final normalized = raw.startsWith('.') ? '0$raw' : raw;
          percentage = double.tryParse(normalized);
        }
      } else {
        int subjectCellIdx = -1;
        for (int i = 0; i < cleanedCells.length; i++) {
          final cell = cleanedCells[i];
          if (cell.isNotEmpty &&
              (cell.toLowerCase().trim() == 'total' ||
                  _looksLikeSubjectCell(cell))) {
            subjectCellIdx = i;
            subjectName = cell;
            break;
          }
        }
        if (subjectCellIdx >= 0) {
          final intCellsAfterSubject = <int>[];
          for (int i = subjectCellIdx + 1; i < cleanedCells.length; i++) {
            final v = int.tryParse(cleanedCells[i].trim());
            if (v != null) intCellsAfterSubject.add(v);
          }
          if (intCellsAfterSubject.length >= 2) {
            totalClasses = intCellsAfterSubject[0];
            attendedClasses = intCellsAfterSubject[1];
          }
        }
      }

      if (percentage == null) {
        for (final cell in cleanedCells.reversed) {
          final trimmed = cell.trim();
          final normalized = trimmed.startsWith('.') ? '0$trimmed' : trimmed;
          if (normalized.contains('.')) {
            final parsed = double.tryParse(normalized);
            if (parsed != null && parsed >= 0.0 && parsed <= 100.0) {
              percentage = parsed;
              break;
            }
          }
        }
      }

      if (percentage == null &&
          totalClasses != null &&
          totalClasses > 0 &&
          attendedClasses != null) {
        percentage = (attendedClasses / totalClasses) * 100;
      }
      percentage ??= 0.0;

      if (subjectName == null) continue;
      if (totalClasses == null || attendedClasses == null) continue;

      final lowerSubject = subjectName.toLowerCase().trim();

      if (lowerSubject == 'total') {
        hasReport = true;
        totalHeldFromReport = totalClasses;
        totalAttendedFromReport = attendedClasses;
        totalPercentageFromReport = percentage;
        continue;
      }

      if (lowerSubject.contains('subject') ||
          lowerSubject.contains('sr') ||
          lowerSubject.contains('sl')) {
        continue;
      }

      subjects.add({
        'subject': subjectName,
        'totalClasses': totalClasses,
        'attendedClasses': attendedClasses,
        'percentage': percentage,
      });
    }

    final totalHeld = subjects.fold<int>(
      0,
      (sum, item) => sum + ((item['totalClasses'] as int?) ?? 0),
    );
    final totalAttended = subjects.fold<int>(
      0,
      (sum, item) => sum + ((item['attendedClasses'] as int?) ?? 0),
    );
    final overallPercentage = totalHeld == 0
        ? 0.0
        : (totalAttended / totalHeld) * 100;

    return {
      'overallPercentage': double.parse(
        (totalPercentageFromReport ?? overallPercentage).toStringAsFixed(1),
      ),
      'totalClasses': totalHeldFromReport ?? totalHeld,
      'totalAttended': totalAttendedFromReport ?? totalAttended,
      'subjects': subjects,
      'studentName': studentName,
      'branch': ?branch,
      'semester': ?semester,
      'hasReport': hasReport,
      'rawHtml': html,
    };
  }

  static String? _extractBioTableField(String html, String label) {
    final pattern = RegExp(
      '>$label\\s*<\\s*/t[dh]>\\s*(?:<t[dh][^>]*>\\s*:?\\s*</t[dh]>\\s*)?<t[dh][^>]*>([^<]+)</t[dh]>',
      caseSensitive: false,
      dotAll: true,
    );
    final m = pattern.firstMatch(html);
    if (m == null) return null;
    final val = _cleanHtmlText(m.group(1) ?? '');
    if (val.isEmpty || val == ':') return null;
    return val;
  }

  static String? _extractLabeledValue(String plainText, String label) {
    final match = RegExp(
      '$label\\s*:\\s*(.*?)\\s*(?=RollNo\\s*:|Student Name\\s*:|Course\\s*:|Branch\\s*:|Semester\\s*:|\$)',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(plainText);
    final value = match?.group(1)?.trim();
    if (value == null || value.isEmpty) {
      return null;
    }
    return value;
  }



  static bool _looksLikeSubjectCell(String value) {
    final lower = value.toLowerCase();
    if (!RegExp(r'[a-z]').hasMatch(lower)) {
      return false;
    }
    return !lower.contains('percentage') &&
        !lower.contains('attended') &&
        !lower.contains('held') &&
        !lower.contains('total');
  }

  static String _cleanHtmlText(String input) {
    final withoutTags = input.replaceAll(RegExp(r'<[^>]+>'), ' ');
    final decoded = withoutTags
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>');
    return decoded.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static Future<String> _readResponseBody(HttpClientResponse response) async {
    final bytes = await response.fold<List<int>>(
      <int>[],
      (buffer, data) => buffer..addAll(data),
    );
    return utf8.decode(bytes, allowMalformed: true);
  }

  static void _debugResponse(String label, int statusCode, String body) {
    final preview = body.length <= 500 ? body : body.substring(0, 500);
    debugPrint('$label response code: $statusCode');
    debugPrint('$label response body preview: $preview');
  }
}

class _PortalResponse {
  const _PortalResponse({
    required this.statusCode,
    required this.body,
    this.location,
  });

  final int statusCode;
  final String body;
  final String? location;
}
