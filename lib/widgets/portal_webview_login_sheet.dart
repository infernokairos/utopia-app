import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/attendance_service.dart';

@immutable
class PortalWebViewLoginResult {
  const PortalWebViewLoginResult({
    required this.cookies,
    required this.userAgent,
  });

  final Map<String, String> cookies;
  final String userAgent;
}

/// Interactive visible WebView fallback used only when the background login
/// stalls or is throttled on specific devices (e.g. OEM WebView restrictions or
/// interactive Cloudflare checks).
Future<PortalWebViewLoginResult?> showPortalWebViewLoginSheet(
  BuildContext context, {
  required String portalHost,
  required String loginPath,
  required String college,
  required String rollNumber,
  required String encryptedPassword,
  required String defaultUserAgent,
}) {
  return showModalBottomSheet<PortalWebViewLoginResult>(
    context: context,
    isScrollControlled: true,
    isDismissible: false,
    enableDrag: false,
    backgroundColor: Colors.transparent,
    builder: (sheetCtx) => _PortalWebViewLoginSheet(
      portalHost: portalHost,
      loginPath: loginPath,
      college: college,
      rollNumber: rollNumber,
      encryptedPassword: encryptedPassword,
      defaultUserAgent: defaultUserAgent,
    ),
  );
}

class _PortalWebViewLoginSheet extends StatefulWidget {
  const _PortalWebViewLoginSheet({
    required this.portalHost,
    required this.loginPath,
    required this.college,
    required this.rollNumber,
    required this.encryptedPassword,
    required this.defaultUserAgent,
  });

  final String portalHost;
  final String loginPath;
  final String college;
  final String rollNumber;
  final String encryptedPassword;
  final String defaultUserAgent;

  @override
  State<_PortalWebViewLoginSheet> createState() =>
      _PortalWebViewLoginSheetState();
}

class _PortalWebViewLoginSheetState extends State<_PortalWebViewLoginSheet> {
  String _statusText = 'Loading portal check...';
  bool _completed = false;
  bool _isHandlingPage = false;
  int _submitAttempts = 0;

  void _finishWithResult(PortalWebViewLoginResult? result) {
    if (_completed || !mounted) return;
    _completed = true;
    Navigator.of(context).pop(result);
  }

  Future<void> _handleLoginPage(InAppWebViewController controller) async {
    if (_completed || _isHandlingPage || _submitAttempts >= 2) return;
    _isHandlingPage = true;
    try {
      bool formReady = false;
      const checkFormJs = '''
        (function() {
          var u = document.querySelector('#txtUserId, #txtId2, #txtid2, [id*="txtUserId"], [id*="txtId2"]');
          var p = document.querySelector('#txtPassword, #txtPwd2, #txtpwd2, [id*="txtPassword"], [id*="txtPwd2"]');
          return !!(u && p);
        })();
      ''';
      for (int i = 0; i < 30; i++) {
        if (_completed || !mounted) return;
        final res = await controller.evaluateJavascript(source: checkFormJs);
        if (res == true) {
          formReady = true;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }

      if (!formReady || _completed || !mounted) return;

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

      if (hasTurnstile) {
        if (mounted) {
          setState(() {
            _statusText = 'Complete the security check below if prompted';
          });
        }
        const checkTokenJs =
            'var el = document.querySelector(\'[name="cf-turnstile-response"]\'); el ? el.value : "";';
        for (int i = 0; i < 120; i++) {
          if (_completed || !mounted) return;
          final tokenRes =
              await controller.evaluateJavascript(source: checkTokenJs);
          if (tokenRes != null && tokenRes.toString().trim().isNotEmpty) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 350));
        }
      }

      if (_completed || !mounted) return;
      _submitAttempts += 1;
      if (mounted) {
        setState(() => _statusText = 'Signing in...');
      }

      final encodedRoll = jsonEncode(widget.rollNumber.trim());
      final encodedPwd = jsonEncode(widget.encryptedPassword);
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
    } catch (_) {
      // Allow manual interaction in visible WebView if script injection fails.
    } finally {
      _isHandlingPage = false;
    }
  }

  Future<void> _extractCookiesAndFinish(
    InAppWebViewController controller,
    String currentUrl,
  ) async {
    if (_completed) return;
    try {
      final uaRaw = await controller.evaluateJavascript(
        source: 'navigator.userAgent',
      );
      final resolvedUa = (uaRaw != null && uaRaw.toString().trim().isNotEmpty)
          ? uaRaw.toString().trim()
          : widget.defaultUserAgent;

      final cookieManager = CookieManager.instance();
      var cookiesList = await cookieManager.getCookies(
        url: WebUri('https://${widget.portalHost}'),
      );
      if (cookiesList.isEmpty) {
        cookiesList = await cookieManager.getCookies(url: WebUri(currentUrl));
      }
      final extracted = <String, String>{};
      for (final c in cookiesList) {
        extracted[c.name] = c.value.toString();
      }

      if ((extracted['ASP.NET_SessionId'] ?? '').isNotEmpty &&
          (extracted['frmAuth'] ?? '').isNotEmpty) {
        _finishWithResult(
          PortalWebViewLoginResult(cookies: extracted, userAgent: resolvedUa),
        );
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final height = MediaQuery.sizeOf(context).height * 0.72;

    return Container(
      height: height,
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Verify ${widget.college.toUpperCase()} Portal',
                          style: GoogleFonts.inter(
                            color: cs.onSurface,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _statusText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            color: cs.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () => _finishWithResult(null),
                    child: Text(
                      'Cancel',
                      style: GoogleFonts.inter(
                        color: cs.error,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: cs.outlineVariant.withValues(alpha: 0.35)),
            Expanded(
              child: ClipRRect(
                child: InAppWebView(
                  initialUrlRequest: URLRequest(
                    url: WebUri(
                      'https://${widget.portalHost}${widget.loginPath}',
                    ),
                  ),
                  initialSettings: InAppWebViewSettings(
                    javaScriptEnabled: true,
                    domStorageEnabled: true,
                    databaseEnabled: true,
                    thirdPartyCookiesEnabled: true,
                    javaScriptCanOpenWindowsAutomatically: true,
                  ),
                  onReceivedServerTrustAuthRequest:
                      (controller, challenge) async {
                    if (AttendanceService.isAllowedPortalCertificateHost(
                      challenge.protectionSpace.host,
                    )) {
                      return ServerTrustAuthResponse(
                        action: ServerTrustAuthResponseAction.PROCEED,
                      );
                    }
                    return ServerTrustAuthResponse(
                      action: ServerTrustAuthResponseAction.CANCEL,
                    );
                  },
                  onLoadStop: (controller, url) async {
                    final currentUrl = url?.toString() ?? '';
                    final lowerUrl = currentUrl.toLowerCase();
                    if (lowerUrl.contains('studentmaster.aspx')) {
                      await _extractCookiesAndFinish(controller, currentUrl);
                      return;
                    }
                    await _handleLoginPage(controller);
                  },
                  onRenderProcessGone: (controller, detail) {
                    if (mounted) {
                      setState(() {
                        _statusText = 'WebView restarted — reloading...';
                      });
                    }
                    controller.reload();
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
