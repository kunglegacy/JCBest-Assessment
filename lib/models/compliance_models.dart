import 'dart:convert';
import 'dart:typed_data';

/// Row from shared `public.compliance_checks` table (filtered to `area_id = 'academic'`).
class ComplianceCheckItem {
  const ComplianceCheckItem({
    required this.id,
    required this.areaId,
    required this.name,
    this.checkCode = '',
    this.division = 'Academic',
    this.areaName = 'Academic',
    this.description = '',
    this.orderIndex = 0,
    this.isActive = true,
  });

  final String id;
  final String areaId;
  final String name;
  final String checkCode;
  final String division;
  final String areaName;
  final String description;
  final int orderIndex;
  final bool isActive;

  factory ComplianceCheckItem.fromJson(Map<String, dynamic> json) =>
      ComplianceCheckItem(
        id: (json['id'] ?? '').toString().trim(),
        areaId: (json['area_id'] ?? '').toString().trim(),
        name: (json['name'] ?? '').toString().trim(),
        checkCode: (json['check_code'] ?? json['id'] ?? '').toString().trim(),
        division: (json['division'] ?? 'Academic').toString().trim(),
        areaName: (json['area_name'] ?? 'Academic').toString().trim(),
        description: (json['description'] ?? '').toString().trim(),
        orderIndex: (json['order_index'] as num?)?.toInt() ?? 0,
        isActive: json['is_active'] != false,
      );
}

class MediaEvidenceItem {
  const MediaEvidenceItem({
    required this.id,
    required this.fileName,
    required this.contentType,
    required this.mediaType, // 'image' | 'video'
    required this.originalBytes,
    required this.compressedBytes,
    this.dataBase64 = '',
    this.uploadedUrl = '',
    this.caption = '',
  });

  final String id;
  final String fileName;
  final String contentType;
  final String mediaType;
  final int originalBytes;
  final int compressedBytes;
  final String dataBase64;
  final String uploadedUrl;
  final String caption;

  bool get isUploaded => uploadedUrl.isNotEmpty;

  double get savedPercentage {
    if (originalBytes <= 0 || compressedBytes >= originalBytes) return 0;
    return ((originalBytes - compressedBytes) / originalBytes) * 100.0;
  }

  String get formattedSizeSummary {
    String fmt(int b) {
      if (b >= 1024 * 1024) {
        return '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
      }
      return '${(b / 1024).round()} KB';
    }

    if (originalBytes > compressedBytes && originalBytes > 0) {
      return '${fmt(originalBytes)} → ${fmt(compressedBytes)} (-${savedPercentage.round()}%)';
    }
    return fmt(compressedBytes);
  }

  Uint8List? decodePreviewBytes() {
    if (dataBase64.isEmpty) return null;
    try {
      final clean =
          dataBase64.contains(',') ? dataBase64.split(',').last : dataBase64;
      return base64Decode(clean);
    } catch (_) {
      return null;
    }
  }

