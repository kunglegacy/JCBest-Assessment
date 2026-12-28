/// Shared natural ascending numerical staff-code sorting helper.
///
/// Guarantees every screen, dropdown, modal, and sheet in the app displays
/// staff strictly in ascending numerical code order:
///   `1, 2, 3, ..., 9, 10, 50, 100`
/// Prefixed codes like `STF-02`, `NUR-3`, `PRI-10`, `N-5` also sort cleanly
/// by their numeric value, while purely non-numeric codes sort alphabetically
/// at the end.
class StaffCodeSorter {
  static final RegExp _firstNumberPattern = RegExp(r'(\d+)');

  /// Extracts the primary integer value from a staff code, or `null` if the
  /// code contains no digits.
  static int? extractNumericCode(String rawCode) {
    final trimmed = rawCode.trim();
    if (trimmed.isEmpty) return null;
    final direct = int.tryParse(trimmed);
    if (direct != null) return direct;
    final match = _firstNumberPattern.firstMatch(trimmed);
    if (match == null) return null;
    return int.tryParse(match.group(1)!);
  }

  /// Natural ascending numeric comparator for any two staff code strings:
  /// - Numeric codes come before non-numeric codes.
  /// - Numeric codes compare strictly by integer value (`2 < 10 < 50 < 100`).
  /// - Ties (e.g. `02` vs `STF-2`) break naturally by prefix/string order.
  /// - Purely non-numeric codes sort alphabetically at the end.
  static int compareCodes(String a, String b) {
    final cleanA = a.trim().toUpperCase();
    final cleanB = b.trim().toUpperCase();
    if (cleanA == cleanB) return 0;

    final numA = extractNumericCode(cleanA);
    final numB = extractNumericCode(cleanB);

    if (numA != null && numB != null) {
      final numCmp = numA.compareTo(numB);
      if (numCmp != 0) return numCmp;
      // Same numeric value: prefer plain numeric code before prefixed, then alpha
      final isPlainA = int.tryParse(cleanA) != null;
      final isPlainB = int.tryParse(cleanB) != null;
      if (isPlainA != isPlainB) return isPlainA ? -1 : 1;
      return cleanA.compareTo(cleanB);
    }
    if (numA != null) return -1;
    if (numB != null) return 1;
    return cleanA.compareTo(cleanB);
  }

  /// Compares two items by `(code, fallbackName)` in natural ascending code order.
  static int compareByCodeThenName({
    required String codeA,
    required String nameA,
    required String codeB,
    required String nameB,
  }) {
    final codeCmp = compareCodes(codeA, codeB);
    if (codeCmp != 0) return codeCmp;
    return nameA.trim().toLowerCase().compareTo(nameB.trim().toLowerCase());
  }

  /// Returns a new naturally-sorted copy of [codes].
  static List<String> sortedCodes(Iterable<String> codes) {
    final list = codes.toList();
    list.sort(compareCodes);
    return list;
  }
}
