import 'package:flutter/material.dart';

import '../models/academic_resource_model.dart';
import '../widgets/academics_widgets.dart';

/// Minimal Interceptor-inspired page for sharing or editing an academic resource.
///
/// Matches the visual hierarchy of [AcademicsScreen] (`share.` / `edit.` header
/// with quiet tappable `Sem X • Branch ▾` context trigger), puts the primary
/// action first, and pins a single CTA at the bottom.
class AcademicsUploadScreen extends StatefulWidget {
  final String initialBranch;
  final int initialSemester;
  final List<String> branches;
  final String universityId;
  final List<String> existingSubjects;
  final String? initialSubject;
  final AcademicResource? editingResource;

  const AcademicsUploadScreen({
    super.key,
    required this.initialBranch,
    required this.initialSemester,
    required this.branches,
    required this.universityId,
    this.existingSubjects = const [],
    this.initialSubject,
    this.editingResource,
  });

  @override
  State<AcademicsUploadScreen> createState() => _AcademicsUploadScreenState();
}

class _AcademicsUploadScreenState extends State<AcademicsUploadScreen> {
  bool _isUploading = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return PopScope(
      canPop: !_isUploading,
      child: Scaffold(
        backgroundColor: cs.surfaceContainerLowest,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final maxWidth = constraints.maxWidth >= 860
                  ? 1140.0
                  : (constraints.maxWidth >= 760 ? 740.0 : 620.0);
              return Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth),
                  child: AcademicUploadComposer(
                    initialBranch: widget.initialBranch,
                    initialSemester: widget.initialSemester,
                    branches: widget.branches,
                    universityId: widget.universityId,
                    existingSubjects: widget.existingSubjects,
                    initialSubject: widget.initialSubject,
                    editingResource: widget.editingResource,
                    isSheet: false,
                    onUploadingChanged: (uploading) {
                      if (mounted && _isUploading != uploading) {
                        setState(() => _isUploading = uploading);
                      }
                    },
                    onPublished: (created) {
                      if (mounted) Navigator.pop(context, created);
                    },
                    onCancel: () {
                      if (mounted && !_isUploading && Navigator.canPop(context)) {
                        Navigator.pop(context);
                      }
                    },
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