  MediaEvidenceItem copyWith({
    String? uploadedUrl,
    String? dataBase64,
    String? caption,
  }) {
    return MediaEvidenceItem(
      id: id,
      fileName: fileName,
      contentType: contentType,
      mediaType: mediaType,
      originalBytes: originalBytes,
      compressedBytes: compressedBytes,
      dataBase64: dataBase64 ?? this.dataBase64,
      uploadedUrl: uploadedUrl ?? this.uploadedUrl,
      caption: caption ?? this.caption,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'fileName': fileName,
        'contentType': contentType,
        'mediaType': mediaType,
        'originalBytes': originalBytes,
        'compressedBytes': compressedBytes,
        'dataBase64': dataBase64,
        'uploadedUrl': uploadedUrl,
        'caption': caption,
      };

  factory MediaEvidenceItem.fromJson(Map<String, dynamic> json) {
    return MediaEvidenceItem(
      id: (json['id'] as String?) ?? '',
      fileName: (json['fileName'] as String?) ?? 'evidence',
      contentType: (json['contentType'] as String?) ?? 'image/jpeg',
      mediaType: (json['mediaType'] as String?) ?? 'image',
      originalBytes: (json['originalBytes'] as num?)?.toInt() ?? 0,
      compressedBytes: (json['compressedBytes'] as num?)?.toInt() ?? 0,
      dataBase64: (json['dataBase64'] as String?) ?? '',
      uploadedUrl: (json['uploadedUrl'] as String?) ?? '',
      caption: (json['caption'] as String?) ?? '',
    );
  }
}

/// Maps directly to the shared `public.compliance_reports` Postgres table.
class ComplianceReport {
  const ComplianceReport({
    required this.id,
    required this.reportNumber,
    required this.reporterName,
    required this.reporterRole,
    required this.incidentDate,
    required this.weekNumber,
    required this.term,
    required this.exception,
    required this.effect,
    this.severity = 'MEDIUM',
    this.category = 'CONDUCT',
    this.division = 'Academic',
    this.targetType = 'staff',
    this.violationLevel = 1,
    this.reportedBy,
    this.reporterId,
    this.reportingOfficer = '',
    this.staffId,
    this.staffName = '',
    this.staffCode = '',
    this.staffCategory = '',
    this.checkId,
    this.classId,
    this.className = '',
    this.subjectId,
    this.subject = '',
    this.exceptionText = '',
    this.exceptionTags = const [],
    this.effectText = '',
    this.effectTags = const [],
    this.complianceCheck = 'APPRAISAL_FIELD_EXCEPTION',
    this.evidenceUrl = '',
    this.evidenceType = 'none',
    this.evidenceUrls = const [],
    this.evidenceTypes = const [],
    this.status = 'OPEN',
    this.reviewStatus = 'UNSEEN',
    this.isSeen = false,
    this.staffGroup = '',
    this.role = '',
    this.department = '',
    this.assignedLocation = '',
    this.evidenceName = '',
    this.session = '2026/2027',
    this.evidenceNotes = const [],
    this.pendingMedia = const [],
    this.synced = true,
    this.createdAt,
  });

  final String id;
  final String reportNumber;
  final String reporterName;
  final String reporterRole;
  final DateTime incidentDate;
  final int weekNumber;
  final String term;
  final String exception;
  final String effect;
  final String severity;
  final String category;
  final String division;
  final String targetType;
  final int violationLevel;

  final String? reportedBy;
  final String? reporterId;
  final String reportingOfficer;
  final String? staffId;
  final String staffName;
  final String staffCode;
  final String staffCategory;
  final String? checkId;
  final String? classId;
  final String className;
  final String? subjectId;
  final String subject;
  final String exceptionText;
  final List<String> exceptionTags;
  final String effectText;
  final List<String> effectTags;
  final String complianceCheck;
  final String evidenceUrl;
  final String evidenceType;
  final List<String> evidenceUrls;
  final List<String> evidenceTypes;
  final String status;
  final String reviewStatus;
  final bool isSeen;
  final String staffGroup;
  final String role;
  final String department;
  final String assignedLocation;
  final String evidenceName;
  final String session;
  final List<Map<String, dynamic>> evidenceNotes;

  /// Offline-queued local compressed media awaiting cloud evidence upload.
  final List<MediaEvidenceItem> pendingMedia;
  final bool synced;
  final DateTime? createdAt;

  ComplianceReport copyWith({
    String? evidenceUrl,
    String? evidenceType,
    List<String>? evidenceUrls,
    List<String>? evidenceTypes,
    String? evidenceName,
    List<Map<String, dynamic>>? evidenceNotes,
    List<MediaEvidenceItem>? pendingMedia,
    bool? synced,
  }) {
    return ComplianceReport(
      id: id,
      reportNumber: reportNumber,
      reporterName: reporterName,
      reporterRole: reporterRole,
      incidentDate: incidentDate,
      weekNumber: weekNumber,
      term: term,
      exception: exception,
      effect: effect,
      severity: severity,
      category: category,
      division: division,
      targetType: targetType,
      violationLevel: violationLevel,
      reportedBy: reportedBy,
      reporterId: reporterId,
      reportingOfficer: reportingOfficer,
      staffId: staffId,
      staffName: staffName,
      staffCode: staffCode,
      staffCategory: staffCategory,
      checkId: checkId,
      classId: classId,
      className: className,
      subjectId: subjectId,
      subject: subject,
      exceptionText: exceptionText,
      exceptionTags: exceptionTags,
      effectText: effectText,
      effectTags: effectTags,
      complianceCheck: complianceCheck,
      evidenceUrl: evidenceUrl ?? this.evidenceUrl,
      evidenceType: evidenceType ?? this.evidenceType,
      evidenceUrls: evidenceUrls ?? this.evidenceUrls,
      evidenceTypes: evidenceTypes ?? this.evidenceTypes,
      status: status,
      reviewStatus: reviewStatus,
      isSeen: isSeen,
      staffGroup: staffGroup,
      role: role,
      department: department,
      assignedLocation: assignedLocation,
      evidenceName: evidenceName ?? this.evidenceName,
      session: session,
      evidenceNotes: evidenceNotes ?? this.evidenceNotes,
      pendingMedia: pendingMedia ?? this.pendingMedia,
      synced: synced ?? this.synced,
      createdAt: createdAt,
    );
  }

