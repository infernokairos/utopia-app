import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';

import '../main.dart';
import '../services/moderation_service.dart';
import '../services/moderator_verification_service.dart';
import '../services/role_service.dart';
import '../services/secure_storage_service.dart';
import '../theme/m3_expressive_theme.dart';
import '../widgets/m3_expressive_shape_loader.dart';
import '../widgets/superuser_badge.dart';
import '../widgets/utopia_snackbar.dart';

enum _VerifyMethod { emailOtp, smsOtp, manual }

class BecomeModeratorScreen extends StatefulWidget {
  const BecomeModeratorScreen({super.key});

  @override
  State<BecomeModeratorScreen> createState() => _BecomeModeratorScreenState();
}

class _BecomeModeratorScreenState extends State<BecomeModeratorScreen> {
  final _service = ModeratorVerificationService.instance;

  _VerifyMethod _method = _VerifyMethod.emailOtp;

  // Email OTP (roll number -> @adityauniversity.in, @acet.ac.in, or @pragati.ac.in)
  final _emailRollController = TextEditingController();
  final _emailOtpController = TextEditingController();
  String _emailCollege = 'aus'; // 'aus', 'acet', or 'pragati'
  bool _emailOtpSent = false;
  String _sentToEmail = '';
  int _emailCooldown = 0;
  Timer? _emailCooldownTimer;

  // SMS OTP
  final _smsRollController = TextEditingController();
  final _smsLast4Controller = TextEditingController();
  final _smsOtpController = TextEditingController();
  String? _phoneVerificationId;
  int? _phoneResendToken;
  bool _smsOtpSent = false;
  PhoneLookupResult? _lookupResult;

  // Manual request
  final _manualNameController = TextEditingController();
  final _manualUniController = TextEditingController();
  final _manualRollController = TextEditingController();
  final _manualBranchController = TextEditingController();
  File? _idCardFile;
  String? _idCardFileName;

  bool _busy = false;
  String? _errorText;
  StreamSubscription<UserModerationState>? _modSub;
  UserModerationState _modState =
      ModerationService.instance.currentCachedState;

  bool get _isAditya => U.isAditya;

  bool get _isPragati =>
      _emailCollege == 'pragati' ||
      _isPragatiValue(U.cachedUniversityId) ||
      _isPragatiValue(U.cachedUniversityName);

  bool get _supportsEmailOtp => _isAditya || _isPragati;

  bool get _supportsSmsOtp => _isAditya;

  String get _emailDomain => switch (_emailCollege) {
        'acet' => 'acet.ac.in',
        'pragati' => 'pragati.ac.in',
        _ => 'adityauniversity.in',
      };

  String get _emailCollegeLabel => switch (_emailCollege) {
        'acet' => 'Aditya College of Engineering & Technology',
        'pragati' => 'Pragati Engineering College',
        _ => 'Aditya University',
      };

  static bool _isAcetValue(String? raw) {
    final s = (raw ?? '').trim().toLowerCase();
    if (s.isEmpty) return false;
    return s == 'acet' ||
        s == 'aec' ||
        s == 'acet.ac.in' ||
        RegExp(r'\bacet\b').hasMatch(s) ||
        s.contains('aditya college of engineering');
  }

  static bool _isPragatiValue(String? raw) {
    final s = (raw ?? '').trim().toLowerCase();
    if (s.isEmpty) return false;
    return s == 'prag' ||
        s == 'pragati' ||
        s == 'pragathi' ||
        s == 'pragati.ac.in' ||
        RegExp(r'\bprag\b').hasMatch(s) ||
        s.contains('pragati') ||
        s.contains('pragathi');
  }

  @override
  void initState() {
    super.initState();
    final user = FirebaseAuth.instance.currentUser;
    _manualNameController.text = user?.displayName ?? '';
    _manualUniController.text = U.cachedUniversityName;

    final userEmail = (user?.email ?? '').trim().toLowerCase();
    if (_isPragatiValue(U.cachedUniversityId) ||
        _isPragatiValue(U.cachedUniversityName) ||
        userEmail.endsWith('@pragati.ac.in')) {
      _emailCollege = 'pragati';
    } else if (_isAcetValue(U.cachedUniversityId) ||
        _isAcetValue(U.cachedUniversityName) ||
        userEmail.endsWith('@acet.ac.in')) {
      _emailCollege = 'acet';
    }

    if (!_supportsEmailOtp) {
      _method = _VerifyMethod.manual;
    }

    _prefillRollAndBranch();

    _modSub = ModerationService.instance
        .streamCurrentUserModeration()
        .listen((state) {
      if (mounted) setState(() => _modState = state);
    });
  }

