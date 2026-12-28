import 'dart:math' as math;
import '../models/assessment_models.dart';
import '../models/phase2_models.dart';

/// Built-in zero-latency AI fuzzy & phonetic teacher identity resolution engine.
///
/// Links teacher names across typos, transpositions, phonetic spellings
/// (`Philimon` vs `Philemon`, `Shedrach` vs `Shedrack`, `Micheal` vs `Michael`),
/// reversed word orders (`Uguge Dorathy` vs `Dorathy Uguge`), and partial name
/// subsets (1, 2, or 3+ tokens, e.g., `Osakwe Mathias` vs `Osakwe Mathias Chukwuma`)
/// so every teacher's assessments aggregate cleanly under one canonical ID.
class TeacherIdentityMatcher {
  const TeacherIdentityMatcher._();

  static const Set<String> _honorifics = {
    'MR',
    'MRS',
    'MISS',
    'MS',
    'DR',
    'PROF',
    'ENGR',
    'PASTOR',
    'PST',
    'REV',
    'MALLAM',
    'ALHAJI',
    'SIR',
    'MADAM',
    'CHIEF',
    'BRO',
    'SIS',
  };

  /// Normalizes a raw name into uppercase clean alphabetical tokens.
  static List<String> tokenize(String raw) {
    final cleaned = raw
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9\s]'), ' ')
        .trim();
    if (cleaned.isEmpty) return const [];
    return cleaned
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty && !_honorifics.contains(t))
        .toList();
  }

  static String normalizeName(String raw) => tokenize(raw).join(' ');

  /// Extracts an embedded teacher code (in parens, trailing, or leading — e.g.
  /// `"emmauel(23)"`, `"emmanu (23)"`, `"emmanuel 23"`, `"23 emmanyel"`,
  /// `"PRI-01 Emmanuel"`) alongside the cleaned alphabetical teacher name.
  static ({String cleanedName, String extractedCode}) parseNameAndCode(
    String raw,
  ) {
    var working = raw.trim();
    if (working.isEmpty) return (cleanedName: '', extractedCode: '');

    var extractedCode = '';
    // 1. Parenthesized code e.g. "emmauel(23)" or "emmanu (PRI-01)" or "John (1B)"
    final parenMatch =
        RegExp(r'\(\s*([A-Za-z0-9\-/]*\d[A-Za-z0-9\-/]*)\s*\)').firstMatch(working);
    if (parenMatch != null) {
      extractedCode = parenMatch.group(1)!.trim().toUpperCase();
      working = working.replaceRange(parenMatch.start, parenMatch.end, ' ');
    }

    // 2. Tokenize remainder and spot code tokens containing digits (e.g. "23", "PRI-01", "1B")
    final parts = working
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9\-\s]'), ' ')
        .trim()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();

    final nameTokens = <String>[];
    for (final p in parts) {
      final hasDigit = RegExp(r'\d').hasMatch(p);
      final looksLikeCode = hasDigit && RegExp(r'^[A-Z0-9\-]{1,12}$').hasMatch(p);
      if (looksLikeCode && extractedCode.isEmpty) {
        extractedCode = p;
      } else if (!looksLikeCode) {
        final alphaOnly = p.replaceAll(RegExp(r'[^A-Z]'), '');
        if (alphaOnly.isNotEmpty && !_honorifics.contains(alphaOnly)) {
          nameTokens.add(alphaOnly);
        }
      }
    }

    return (
      cleanedName: nameTokens.join(' '),
      extractedCode: extractedCode,
    );
  }

  static bool _codesEqual(String a, String b) {
    final ca = a.trim().toUpperCase();
    final cb = b.trim().toUpperCase();
    if (ca.isEmpty || cb.isEmpty) return false;
    if (ca == cb) return true;
    final na = int.tryParse(ca);
    final nb = int.tryParse(cb);
    return na != null && nb != null && na == nb;
  }

  /// Deterministic canonical key for grouping unlinked teachers consistently.
  static String canonicalKeyFromTokens(List<String> tokens) {
    if (tokens.isEmpty) return 'canon_unknown';
    final sorted = List<String>.from(tokens)..sort();
    return 'canon_${sorted.join('_')}';
  }

  /// Phonetic signature tuned for English & Nigerian/West-African names.
  static String phoneticKey(String token) {
    var s = token.toUpperCase().replaceAll(RegExp(r'[^A-Z]'), '');
    if (s.isEmpty) return '';

    s = s
        .replaceAll('PH', 'F')
        .replaceAll('CK', 'K')
        .replaceAll('CH', 'C')
        .replaceAll('SH', 'S')
        .replaceAll('AE', 'E')
        .replaceAll('EA', 'I')
        .replaceAll('EE', 'I')
        .replaceAll('IE', 'I')
        .replaceAll('EI', 'I')
        .replaceAll('OO', 'U')
        .replaceAll('OU', 'U')
        .replaceAll('GH', 'G')
        .replaceAll('KH', 'K')
        .replaceAll('TH', 'T')
        .replaceAll('Y', 'I')
        .replaceAll('Z', 'S')
        .replaceAll('Q', 'K');

    // Collapse repeated adjacent letters
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i == 0 || s[i] != s[i - 1]) {
        buf.write(s[i]);
      }
    }
    var collapsed = buf.toString();

    // Strip common silent trailing 'H' or 'E' on longer tokens
    if (collapsed.length > 3 && collapsed.endsWith('H')) {
      collapsed = collapsed.substring(0, collapsed.length - 1);
    }
    if (collapsed.length > 4 && collapsed.endsWith('E')) {
      collapsed = collapsed.substring(0, collapsed.length - 1);
    }
    return collapsed;
  }

  /// Optimal String Alignment (Damerau-Levenshtein) similarity in `[0.0, 1.0]`.
  static double damerauLevenshteinSimilarity(String a, String b) {
    if (a == b) return 1.0;
    if (a.isEmpty || b.isEmpty) return 0.0;

    final la = a.length;
    final lb = b.length;
    final d = List.generate(la + 1, (_) => List<int>.filled(lb + 1, 0));

    for (var i = 0; i <= la; i++) {
      d[i][0] = i;
    }
    for (var j = 0; j <= lb; j++) {
      d[0][j] = j;
    }

    for (var i = 1; i <= la; i++) {
      for (var j = 1; j <= lb; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        var val = math.min(
          math.min(d[i - 1][j] + 1, d[i][j - 1] + 1),
          d[i - 1][j - 1] + cost,
        );
        if (i > 1 &&
            j > 1 &&
            a[i - 1] == b[j - 2] &&
            a[i - 2] == b[j - 1]) {
          val = math.min(val, d[i - 2][j - 2] + 1);
        }
        d[i][j] = val;
      }
    }

    final maxLen = math.max(la, lb);
    return (1.0 - (d[la][lb] / maxLen)).clamp(0.0, 1.0);
  }

  /// Jaro-Winkler similarity in `[0.0, 1.0]`.
  static double jaroWinklerSimilarity(String a, String b) {
    if (a == b) return 1.0;
    if (a.isEmpty || b.isEmpty) return 0.0;

    final matchWindow = math.max(0, (math.max(a.length, b.length) ~/ 2) - 1);
    final aMatched = List<bool>.filled(a.length, false);
    final bMatched = List<bool>.filled(b.length, false);
    var matches = 0;

    for (var i = 0; i < a.length; i++) {
      final start = math.max(0, i - matchWindow);
      final end = math.min(i + matchWindow + 1, b.length);
      for (var j = start; j < end; j++) {
        if (bMatched[j] || a[i] != b[j]) continue;
        aMatched[i] = true;
        bMatched[j] = true;
        matches++;
        break;
      }
    }
    if (matches == 0) return 0.0;

    var transpositions = 0;
    var k = 0;
    for (var i = 0; i < a.length; i++) {
      if (!aMatched[i]) continue;
      while (!bMatched[k]) {
        k++;
      }
      if (a[i] != b[k]) transpositions++;
      k++;
    }

    final jaro = ((matches / a.length) +
            (matches / b.length) +
            ((matches - transpositions / 2.0) / matches)) /
        3.0;

    var prefix = 0;
    final maxPrefix = math.min(4, math.min(a.length, b.length));
    for (var i = 0; i < maxPrefix; i++) {
      if (a[i] == b[i]) {
        prefix++;
      } else {
        break;
      }
    }
    return (jaro + prefix * 0.1 * (1.0 - jaro)).clamp(0.0, 1.0);
  }

  static double _diceBigramSimilarity(String a, String b) {
    if (a == b) return 1.0;
    if (a.length < 2 || b.length < 2) return a == b ? 1.0 : 0.0;
    final bigramsA = <String, int>{};
    for (var i = 0; i < a.length - 1; i++) {
      final bg = a.substring(i, i + 2);
      bigramsA[bg] = (bigramsA[bg] ?? 0) + 1;
    }
    var intersection = 0;
    for (var i = 0; i < b.length - 1; i++) {
      final bg = b.substring(i, i + 2);
      final count = bigramsA[bg] ?? 0;
      if (count > 0) {
        bigramsA[bg] = count - 1;
        intersection++;
      }
    }
    final total = (a.length - 1) + (b.length - 1);
    return total == 0 ? 0.0 : (2.0 * intersection) / total;
  }

  static String _consonantSkeleton(String token) {
    final lower = token.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (lower.isEmpty) return '';
    final sb = StringBuffer()..write(lower[0]);
    for (var i = 1; i < lower.length; i++) {
      final ch = lower[i];
      if (!'aeiouy'.contains(ch) && ch != lower[i - 1]) {
        sb.write(ch);
      }
    }
    return sb.toString();
  }

  /// Combined lexical + phonetic + edit-distance + bigram similarity for a single token pair.
  static double tokenSimilarity(String a, String b) {
    if (a == b) return 1.0;
    if (a.isEmpty || b.isEmpty) return 0.0;

    // Initial or strong prefix abbreviation (e.g. "O." / "OSAK")
    if ((a.length == 1 || b.length == 1) && a[0] == b[0]) {
      return 0.72;
    }
    if (a.length >= 3 && b.length >= 3 && (a.startsWith(b) || b.startsWith(a))) {
      final ratio = math.min(a.length, b.length) / math.max(a.length, b.length);
      if (ratio >= 0.65) return 0.90;
    }

    final dl = damerauLevenshteinSimilarity(a, b);
    final jw = jaroWinklerSimilarity(a, b);
    final dice = _diceBigramSimilarity(a, b);
    final pa = phoneticKey(a);
    final pb = phoneticKey(b);
    final phon = (pa.isNotEmpty && pa == pb)
        ? 0.94
        : damerauLevenshteinSimilarity(pa, pb) * 0.92;
    final sa = _consonantSkeleton(a);
    final sb = _consonantSkeleton(b);
    final skel = (sa.length >= 3 && sb.length >= 3 && sa == sb)
        ? 0.90
        : damerauLevenshteinSimilarity(sa, sb) * 0.86;

    return math
        .max(
          math.max(math.max(dl, jw), dice * 0.95),
          math.max(phon, skel),
        )
        .clamp(0.0, 1.0);
  }

  /// Order-invariant, token-count-adaptive similarity in `[0.0, 1.0]`.
  ///
  /// Handles 1 vs 2 vs 3 names (e.g., `"Chukwuma Osakwe"` vs `"Osakwe Mathias Chukwuma"`),
  /// swapped order (`"Uguge Dorathy"` vs `"Dorathy Uguge"`), joined names, and typos.
  static double nameSimilarity(String query, String candidate) {
    final qTokens = tokenize(query);
    final cTokens = tokenize(candidate);
    if (qTokens.isEmpty || cTokens.isEmpty) return 0.0;

    // Exact normalized match or exact token-set match regardless of order
    final qSorted = List<String>.from(qTokens)..sort();
    final cSorted = List<String>.from(cTokens)..sort();
    if (qSorted.join(' ') == cSorted.join(' ')) return 1.0;

    // Concatenated check handles split/merged compound names ("JohnPaul" vs "John Paul")
    final qJoined = qTokens.join('');
    final cJoined = cTokens.join('');
    if (qJoined == cJoined) return 0.99;

    // Greedy maximum bipartite 1-to-1 token pairing
    final pairs = <({int qi, int ci, double score})>[];
    for (var qi = 0; qi < qTokens.length; qi++) {
      for (var ci = 0; ci < cTokens.length; ci++) {
        pairs.add((
          qi: qi,
          ci: ci,
          score: tokenSimilarity(qTokens[qi], cTokens[ci]),
        ));
      }
    }
    pairs.sort((a, b) => b.score.compareTo(a.score));

    final usedQ = <int>{};
    final usedC = <int>{};
    var matchedSum = 0.0;
    var matchedCount = 0;
    final maxPairs = math.min(qTokens.length, cTokens.length);

    for (final p in pairs) {
      if (matchedCount >= maxPairs) break;
      if (usedQ.contains(p.qi) || usedC.contains(p.ci)) continue;
      usedQ.add(p.qi);
      usedC.add(p.ci);
      matchedSum += p.score;
      matchedCount++;
    }

    if (matchedCount == 0) return 0.0;

    // Mean quality of matched tokens relative to the shorter name
    final subsetCoverage = matchedSum / qTokens.length;
    final reverseCoverage = matchedSum / cTokens.length;

    // If officer typed 2 out of 3 names and both match very strongly, keep high score!
    final lengthDiff = (qTokens.length - cTokens.length).abs();
    final base = qTokens.length <= cTokens.length
        ? (subsetCoverage * 0.86 + reverseCoverage * 0.14)
        : (reverseCoverage * 0.86 + subsetCoverage * 0.14);

    // Keep strong single-token typo matches (e.g. "emmanyel" -> "EMMANUEL OKAFOR")
    // close to top while multi-word matches still rank slightly higher.
    final singleTokenPenalty =
        (qTokens.length == 1 && cTokens.length >= 2) ? 0.05 : (lengthDiff * 0.015);
    var tokenBasedScore = (base - singleTokenPenalty).clamp(0.0, 1.0);
    if (qTokens.length == 1 && cTokens.length >= 2) {
      final bestPairScore = pairs.first.score;
      if (bestPairScore >= 0.72) {
        final floor = (bestPairScore * 0.86).clamp(0.0, 0.94);
        if (tokenBasedScore < floor) tokenBasedScore = floor;
      }
    }

    // Blend with joined-string typo resilience when token split/merge occurs
    final joinedLengthRatio =
        math.min(qJoined.length, cJoined.length) /
        math.max(qJoined.length, cJoined.length);
    final joinedScore = joinedLengthRatio >= 0.72
        ? (math.max(
                damerauLevenshteinSimilarity(qJoined, cJoined),
                _diceBigramSimilarity(qJoined, cJoined),
              ) *
              0.94)
        : 0.0;

    return math.max(tokenBasedScore, joinedScore).clamp(0.0, 1.0);
  }

  /// Resolves [enteredName] against the live `public.staff` registry AND
  /// previously recorded canonical teachers in `appraisal_assessments`.
  static NameMatchCandidate resolveIdentity({
    required String enteredName,
    String? staffCode,
    String? department,
    String? subjectGroup,
    required List<StaffMember> staffRegistry,
    required List<AssessmentSubmission> existingSubmissions,
  }) {
    final normalizedQuery = normalizeName(enteredName);
    final qTokens = tokenize(enteredName);
    final normCode = (staffCode ?? '').trim().toUpperCase();
    final normDept = (department ?? '').trim().toUpperCase();
    final normSubj = (subjectGroup ?? '').trim().toUpperCase();

    if (normalizedQuery.isEmpty) {
      return const NameMatchCandidate(
        canonicalKey: 'canon_unknown',
        canonicalName: '',
        confidence: 0.0,
        matchReason: 'Enter teacher name',
      );
    }

    final suggestions = suggestMatches(
      enteredName: enteredName,
      staffCode: normCode,
      department: normDept,
      subjectGroup: normSubj,
      staffRegistry: staffRegistry,
      existingSubmissions: existingSubmissions,
      limit: 3,
    );

    if (suggestions.isNotEmpty) {
      final best = suggestions.first;
      final threshold = qTokens.length == 1 ? 0.82 : 0.78;
      if (best.confidence >= threshold) {
        return best;
      }
    }

    // No strong match yet -> mint deterministic canonical key so future entries
    // with typos or 2/3-name variations automatically cluster to this teacher!
    return NameMatchCandidate(
      canonicalKey: canonicalKeyFromTokens(qTokens),
      canonicalName: normalizedQuery,
      confidence: 1.0,
      matchReason: 'New canonical teacher profile',
      staffCode: normCode,
      department: normDept,
    );
  }

  /// Returns top [limit] live candidate matches ordered by confidence descending.
  ///
  /// Code-First Rule:
  /// - Extracts any embedded code (e.g. `emmauel(23)`, `emmanuel 23`, `23 emmanyel`).
  /// - Looks up staff by code first (`staffCode` or `nightCode`).
  /// - If the code tallies with a teacher but the name is different, still surfaces
  ///   that teacher with [NameMatchCandidate.hasCodeNameMismatch] and a clear warning,
  ///   alongside matching DB names.
  /// - Fallback Floor: if no primary match (`>= 0.55`) exists, includes `30%+`
  ///   (`>= 0.30`) fallback matches; if none reach 30%, returns no fake matches.
  static List<NameMatchCandidate> suggestMatches({
    required String enteredName,
    String? staffCode,
    String? department,
    String? subjectGroup,
    required List<StaffMember> staffRegistry,
    required List<AssessmentSubmission> existingSubmissions,
    int limit = 5,
    double minConfidence = 0.55,
    double fallbackMinConfidence = 0.30,
  }) {
    final parsed = parseNameAndCode(enteredName);
    final explicitCode = (staffCode ?? '').trim().toUpperCase();
    final effectiveCode =
        explicitCode.isNotEmpty ? explicitCode : parsed.extractedCode;
    final queryName = parsed.cleanedName.isNotEmpty
        ? parsed.cleanedName
        : (effectiveCode.isEmpty ? enteredName.trim() : '');

    final qTokens = tokenize(queryName);
    if (qTokens.isEmpty && effectiveCode.isEmpty) return const [];

    final normDept = (department ?? '').trim().toUpperCase();
    final normSubj = (subjectGroup ?? '').trim().toUpperCase();

    final seenKeys = <String>{};
    final codeMatches = <NameMatchCandidate>[];
    final evaluatedNameEntries = <({
      NameMatchCandidate candidate,
      double rawScore,
    })>[];

    bool namesConsistent(String nameA, String nameB) {
      if (nameA.trim().isEmpty) return true;
      final sim = nameSimilarity(nameA, nameB);
      if (sim >= 0.55) return true;
      final ta = tokenize(nameA);
      final tb = tokenize(nameB);
      for (final qa in ta) {
        for (final cb in tb) {
          if (qa.length >= 3 &&
              (cb.startsWith(qa) || qa.startsWith(cb))) {
            return true;
          }
          if (tokenSimilarity(qa, cb) >= 0.72) return true;
        }
      }
      return false;
    }

    // 1. Inspect live `public.staff` registry (Code-First + Name Similarity)
    for (final s in staffRegistry) {
      if (!s.active) continue;
      final key = 'staff_${s.id}';
      seenKeys.add(key);

      final staffDept = s.effectiveDepartment();
      final matchesStaffCode = effectiveCode.isNotEmpty &&
          (_codesEqual(s.staffCode, effectiveCode) ||
              _codesEqual(s.nightCode, effectiveCode));

      var nameScore =
          qTokens.isNotEmpty ? nameSimilarity(queryName, s.name) : 0.0;
      if (qTokens.isNotEmpty && nameScore < 0.75) {
        // Also check 3+ char prefix match (e.g. "emmanu" -> "EMMANUEL")
        final ct = tokenize(s.name);
        for (final qt in qTokens) {
          for (final cTok in ct) {
            if (qt.length >= 3 && cTok.startsWith(qt)) {
              nameScore = math.max(nameScore, 0.78);
            }
          }
        }
      }

      if (matchesStaffCode) {
        final agrees = namesConsistent(queryName, s.name);
        final matchedCodeLabel = _codesEqual(s.nightCode, effectiveCode) &&
                !_codesEqual(s.staffCode, effectiveCode)
            ? s.nightCode.trim().toUpperCase()
            : s.staffCode.trim().toUpperCase();
        final boosted = agrees
            ? (qTokens.isEmpty ? 1.0 : math.max(0.88, nameScore + 0.12))
                .clamp(0.0, 1.0)
            : 0.80;
        codeMatches.add(
          NameMatchCandidate(
            canonicalKey: s.id,
            canonicalName: s.name.trim().toUpperCase(),
            confidence: double.parse(boosted.toStringAsFixed(3)),
            matchReason: agrees
                ? (qTokens.isEmpty
                    ? 'Code $matchedCodeLabel match'
                    : 'Code $matchedCodeLabel match + Name match')
                : 'Code $matchedCodeLabel matches, but typed name is different',
            staffId: s.id,
            staffCode: s.staffCode,
            department: staffDept,
            isCodeMatch: true,
            hasCodeNameMismatch: !agrees,
            codeMismatchWarning: agrees
                ? null
                : 'Number/Code $matchedCodeLabel belongs to ${s.name.trim()}, but the entered name "$queryName" is different.',
          ),
        );
        continue;
      }

      if (qTokens.isEmpty) continue;

      var score = nameScore;
      final reasons = <String>[];
      if (score >= 0.99) {
        reasons.add('Exact name');
      } else if (score >= 0.82) {
        reasons.add('Strong typo/phonetic match');
      } else if (score >= 0.65) {
        reasons.add('Close spelling match');
      } else if (score >= minConfidence) {
        reasons.add('Possible typo/partial match');
      }

      if ((normDept.isNotEmpty && staffDept.contains(normDept)) ||
          (normSubj.isNotEmpty &&
              (staffDept.contains(normSubj) ||
                  s.subjects.toUpperCase().contains(normSubj)))) {
        score = (score + 0.06).clamp(0.0, 1.0);
        reasons.add('Dept match');
      }

      if (score >= fallbackMinConfidence) {
        evaluatedNameEntries.add((
          rawScore: score,
          candidate: NameMatchCandidate(
            canonicalKey: s.id,
            canonicalName: s.name.trim().toUpperCase(),
            confidence: double.parse(score.toStringAsFixed(3)),
            matchReason: reasons.isEmpty
                ? '30%+ fallback match'
                : reasons.join(' + '),
            staffId: s.id,
            staffCode: s.staffCode,
            department: staffDept,
            isFallbackMatch: score < minConfidence,
          ),
        ));
      }
    }

    // 2. Inspect previously submitted canonical teachers in live DB
    if (qTokens.isNotEmpty) {
      final priorTeachers = <String, AssessmentSubmission>{};
      for (final sub in existingSubmissions) {
        final key = sub.canonicalTeacherKey.isNotEmpty
            ? sub.canonicalTeacherKey
            : sub.teacherId;
        if (key.isEmpty || seenKeys.contains('staff_$key')) continue;
        priorTeachers.putIfAbsent(key, () => sub);
      }

      for (final entry in priorTeachers.entries) {
        final sub = entry.value;
        final candName = sub.matchedTeacherName.isNotEmpty
            ? sub.matchedTeacherName
            : sub.enteredTeacherName;
        if (candName.trim().isEmpty) continue;

        var score = nameSimilarity(queryName, candName);
        final reasons = <String>['Prior assessment link'];
        if (effectiveCode.isNotEmpty &&
            _codesEqual(sub.teacherCode, effectiveCode) &&
            score >= fallbackMinConfidence) {
          score = (score + 0.16).clamp(0.0, 1.0);
          reasons.add('Code $effectiveCode');
        }

        if (score >= fallbackMinConfidence) {
          evaluatedNameEntries.add((
            rawScore: score,
            candidate: NameMatchCandidate(
              canonicalKey: entry.key,
              canonicalName: candName.trim().toUpperCase(),
              confidence: double.parse(score.toStringAsFixed(3)),
              matchReason: score < minConfidence
                  ? '30%+ fallback match (${reasons.join(' + ')})'
                  : reasons.join(' + '),
              staffId: sub.staffId,
              staffCode: sub.teacherCode,
              department: sub.department,
              isFallbackMatch: score < minConfidence,
            ),
          ));
        }
      }
    }

    // Primary confident name matches (`>= minConfidence`) first;
    // ONLY fall back to `fallbackMinConfidence` (30%) when no primary name match exists!
    final primaryNames = evaluatedNameEntries
        .where((e) => e.rawScore >= minConfidence)
        .map((e) => e.candidate)
        .toList();
    final nameCandidates = primaryNames.isNotEmpty
        ? primaryNames
        : evaluatedNameEntries
            .where((e) => e.rawScore >= fallbackMinConfidence)
            .map((e) => e.candidate)
            .toList();

    final combined = <NameMatchCandidate>[
      ...codeMatches,
      ...nameCandidates,
    ];

    combined.sort((a, b) {
      if (a.isCodeMatch != b.isCodeMatch) {
        return a.isCodeMatch ? -1 : 1;
      }
      final cmp = b.confidence.compareTo(a.confidence);
      if (cmp != 0) return cmp;
      return a.canonicalName.compareTo(b.canonicalName);
    });
    return combined.take(limit).toList();
  }
}