  static final RegExp _uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  static bool isValidUuid(String? value) =>
      value != null && _uuidPattern.hasMatch(value.trim());

  /// Normalizes term labels (e.g. "FIRST TERM 2026/2027" -> "First Term")
  /// so Appraisal submissions match Compliance Web & Android term filters.
  static String normalizeTermLabel(String rawTerm) {
    final lower = rawTerm.trim().toLowerCase();
    if (lower.contains('second') || lower.startsWith('2nd')) {
      return 'Second Term';
    }
    if (lower.contains('third') || lower.startsWith('3rd')) {
      return 'Third Term';
    }
    return 'First Term';
  }

  /// Exact snake_case payload matching `public.compliance_reports` in Postgres.
  Map<String, dynamic> toDbInsertJson() {
    final dateStr = incidentDate.toIso8601String().split('T').first;
    final cleanUrls = evidenceUrls.where((u) => u.isNotEmpty).toList();
    final primaryUrl =
        evidenceUrl.isNotEmpty ? evidenceUrl : (cleanUrls.firstOrNull ?? '');
    final safeWeek = weekNumber.clamp(1, 12);
    const validDivisions = {'Academic', 'CDS', 'Operation', 'Operations', 'Discipline'};
    final safeDivision = validDivisions.contains(division) ? division : 'Academic';
    final canonicalTerm = normalizeTermLabel(term);
    final safeSeverity = severity.trim().isNotEmpty ? severity.trim().toUpperCase() : 'MEDIUM';
    return {
      if (isValidUuid(id)) 'id': id.trim(),
      'report_number': reportNumber,
      'reporter_name': reporterName,
      'reporter_role': reporterRole,
      'incident_date': dateStr,
      'week_number': safeWeek,
      'term': canonicalTerm,
      'exception': exception,
      'effect': effect,
      'severity': safeSeverity,
      'category': category,
      'division': safeDivision,
      'target_type': targetType,
      'violation_level': violationLevel.clamp(1, 5),
      if (isValidUuid(reportedBy)) 'reported_by': reportedBy!.trim(),
      if (isValidUuid(reporterId)) 'reporter_id': reporterId!.trim(),
      'reporting_officer':
          reportingOfficer.isNotEmpty ? reportingOfficer : reporterName,
      'date': dateStr,
      if (isValidUuid(staffId)) 'staff_id': staffId!.trim(),
      'staff_name': staffName,
      'staff_code': staffCode,
      if (staffCategory.isNotEmpty) 'staff_category': staffCategory,
      if (checkId != null && checkId!.isNotEmpty) 'check_id': checkId,
      if (isValidUuid(classId)) 'class_id': classId!.trim(),
      if (className.isNotEmpty) 'class_name': className,
      if (isValidUuid(subjectId)) 'subject_id': subjectId!.trim(),
      if (subject.isNotEmpty) 'subject': subject,
      'exception_text': exceptionText.isNotEmpty ? exceptionText : exception,
      'exception_tags': exceptionTags,
      'effect_text': effectText.isNotEmpty ? effectText : effect,
      'effect_tags': effectTags,
      'compliance_check': complianceCheck,
      if (primaryUrl.isNotEmpty) 'evidence_url': primaryUrl,
      'evidence_type': evidenceType,
      if (cleanUrls.isNotEmpty) 'evidence_urls': cleanUrls,
      if (evidenceTypes.isNotEmpty) 'evidence_types': evidenceTypes,
      'status': status,
      'review_status': reviewStatus,
      'is_seen': isSeen,
      if (staffGroup.isNotEmpty) 'staff_group': staffGroup,
      if (role.isNotEmpty) 'role': role,
      if (department.isNotEmpty) 'department': department,
      if (assignedLocation.isNotEmpty) 'assigned_location': assignedLocation,
      if (evidenceName.isNotEmpty) 'evidence_name': evidenceName,
      'session': session,
      'evidence_notes': evidenceNotes,
    };
  }