  Future<void> _prefillRollAndBranch() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    String detectedRoll = '';
    String detectedBranch = '';
    String? detectedCollege;

    try {
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();
      final data = doc.data();
      if (data != null) {
        detectedRoll = (data['rollNumber'] ??
                data['rollNo'] ??
                data['verifiedRollNo'] ??
                '')
            .toString()
            .trim()
            .toUpperCase();
        detectedBranch =
            (data['branch'] ?? data['department'] ?? '').toString().trim();
        for (final key in const [
          'college',
          'selectedUniversityId',
          'universityId',
          'universityName',
          'university',
        ]) {
          final val = data[key]?.toString();
          if (_isPragatiValue(val)) {
            detectedCollege = 'pragati';
            break;
          }
          if (_isAcetValue(val)) {
            detectedCollege = 'acet';
            break;
          }
        }
      }
    } catch (_) {}

    try {
      final creds = await SecureStorageService.getCredentials();
      if (detectedRoll.isEmpty) {
        detectedRoll =
            (creds?['rollNumber'] ?? '').toString().trim().toUpperCase();
      }
      if (detectedCollege == null && _isAditya && _isAcetValue(creds?['college'])) {
        detectedCollege = 'acet';
      }
    } catch (_) {}

    final email = (user.email ?? '').trim().toLowerCase();
    if (email.endsWith('@adityauniversity.in') ||
        email.endsWith('@acet.ac.in') ||
        email.endsWith('@pragati.ac.in')) {
      if (detectedRoll.isEmpty) {
        detectedRoll = email.split('@').first.trim().toUpperCase();
      }
      if (email.endsWith('@pragati.ac.in')) {
        detectedCollege ??= 'pragati';
      } else if (email.endsWith('@acet.ac.in')) {
        detectedCollege ??= 'acet';
      }
    }