  Map<String, dynamic> toLocalJson() => {
        ...toDbInsertJson(),
        'synced': synced,
        'created_at': (createdAt ?? DateTime.now().toUtc()).toIso8601String(),
        'pending_media': pendingMedia.map((m) => m.toJson()).toList(),
      };

  factory ComplianceReport.fromJson(Map<String, dynamic> json) {
    final rawDate =
        (json['incident_date'] ?? json['date']) as String? ?? '';
    final parsedDate = DateTime.tryParse(rawDate) ?? DateTime.now();
    return ComplianceReport(
      id: (json['id'] ?? '').toString(),
      reportNumber: (json['report_number'] as String?) ?? '',
      reporterName: (json['reporter_name'] as String?) ?? '',
      reporterRole: (json['reporter_role'] as String?) ?? 'Directorate Officer',
      incidentDate: parsedDate,
      weekNumber: (json['week_number'] as num?)?.toInt() ?? 1,
      term: (json['term'] as String?) ?? '',
      exception: (json['exception'] as String?) ?? '',
      effect: (json['effect'] as String?) ?? '',
      severity: (json['severity'] as String?) ?? 'MEDIUM',
      category: (json['category'] as String?) ?? 'CONDUCT',
      division: (json['division'] as String?) ?? 'Academic',
      targetType: (json['target_type'] as String?) ?? 'staff',
      violationLevel: (json['violation_level'] as num?)?.toInt() ?? 1,
      reportedBy: json['reported_by'] as String?,
      reporterId: json['reporter_id'] as String?,
      reportingOfficer: (json['reporting_officer'] as String?) ?? '',
      staffId: json['staff_id'] as String?,
      staffName: (json['staff_name'] as String?) ?? '',
      staffCode: (json['staff_code'] as String?) ?? '',
      staffCategory: (json['staff_category'] as String?) ?? '',
      checkId: json['check_id'] as String?,
      classId: json['class_id'] as String?,
      className: (json['class_name'] as String?) ?? '',
      subjectId: json['subject_id'] as String?,
      subject: (json['subject'] as String?) ?? '',
      exceptionText: (json['exception_text'] as String?) ?? '',
      exceptionTags: ((json['exception_tags'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      effectText: (json['effect_text'] as String?) ?? '',
      effectTags: ((json['effect_tags'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      complianceCheck: (json['compliance_check'] as String?) ??
          'APPRAISAL_FIELD_EXCEPTION',
      evidenceUrl: (json['evidence_url'] as String?) ?? '',
      evidenceType: (json['evidence_type'] as String?) ?? 'none',
      evidenceUrls: ((json['evidence_urls'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      evidenceTypes: ((json['evidence_types'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      status: (json['status'] as String?) ?? 'OPEN',
      reviewStatus: (json['review_status'] as String?) ?? 'UNSEEN',
      isSeen: (json['is_seen'] as bool?) ?? false,
      staffGroup: (json['staff_group'] as String?) ?? '',
      role: (json['role'] as String?) ?? '',
      department: (json['department'] as String?) ?? '',
      assignedLocation: (json['assigned_location'] as String?) ?? '',
      evidenceName: (json['evidence_name'] as String?) ?? '',
      session: (json['session'] as String?) ?? '2026/2027',
      evidenceNotes: ((json['evidence_notes'] as List<dynamic>?) ?? const [])
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList(),
      pendingMedia: ((json['pending_media'] as List<dynamic>?) ?? const [])
          .whereType<Map>()
          .map((m) => MediaEvidenceItem.fromJson(Map<String, dynamic>.from(m)))
          .toList(),
      synced: (json['synced'] as bool?) ?? true,
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'].toString())
          : null,
    );
  }
}