    if (!mounted) return;
    if (detectedCollege != null && !_emailOtpSent) {
      setState(() {
        _emailCollege = detectedCollege!;
        if (_method == _VerifyMethod.manual && _supportsEmailOtp) {
          _method = _VerifyMethod.emailOtp;
        }
      });
    }
    if (detectedRoll.isNotEmpty) {
      if (_emailRollController.text.trim().isEmpty) {
        _emailRollController.text = detectedRoll;
      }
      if (_smsRollController.text.trim().isEmpty) {
        _smsRollController.text = detectedRoll;
      }
      if (_manualRollController.text.trim().isEmpty) {
        _manualRollController.text = detectedRoll;
      }
    }
    if (detectedBranch.isNotEmpty &&
        _manualBranchController.text.trim().isEmpty) {
      _manualBranchController.text = detectedBranch;
    }
  }

  @override
  void dispose() {
    _modSub?.cancel();
    _emailCooldownTimer?.cancel();
    _emailRollController.dispose();
    _emailOtpController.dispose();
    _smsRollController.dispose();
    _smsLast4Controller.dispose();
    _smsOtpController.dispose();
    _manualNameController.dispose();
    _manualUniController.dispose();
    _manualRollController.dispose();
    _manualBranchController.dispose();
    super.dispose();
  }

  void _clearError() {
    if (_errorText != null) setState(() => _errorText = null);
  }

  void _setError(String msg) {
    setState(() => _errorText = msg.replaceFirst('Exception: ', ''));
  }

  void _startEmailCooldown() {
    _emailCooldownTimer?.cancel();
    setState(() => _emailCooldown = 45);
    _emailCooldownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_emailCooldown <= 1) {
        t.cancel();
        setState(() => _emailCooldown = 0);
      } else {
        setState(() => _emailCooldown--);
      }
    });
  }

  Future<void> _sendEmailOtp() async {
    if (_busy || _emailCooldown > 0) return;
    _clearError();
    final roll = _emailRollController.text.trim().toUpperCase();
    if (roll.length < 6) {
      _setError('Enter your Roll Number.');
      return;
    }

    setState(() => _busy = true);
    try {
      final result = await _service.requestEmailOtp(
        rollNo: roll,
        college: _emailCollege,
      );
      if (!mounted) return;
      setState(() {
        _emailOtpSent = true;
        _sentToEmail = result.email;
      });
      _startEmailCooldown();
      showUtopiaSnackBar(
        context,
        message: 'OTP sent to ${result.email}',
        tone: UtopiaSnackBarTone.success,
      );
    } catch (e) {
      if (mounted) _setError(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyEmailOtp() async {
    if (_busy) return;
    _clearError();
    final code = _emailOtpController.text.trim();
    if (code.length != 6) {
      _setError('Enter the 6-digit code.');
      return;
    }

    setState(() => _busy = true);
    try {
      await _service.verifyEmailOtp(code: code);
      if (!mounted) return;
      showUtopiaSnackBar(
        context,
        message: 'Verified',
        tone: UtopiaSnackBarTone.success,
      );
    } catch (e) {
      if (mounted) _setError(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startPhoneOtp() async {
    if (_busy) return;
    _clearError();
    final rollNo = _smsRollController.text.trim().toUpperCase();
    final last4 = _smsLast4Controller.text.trim();
    if (rollNo.isEmpty || last4.length != 4) {
      _setError('Enter Roll Number & last 4 digits.');
      return;
    }

    setState(() => _busy = true);
    try {
      final lookup = await _service.lookupPhoneForOtp(
        rollNo: rollNo,
        last4: last4,
      );
      if (!mounted) return;
      setState(() => _lookupResult = lookup);

      final currentPhone = FirebaseAuth.instance.currentUser?.phoneNumber;
      if (currentPhone == lookup.phoneE164) {
        await _service.completePhoneVerification(rollNo: lookup.rollNo);
        if (!mounted) return;
        showUtopiaSnackBar(
          context,
          message: 'Verified',
          tone: UtopiaSnackBarTone.success,
        );
        setState(() => _busy = false);
        return;
      }

      await FirebaseAuth.instance.verifyPhoneNumber(
        phoneNumber: lookup.phoneE164,
        forceResendingToken: _phoneResendToken,
        verificationCompleted: (credential) async {
          await _linkPhoneCredentialAndFinish(credential, lookup.rollNo);
        },
        verificationFailed: (err) {
          if (mounted) {
            setState(() => _busy = false);
            _setError(err.message ?? 'SMS failed.');
          }
        },
        codeSent: (verificationId, resendToken) {
          if (mounted) {
            setState(() {
              _phoneVerificationId = verificationId;
              _phoneResendToken = resendToken;
              _smsOtpSent = true;
              _busy = false;
            });
            showUtopiaSnackBar(
              context,
              message: 'SMS sent to ••••$last4',
              tone: UtopiaSnackBarTone.success,
            );
          }
        },
        codeAutoRetrievalTimeout: (verificationId) {
          _phoneVerificationId = verificationId;
        },
      );
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _setError(e.toString());
      }
    }
  }

  Future<void> _verifyManualSmsOtp() async {
    if (_busy) return;
    _clearError();
    final code = _smsOtpController.text.trim();
    final verId = _phoneVerificationId;
    final rollNo = _lookupResult?.rollNo ?? _smsRollController.text.trim();
    if (verId == null || code.length != 6) {
      _setError('Enter the 6-digit SMS code.');
      return;
    }

    setState(() => _busy = true);
    final credential = PhoneAuthProvider.credential(
      verificationId: verId,
      smsCode: code,
    );
    await _linkPhoneCredentialAndFinish(credential, rollNo);
  }

  Future<void> _linkPhoneCredentialAndFinish(
    PhoneAuthCredential credential,
    String rollNo,
  ) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) throw Exception('Sign in first.');
      try {
        await user.linkWithCredential(credential);
      } on FirebaseAuthException catch (e) {
        if (e.code == 'provider-already-linked') {
          await user.updatePhoneNumber(credential);
        } else if (e.code == 'credential-already-in-use') {
          throw Exception('Phone already linked to another account.');
        } else {
          rethrow;
        }
      }
      await _service.completePhoneVerification(rollNo: rollNo);
      if (!mounted) return;
      showUtopiaSnackBar(
        context,
        message: 'Verified',
        tone: UtopiaSnackBarTone.success,
      );
    } catch (e) {
      if (mounted) _setError(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickIdCardPhoto() async {
    _clearError();
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 85,
      maxWidth: 1800,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _idCardFile = File(picked.path);
      _idCardFileName = picked.name;
    });
  }

  Future<void> _submitManualRequest() async {
    if (_busy) return;
    _clearError();
    final name = _manualNameController.text.trim();
    final uniName = _manualUniController.text.trim();
    final roll = _manualRollController.text.trim();
    final branch = _manualBranchController.text.trim();

    if (name.isEmpty || uniName.isEmpty || roll.isEmpty || _idCardFile == null) {
      _setError('Fill details & attach College ID.');
      return;
    }

    setState(() => _busy = true);
    try {
      await _service.submitManualRequest(
        name: name,
        universityId: U.cachedUniversityId,
        universityName: uniName,
        rollNo: roll,
        branch: branch,
        reason: '',
        idCardFile: _idCardFile!,
        idCardFileName: _idCardFileName ?? 'college_id.jpg',
        isAditya: _isAditya,
      );
      if (!mounted) return;
      setState(() {
        _idCardFile = null;
        _idCardFileName = null;
      });
      showUtopiaSnackBar(
        context,
        message: 'Submitted · 24–48h review',
        tone: UtopiaSnackBarTone.success,
      );
    } catch (e) {
      if (mounted) _setError(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  InputDecoration _flatFieldDecoration({
    required ColorScheme cs,
    required String hint,
    Widget? suffix,
  }) {
    return InputDecoration(
      hintText: hint,
      hintStyle: GoogleFonts.inter(
        color: cs.onSurfaceVariant.withValues(alpha: 0.55),
        fontSize: 14,
        fontWeight: FontWeight.w400,
      ),
      suffixIcon: suffix,
      filled: false,
      isDense: true,
      counterText: '',
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      disabledBorder: InputBorder.none,
    );
  }

  Widget _hairlineDivider(ColorScheme cs) => Divider(
        height: 1,
        thickness: 0.8,
        indent: 18,
        endIndent: 18,
        color: cs.outlineVariant.withValues(alpha: 0.22),
      );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final canUpload = _modState.canUploadAcademics;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => FocusScope.of(context).unfocus(),
      child: Scaffold(
        backgroundColor: cs.surfaceContainerLowest,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: StreamBuilder<ModeratorRequestItem?>(
                stream: _service.streamMyLatestRequest(),
                builder: (context, reqSnap) {
                  final latestReq = reqSnap.data;
                  final hasPendingManual =
                      !canUpload && latestReq?.status == 'pending';

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // ── 1. Quiet Interceptor Header ──
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 14, 20, 12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            IconButton(
                              onPressed:
                                  _busy ? null : () => Navigator.pop(context),
                              icon: const Icon(Icons.arrow_back_rounded),
                              color: cs.onSurface,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              tooltip: 'Back',
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text.rich(
                                    TextSpan(
                                      text: canUpload ? 'verified' : 'verify',
                                      style: GoogleFonts.inter(
                                        color: cs.onSurface,
                                        fontSize: 32,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -1.2,
                                      ),
                                      children: [
                                        TextSpan(
                                          text: '.',
                                          style: TextStyle(color: cs.primary),
                                        ),
                                      ],
                                    ),
                                    maxLines: 1,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    canUpload
                                        ? RoleService.roleLabel(_modState.role)
                                        : (_supportsEmailOtp
                                            ? _emailCollegeLabel
                                            : '24–48h approval'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.inter(
                                      color: cs.onSurfaceVariant,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (_modState.role != AppUserRole.user)
                              RoleBadge(role: _modState.role, size: 20),
                          ],
                        ),
                      ),

                      // ── 2. Body ──
                      Expanded(
                        child: SingleChildScrollView(
                          physics: const BouncingScrollPhysics(),
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (canUpload)
                                _buildVerifiedCard(cs)
                              else if (hasPendingManual)
                                _buildPendingCard(cs, latestReq!)
                              else ...[
                                if (_modState.revokedReason ==
                                    '30_day_inactivity') ...[
                                  _buildQuietNotice(
                                    cs,
                                    icon: Icons.schedule_rounded,
                                    text: '30d inactive · Re-verify',
                                  ),
                                  const SizedBox(height: 12),
                                ] else if (latestReq != null &&
                                    latestReq.status == 'rejected') ...[
                                  _buildQuietNotice(
                                    cs,
                                    icon: Icons.info_outline_rounded,
                                    isError: true,
                                    text: latestReq.rejectionReason.isNotEmpty
                                        ? latestReq.rejectionReason
                                        : 'Previous request rejected',
                                  ),
                                  const SizedBox(height: 12),
                                ],
                                if (_supportsEmailOtp) ...[
                                  _buildSegmentedMethodSwitcher(cs),
                                  const SizedBox(height: 14),
                                ],
                                if (_method == _VerifyMethod.emailOtp)
                                  _buildEmailForm(cs),
                                if (_method == _VerifyMethod.smsOtp)
                                  _buildSmsForm(cs),
                                if (_method == _VerifyMethod.manual)
                                  _buildManualForm(cs),
                                const SizedBox(height: 10),
                                Padding(
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 6),
                                  child: Text(
                                    _method == _VerifyMethod.emailOtp
                                        ? (_emailOtpSent &&
                                                _sentToEmail.isNotEmpty
                                            ? 'Sent to $_sentToEmail · Check Junk/Spam if not in Inbox'
                                            : 'OTP sent to rollnumber@$_emailDomain')
                                        : (_method == _VerifyMethod.smsOtp
                                            ? 'SMS sent to university-linked number'
                                            : 'Manual check · 24–48h'),
                                    style: GoogleFonts.inter(
                                      color: cs.onSurfaceVariant
                                          .withValues(alpha: 0.72),
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),

                      // ── 3. Inline Error + Single Pinned Bottom CTA ──
                      if (!canUpload && !hasPendingManual)
                        _buildPinnedBottomCta(cs),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVerifiedCard(ColorScheme cs) {
    final expiresAt = _modState.moderatorExpiresAt;
    final showCountdown =
        _modState.role == AppUserRole.moderator && expiresAt != null;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              RoleBadge(role: _modState.role, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  RoleService.roleLabel(_modState.role),
                  style: GoogleFonts.inter(
                    color: cs.onSurface,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
              if (_modState.verifiedRollNo.isNotEmpty) ...[
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHigh,
                    borderRadius: M3Shapes.fullRadius,
                  ),
                  child: Text(
                    _modState.verifiedRollNo,
                    style: GoogleFonts.inter(
                      color: cs.onSurface,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: cs.surfaceContainerLow,
              borderRadius: BorderRadius.circular(14),
            ),
            child: showCountdown
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.schedule_rounded,
                              size: 15,
                              color: cs.primary,
                            ),
                            const SizedBox(width: 7),
                            Flexible(
                              child: Text(
                                ModerationService.formatExpiry(expiresAt),
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  color: cs.onSurface,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        'Resets to 30d on upload',
                        style: GoogleFonts.inter(
                          color: cs.onSurfaceVariant,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  )
                : Row(
                    children: [
                      Icon(
                        Icons.verified_outlined,
                        size: 15,
                        color: cs.primary,
                      ),
                      const SizedBox(width: 7),
                      Text(
                        'Academics upload access active',
                        style: GoogleFonts.inter(
                          color: cs.onSurfaceVariant,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildPendingCard(ColorScheme cs, ModeratorRequestItem req) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Icon(Icons.hourglass_top_rounded, color: cs.primary, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Under review',
                  style: GoogleFonts.inter(
                    color: cs.onSurface,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${req.rollNo} · 24–48h',
                  style: GoogleFonts.inter(
                    color: cs.onSurfaceVariant,
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuietNotice(
    ColorScheme cs, {
    required IconData icon,
    required String text,
    bool isError = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: isError
            ? cs.errorContainer.withValues(alpha: 0.7)
            : cs.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            size: 17,
            color: isError ? cs.onErrorContainer : cs.primary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: GoogleFonts.inter(
                color: isError ? cs.onErrorContainer : cs.onSurface,
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSegmentedMethodSwitcher(ColorScheme cs) {
    final items = [
      if (_supportsEmailOtp)
        (_VerifyMethod.emailOtp, 'Uni Mail', Icons.alternate_email_rounded),
      if (_supportsSmsOtp)
        (_VerifyMethod.smsOtp, 'Phone', Icons.sms_outlined),
      (_VerifyMethod.manual, 'ID Card', Icons.badge_outlined),
    ];

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: M3Shapes.fullRadius,
      ),
      child: Row(
        children: items.map((item) {
          final active = _method == item.$1;
          return Expanded(
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: _busy
                    ? null
                    : () {
                        if (_method == item.$1) return;
                        HapticFeedback.selectionClick();
                        setState(() {
                          _errorText = null;
                          _method = item.$1;
                        });
                      },
                borderRadius: M3Shapes.fullRadius,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(
                    vertical: 10,
                    horizontal: 6,
                  ),
                  decoration: BoxDecoration(
                    color: active ? cs.primaryContainer : Colors.transparent,
                    borderRadius: M3Shapes.fullRadius,
                  ),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            item.$3,
                            size: 16,
                            color: active
                                ? cs.onPrimaryContainer
                                : cs.onSurfaceVariant,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            item.$2,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight:
                                  active ? FontWeight.w700 : FontWeight.w500,
                              color: active
                                  ? cs.onPrimaryContainer
                                  : cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildEmailForm(ColorScheme cs) {
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _emailRollController,
            enabled: !_busy,
            onChanged: (_) => _clearError(),
            textCapitalization: TextCapitalization.characters,
            textInputAction:
                _emailOtpSent ? TextInputAction.next : TextInputAction.done,
            style: GoogleFonts.inter(
              color: cs.onSurface,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
            decoration: _flatFieldDecoration(
              cs: cs,
              hint: _emailCollege == 'acet'
                  ? 'Roll number (e.g. 24P31A0500)'
                  : 'Roll number',
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            child: _emailOtpSent
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _hairlineDivider(cs),
                      _buildOtpEntryRow(
                        cs: cs,
                        controller: _emailOtpController,
                        onCompleted: _verifyEmailOtp,
                        resendLabel: _emailCooldown > 0
                            ? '${_emailCooldown}s'
                            : 'Resend',
                        onResend:
                            (_busy || _emailCooldown > 0) ? null : _sendEmailOtp,
                      ),
                    ],
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _buildSmsForm(ColorScheme cs) {
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _smsRollController,
            enabled: !_busy,
            onChanged: (_) => _clearError(),
            textCapitalization: TextCapitalization.characters,
            textInputAction: TextInputAction.next,
            style: GoogleFonts.inter(
              color: cs.onSurface,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
            decoration: _flatFieldDecoration(
              cs: cs,
              hint: 'Roll number',
            ),
          ),
          _hairlineDivider(cs),
          TextField(
            controller: _smsLast4Controller,
            enabled: !_busy,
            onChanged: (_) => _clearError(),
            keyboardType: TextInputType.number,
            textInputAction:
                _smsOtpSent ? TextInputAction.next : TextInputAction.done,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(4),
            ],
            style: GoogleFonts.inter(
              color: cs.onSurface,
              fontSize: 14.5,
              letterSpacing: 2,
            ),
            decoration: _flatFieldDecoration(
              cs: cs,
              hint: 'Last 4 phone digits',
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            child: _smsOtpSent
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _hairlineDivider(cs),
                      _buildOtpEntryRow(
                        cs: cs,
                        controller: _smsOtpController,
                        onCompleted: _verifyManualSmsOtp,
                        resendLabel: 'Resend',
                        onResend: _busy ? null : _startPhoneOtp,
                      ),
                    ],
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _buildOtpEntryRow({
    required ColorScheme cs,
    required TextEditingController controller,
    required VoidCallback onCompleted,
    required String resendLabel,
    required VoidCallback? onResend,
  }) {
    return AutofillGroup(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 48,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  IgnorePointer(
                    child: ListenableBuilder(
                      listenable: controller,
                      builder: (context, _) {
                        final code = controller.text;
                        return Row(
                          children: List.generate(6, (index) {
                            final hasChar = index < code.length;
                            final isCurrent = index == code.length.clamp(0, 5);
                            return Expanded(
                              child: Container(
                                height: 46,
                                margin: EdgeInsets.only(
                                  right: index == 5 ? 0 : 8,
                                ),
                                decoration: BoxDecoration(
                                  color: hasChar
                                      ? cs.surfaceContainerHighest
                                      : cs.surfaceContainerLowest,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: isCurrent
                                        ? cs.onSurface.withValues(alpha: 0.35)
                                        : Colors.transparent,
                                    width: 1.2,
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  hasChar ? code[index] : '',
                                  style: GoogleFonts.inter(
                                    color: cs.onSurface,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            );
                          }),
                        );
                      },
                    ),
                  ),
                  TextField(
                    controller: controller,
                    enabled: !_busy,
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.done,
                    autofillHints: const [AutofillHints.oneTimeCode],
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(6),
                    ],
                    showCursor: false,
                    cursorColor: Colors.transparent,
                    style: const TextStyle(
                      color: Colors.transparent,
                      fontSize: 18,
                    ),
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      counterText: '',
                      contentPadding: EdgeInsets.zero,
                    ),
                    onChanged: (value) {
                      _clearError();
                      if (value.length == 6 && !_busy) {
                        TextInput.finishAutofillContext(shouldSave: false);
                        onCompleted();
                      }
                    },
                    onSubmitted: (value) {
                      if (value.trim().length == 6 && !_busy) {
                        onCompleted();
                      }
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '6-digit code',
                  style: GoogleFonts.inter(
                    color: cs.onSurfaceVariant,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                TextButton(
                  onPressed: onResend,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    resendLabel,
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildManualForm(ColorScheme cs) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          decoration: BoxDecoration(
            color: cs.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _manualNameController,
                enabled: !_busy,
                onChanged: (_) => _clearError(),
                style: GoogleFonts.inter(
                  color: cs.onSurface,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
                decoration: _flatFieldDecoration(cs: cs, hint: 'Full name'),
              ),
              _hairlineDivider(cs),
              TextField(
                controller: _manualUniController,
                enabled: !_busy,
                onChanged: (_) => _clearError(),
                style: GoogleFonts.inter(color: cs.onSurface, fontSize: 14),
                decoration: _flatFieldDecoration(cs: cs, hint: 'College'),
              ),
              _hairlineDivider(cs),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _manualRollController,
                      enabled: !_busy,
                      onChanged: (_) => _clearError(),
                      textCapitalization: TextCapitalization.characters,
                      style:
                          GoogleFonts.inter(color: cs.onSurface, fontSize: 14),
                      decoration:
                          _flatFieldDecoration(cs: cs, hint: 'Roll number'),
                    ),
                  ),
                  SizedBox(
                    height: 24,
                    child: VerticalDivider(
                      width: 1,
                      thickness: 0.8,
                      color: cs.outlineVariant.withValues(alpha: 0.25),
                    ),
                  ),
                  Expanded(
                    child: TextField(
                      controller: _manualBranchController,
                      enabled: !_busy,
                      onChanged: (_) => _clearError(),
                      style:
                          GoogleFonts.inter(color: cs.onSurface, fontSize: 14),
                      decoration: _flatFieldDecoration(cs: cs, hint: 'Branch'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Material(
          color: cs.surfaceContainer,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            onTap: _busy ? null : _pickIdCardPhoto,
            borderRadius: BorderRadius.circular(18),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                children: [
                  Icon(
                    _idCardFile != null
                        ? Icons.check_circle_rounded
                        : Icons.badge_outlined,
                    size: 20,
                    color: _idCardFile != null ? cs.primary : cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _idCardFileName ?? 'Attach ID card',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        color: _idCardFile != null
                            ? cs.onSurface
                            : cs.onSurfaceVariant,
                        fontSize: 14,
                        fontWeight: _idCardFile != null
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: cs.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPinnedBottomCta(ColorScheme cs) {
    late final String label;
    late final VoidCallback onTap;

    if (_method == _VerifyMethod.emailOtp) {
      label = _emailOtpSent ? 'Verify' : 'Send OTP';
      onTap = _emailOtpSent ? _verifyEmailOtp : _sendEmailOtp;
    } else if (_method == _VerifyMethod.smsOtp) {
      label = _smsOtpSent ? 'Verify' : 'Send OTP';
      onTap = _smsOtpSent ? _verifyManualSmsOtp : _startPhoneOtp;
    } else {
      label = 'Submit';
      onTap = _submitManualRequest;
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            child: _errorText != null
                ? Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: cs.errorContainer,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.error_outline_rounded,
                            size: 17,
                            color: cs.onErrorContainer,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _errorText!,
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: cs.onErrorContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          if (_busy)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              decoration: BoxDecoration(
                color: cs.surfaceContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                children: [
                  const M3ExpressiveShapeLoader(size: 32),
                  const SizedBox(width: 14),
                  Text(
                    'Verifying...',
                    style: GoogleFonts.inter(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                  ),
                ],
              ),
            )
          else
            SizedBox(
              width: double.infinity,
              height: 52,
              child: FilledButton(
                onPressed: onTap,
                style: FilledButton.styleFrom(
                  backgroundColor: cs.primary,
                  foregroundColor: cs.onPrimary,
                  shape: const StadiumBorder(),
                ),
                child: Text(
                  label,
                  style: GoogleFonts.inter(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
