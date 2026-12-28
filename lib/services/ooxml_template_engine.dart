import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// Surgical OOXML (`.xlsx`) template patcher & reader built on `package:archive`
/// and `package:xml`.
///
/// Unlike full re-encoders (`package:excel`), this engine edits ONLY the exact
/// `<row>` / `<c>` data & formula cells inside the official template worksheets
/// while leaving 100% of `styles.xml`, `theme/*`, `drawings/*`, `media/*`,
/// column widths, row heights, colors, borders, alignments, and calculation
/// formulas intact.
class OoxmlTemplateWorkbook {
  OoxmlTemplateWorkbook._({
    required Map<String, Uint8List> rawEntries,
    required XmlDocument workbookDoc,
    required XmlDocument workbookRelsDoc,
    required XmlDocument contentTypesDoc,
  })  : _entries = rawEntries,
        _workbookDoc = workbookDoc,
        _workbookRelsDoc = workbookRelsDoc,
        _contentTypesDoc = contentTypesDoc;

  static const String nsMain =
      'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
  static const String nsRelDoc =
      'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
  static const String nsRelPkg =
      'http://schemas.openxmlformats.org/package/2006/relationships';
  static const String nsWorksheetRel =
      'http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet';
  static const String ctWorksheet =
      'application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml';

  final Map<String, Uint8List> _entries;
  final XmlDocument _workbookDoc;
  final XmlDocument _workbookRelsDoc;
  final XmlDocument _contentTypesDoc;
  final Map<String, OoxmlSheetEditor> _openSheets = {};
  XmlDocument? _stylesDoc;
  final Map<String, String> _lockedStyleCache = {};
  final Map<String, String> _unlockedStyleCache = {};

  XmlDocument? _ensureStylesDoc() {
    if (_stylesDoc != null) return _stylesDoc;
    final raw = _entries['xl/styles.xml'];
    if (raw == null) return null;
    _stylesDoc = XmlDocument.parse(utf8.decode(raw));
    return _stylesDoc;
  }

  /// Returns an XF style index matching [baseStyleIdx] (or `'0'` if null) with
  /// `<protection locked="0|1"/>` configured explicitly. Clones `<xf>` in
  /// `xl/styles.xml` on first request and caches the mapping.
  String? protectionVariantStyle(
    String? baseStyleIdx, {
    required bool locked,
  }) {
    final doc = _ensureStylesDoc();
    if (doc == null) return baseStyleIdx;
    final key = (baseStyleIdx ?? '0').trim();
    final cache = locked ? _lockedStyleCache : _unlockedStyleCache;
    final cached = cache[key];
    if (cached != null) return cached;

    final cellXfs = doc.rootElement.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'cellXfs')
        .firstOrNull;
    if (cellXfs == null) return baseStyleIdx;

    final xfs =
        cellXfs.children.whereType<XmlElement>().where((e) => e.localName == 'xf').toList();
    final srcIdx = int.tryParse(key) ?? 0;
    if (srcIdx < 0 || srcIdx >= xfs.length) return baseStyleIdx;

    final srcXf = xfs[srcIdx];
    final hasApplyProtection = srcXf.getAttribute('applyProtection') == '1';
    final existingProt = srcXf.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'protection')
        .firstOrNull;
    final protAttr = existingProt?.getAttribute('locked');
    final alreadyMatches = hasApplyProtection &&
        (locked ? protAttr == '1' : protAttr == '0');
    if (alreadyMatches) {
      cache[key] = key;
      return key;
    }

    final cloned = srcXf.copy();
    cloned.setAttribute('applyProtection', '1');
    cloned.children.removeWhere(
      (n) => n is XmlElement && n.localName == 'protection',
    );
    cloned.children.add(
      XmlElement(
        XmlName('protection'),
        [
          XmlAttribute(XmlName('locked'), locked ? '1' : '0'),
          XmlAttribute(XmlName('hidden'), '0'),
        ],
      ),
    );
    cellXfs.children.add(cloned);
    final newIdx = '${xfs.length}';
    cellXfs.setAttribute('count', '${xfs.length + 1}');
    cache[key] = newIdx;
    return newIdx;
  }

  /// Decodes an official `.xlsx` template byte buffer into an editable OOXML
  /// workbook without disturbing styles, drawings, media, or formulas.
  factory OoxmlTemplateWorkbook.fromBytes(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final entries = <String, Uint8List>{};
    for (final file in archive) {
      if (!file.isFile) continue;
      final name = file.name;
      // Drop stale calcChain and broken externalLinks so Excel recalculates cleanly.
      if (name == 'xl/calcChain.xml' || name.startsWith('xl/externalLinks/')) {
        continue;
      }
      final content = file.content;
      entries[name] = content is Uint8List
          ? Uint8List.fromList(content)
          : Uint8List.fromList(content as List<int>);
    }

    final wbXml = utf8.decode(entries['xl/workbook.xml']!);
    final relsXml = utf8.decode(entries['xl/_rels/workbook.xml.rels']!);
    final ctXml = utf8.decode(entries['[Content_Types].xml']!);

    final workbookDoc = XmlDocument.parse(wbXml);
    final workbookRelsDoc = XmlDocument.parse(relsXml);
    final contentTypesDoc = XmlDocument.parse(ctXml);

    final instance = OoxmlTemplateWorkbook._(
      rawEntries: entries,
      workbookDoc: workbookDoc,
      workbookRelsDoc: workbookRelsDoc,
      contentTypesDoc: contentTypesDoc,
    );
    instance._stripExternalLinksAndForceRecalc();
    return instance;
  }

  void _stripExternalLinksAndForceRecalc() {
    // Clean [Content_Types].xml overrides for calcChain / externalLinks
    final ctRoot = _contentTypesDoc.rootElement;
    ctRoot.children.removeWhere((n) {
      if (n is! XmlElement) return false;
      final pn = n.getAttribute('PartName') ?? '';
      return pn.contains('calcChain') || pn.contains('externalLink');
    });

    // Clean xl/_rels/workbook.xml.rels
    final relsRoot = _workbookRelsDoc.rootElement;
    relsRoot.children.removeWhere((n) {
      if (n is! XmlElement) return false;
      final tgt = n.getAttribute('Target') ?? '';
      final typ = n.getAttribute('Type') ?? '';
      return tgt.contains('calcChain') ||
          tgt.contains('externalLink') ||
          typ.contains('calcChain') ||
          typ.contains('externalLink');
    });

    // Clean externalReferences & broken definedNames; force fullCalcOnLoad="1"
    final wbRoot = _workbookDoc.rootElement;
    wbRoot.children.removeWhere(
      (n) => n is XmlElement && n.localName == 'externalReferences',
    );
    for (final dnParent in wbRoot.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'definedNames')
        .toList()) {
      dnParent.children.removeWhere((n) {
        if (n is! XmlElement) return false;
        final txt = n.innerText;
        return txt.contains('[') || txt.contains('#REF!');
      });
      if (dnParent.children.whereType<XmlElement>().isEmpty) {
        wbRoot.children.remove(dnParent);
      }
    }

    var calcPr = wbRoot.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'calcPr')
        .firstOrNull;
    if (calcPr == null) {
      calcPr = XmlElement(XmlName('calcPr'));
      wbRoot.children.add(calcPr);
    }
    calcPr.setAttribute('fullCalcOnLoad', '1');
  }

  /// Lists all worksheet names currently registered in `xl/workbook.xml`.
  List<String> get sheetNames {
    final sheetsEl = _sheetsElement;
    return sheetsEl.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'sheet')
        .map((e) => e.getAttribute('name') ?? '')
        .where((n) => n.isNotEmpty)
        .toList();
  }

  XmlElement get _sheetsElement => _workbookDoc.rootElement.children
      .whereType<XmlElement>()
      .firstWhere((e) => e.localName == 'sheets');

  Map<String, String> _relIdToTarget() {
    final map = <String, String>{};
    for (final rel in _workbookRelsDoc.rootElement.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'Relationship')) {
      final id = rel.getAttribute('Id') ?? '';
      final tgt = (rel.getAttribute('Target') ?? '').replaceFirst(RegExp(r'^/+'), '');
      if (id.isNotEmpty && tgt.isNotEmpty) {
        map[id] = tgt.startsWith('xl/') ? tgt : 'xl/$tgt';
      }
    }
    return map;
  }

  String? _targetForSheet(String sheetName) {
    final relMap = _relIdToTarget();
    for (final s in _sheetsElement.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'sheet')) {
      if (s.getAttribute('name') == sheetName) {
        final rid = s.getAttribute('r:id') ??
            s.getAttribute('id', namespace: nsRelDoc) ??
            '';
        return relMap[rid];
      }
    }
    return null;
  }

  /// Opens a worksheet by exact name for surgical editing.
  OoxmlSheetEditor sheet(String sheetName) {
    final existing = _openSheets[sheetName];
    if (existing != null) return existing;

    final target = _targetForSheet(sheetName);
    if (target == null || !_entries.containsKey(target)) {
      throw StateError('Worksheet "$sheetName" not found in template workbook.');
    }
    final doc = XmlDocument.parse(utf8.decode(_entries[target]!));
    final editor = OoxmlSheetEditor._(
      workbook: this,
      name: sheetName,
      archivePath: target,
      doc: doc,
    );
    _openSheets[sheetName] = editor;
    return editor;
  }

  /// Clones an existing worksheet (preserving 100% of its XML layout, styles,
  /// column widths, row heights, borders, merged cells, and formulas) under a
  /// new unique tab name and returns its editor.
  OoxmlSheetEditor cloneSheet({
    required String sourceSheetName,
    required String desiredNewName,
  }) {
    final sourceTarget = _targetForSheet(sourceSheetName);
    if (sourceTarget == null || !_entries.containsKey(sourceTarget)) {
      throw StateError('Source worksheet "$sourceSheetName" not found.');
    }

    // Flush any edits made to sourceSheet before cloning
    final sourceBytes = _openSheets.containsKey(sourceSheetName)
        ? Uint8List.fromList(utf8.encode(_openSheets[sourceSheetName]!.toXmlString()))
        : _entries[sourceTarget]!;

    final safeName = makeUniqueSheetName(desiredNewName, sheetNames.toSet());

    // Allocate next sheet file path (`xl/worksheets/sheet<N>.xml`)
    var maxSheetNum = 0;
    for (final key in _entries.keys) {
      final m = RegExp(r'^xl/worksheets/sheet(\d+)\.xml$').firstMatch(key);
      if (m != null) {
        final n = int.parse(m.group(1)!);
        if (n > maxSheetNum) maxSheetNum = n;
      }
    }
    final nextSheetNum = maxSheetNum + 1;
    final newRelTarget = 'worksheets/sheet$nextSheetNum.xml';
    final newArchivePath = 'xl/$newRelTarget';

    // Allocate next rId
    var maxRId = 0;
    for (final rel in _workbookRelsDoc.rootElement.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'Relationship')) {
      final id = rel.getAttribute('Id') ?? '';
      final m = RegExp(r'^rId(\d+)$').firstMatch(id);
      if (m != null) {
        final n = int.parse(m.group(1)!);
        if (n > maxRId) maxRId = n;
      }
    }
    final newRId = 'rId${maxRId + 1}';

    // Allocate next sheetId
    var maxSheetId = 0;
    for (final s in _sheetsElement.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'sheet')) {
      final sid = int.tryParse(s.getAttribute('sheetId') ?? '') ?? 0;
      if (sid > maxSheetId) maxSheetId = sid;
    }
    final newSheetId = maxSheetId + 1;

    // 1. Copy XML bytes & clear tabSelected so only first tab is selected
    final clonedDoc = XmlDocument.parse(utf8.decode(sourceBytes));
    for (final sv in clonedDoc.findAllElements('sheetView')) {
      sv.removeAttribute('tabSelected');
    }
    _entries[newArchivePath] = Uint8List.fromList(
      utf8.encode(clonedDoc.toXmlString(pretty: false)),
    );

    // 2. Register Relationship in xl/_rels/workbook.xml.rels
    _workbookRelsDoc.rootElement.children.add(
      XmlElement(
        XmlName('Relationship'),
        [
          XmlAttribute(XmlName('Id'), newRId),
          XmlAttribute(XmlName('Type'), nsWorksheetRel),
          XmlAttribute(XmlName('Target'), newRelTarget),
        ],
      ),
    );

    // 3. Register <sheet> in xl/workbook.xml
    _sheetsElement.children.add(
      XmlElement(
        XmlName('sheet'),
        [
          XmlAttribute(XmlName('name'), safeName),
          XmlAttribute(XmlName('sheetId'), '$newSheetId'),
          XmlAttribute(XmlName('id', 'r'), newRId),
        ],
      ),
    );

    // 4. Register Override in [Content_Types].xml
    _contentTypesDoc.rootElement.children.add(
      XmlElement(
        XmlName('Override'),
        [
          XmlAttribute(XmlName('PartName'), '/$newArchivePath'),
          XmlAttribute(XmlName('ContentType'), ctWorksheet),
        ],
      ),
    );

    final editor = OoxmlSheetEditor._(
      workbook: this,
      name: safeName,
      archivePath: newArchivePath,
      doc: clonedDoc,
    );
    _openSheets[safeName] = editor;
    return editor;
  }

  /// Removes a worksheet cleanly from `workbook.xml`, `workbook.xml.rels`,
  /// `[Content_Types].xml`, and the archive map.
  void deleteSheet(String sheetName) {
    final target = _targetForSheet(sheetName);
    String? ridToRemove;
    for (final s in _sheetsElement.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'sheet')
        .toList()) {
      if (s.getAttribute('name') == sheetName) {
        ridToRemove = s.getAttribute('r:id') ??
            s.getAttribute('id', namespace: nsRelDoc);
        _sheetsElement.children.remove(s);
        break;
      }
    }
    if (ridToRemove != null) {
      _workbookRelsDoc.rootElement.children.removeWhere(
        (n) => n is XmlElement && n.getAttribute('Id') == ridToRemove,
      );
    }
    if (target != null) {
      _entries.remove(target);
      _contentTypesDoc.rootElement.children.removeWhere(
        (n) =>
            n is XmlElement &&
            (n.getAttribute('PartName') ?? '') == '/$target',
      );
    }
    _openSheets.remove(sheetName);
  }

  /// Creates a new hidden (default `veryHidden`) worksheet inside the workbook
  /// — ideal for backing unlimited Excel dropdown validation lists without
  /// hitting Excel's 255-character inline list limit.
  OoxmlSheetEditor addHiddenSheet({
    required String name,
    String state = 'veryHidden',
    String? protectionPassword,
  }) {
    final safeName = makeUniqueSheetName(name, sheetNames.toSet());

    var maxSheetNum = 0;
    for (final key in _entries.keys) {
      final m = RegExp(r'^xl/worksheets/sheet(\d+)\.xml$').firstMatch(key);
      if (m != null) {
        final n = int.parse(m.group(1)!);
        if (n > maxSheetNum) maxSheetNum = n;
      }
    }
    final nextSheetNum = maxSheetNum + 1;
    final newRelTarget = 'worksheets/sheet$nextSheetNum.xml';
    final newArchivePath = 'xl/$newRelTarget';

    var maxRId = 0;
    for (final rel in _workbookRelsDoc.rootElement.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'Relationship')) {
      final id = rel.getAttribute('Id') ?? '';
      final m = RegExp(r'^rId(\d+)$').firstMatch(id);
      if (m != null) {
        final n = int.parse(m.group(1)!);
        if (n > maxRId) maxRId = n;
      }
    }
    final newRId = 'rId${maxRId + 1}';

    var maxSheetId = 0;
    for (final s in _sheetsElement.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'sheet')) {
      final sid = int.tryParse(s.getAttribute('sheetId') ?? '') ?? 0;
      if (sid > maxSheetId) maxSheetId = sid;
    }
    final newSheetId = maxSheetId + 1;

    final protXml = protectionPassword != null
        ? '<sheetProtection password="${computeExcelPasswordHash(protectionPassword)}" sheet="1" objects="1" scenarios="1"/>'
        : '';
    final doc = XmlDocument.parse(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<worksheet xmlns="$nsMain"><sheetData/>$protXml</worksheet>',
    );

    _entries[newArchivePath] = Uint8List.fromList(
      utf8.encode(doc.toXmlString(pretty: false)),
    );

    _workbookRelsDoc.rootElement.children.add(
      XmlElement(
        XmlName('Relationship'),
        [
          XmlAttribute(XmlName('Id'), newRId),
          XmlAttribute(XmlName('Type'), nsWorksheetRel),
          XmlAttribute(XmlName('Target'), newRelTarget),
        ],
      ),
    );

    _sheetsElement.children.add(
      XmlElement(
        XmlName('sheet'),
        [
          XmlAttribute(XmlName('name'), safeName),
          XmlAttribute(XmlName('sheetId'), '$newSheetId'),
          XmlAttribute(XmlName('state'), state),
          XmlAttribute(XmlName('id', 'r'), newRId),
        ],
      ),
    );

    _contentTypesDoc.rootElement.children.add(
      XmlElement(
        XmlName('Override'),
        [
          XmlAttribute(XmlName('PartName'), '/$newArchivePath'),
          XmlAttribute(XmlName('ContentType'), ctWorksheet),
        ],
      ),
    );

    final editor = OoxmlSheetEditor._(
      workbook: this,
      name: safeName,
      archivePath: newArchivePath,
      doc: doc,
    );
    _openSheets[safeName] = editor;
    return editor;
  }

  /// Computes the standard ECMA-376 16-bit XOR sheet-protection password hash
  /// (e.g. `"12345678"` -> `"E491"`).
  static String computeExcelPasswordHash(String password) {
    var h = 0;
    for (var i = password.length - 1; i >= 0; i--) {
      h = ((h >> 14) & 1) | ((h << 1) & 0x7FFF);
      h ^= password.codeUnitAt(i);
    }
    h = ((h >> 14) & 1) | ((h << 1) & 0x7FFF);
    h ^= password.length;
    h ^= 0xCE4B;
    return h.toRadixString(16).toUpperCase().padLeft(4, '0');
  }

  static String _withXmlHeader(String xml) {
    final trimmed = xml.trimLeft();
    if (trimmed.startsWith('<?xml')) return trimmed;
    return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n$trimmed';
  }

  /// Encodes the patched OOXML archive into valid `.xlsx` bytes.
  Uint8List encode() {
    for (final editor in _openSheets.values) {
      _entries[editor.archivePath] = Uint8List.fromList(
        utf8.encode(_withXmlHeader(editor.toXmlString())),
      );
    }
    if (_stylesDoc != null) {
      _entries['xl/styles.xml'] = Uint8List.fromList(
        utf8.encode(_withXmlHeader(_stylesDoc!.toXmlString(pretty: false))),
      );
    }
    _entries['xl/workbook.xml'] = Uint8List.fromList(
      utf8.encode(_withXmlHeader(_workbookDoc.toXmlString(pretty: false))),
    );
    _entries['xl/_rels/workbook.xml.rels'] = Uint8List.fromList(
      utf8.encode(_withXmlHeader(_workbookRelsDoc.toXmlString(pretty: false))),
    );
    _entries['[Content_Types].xml'] = Uint8List.fromList(
      utf8.encode(_withXmlHeader(_contentTypesDoc.toXmlString(pretty: false))),
    );

    final outArchive = Archive();
    for (final entry in _entries.entries) {
      final bytes = entry.value;
      outArchive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
    }
    final zipped = ZipEncoder().encode(outArchive);
    return Uint8List.fromList(zipped ?? const []);
  }

  /// Produces an Excel-safe unique worksheet tab name (<= 31 chars, no illegal
  /// characters `:\/*?[]'`).
  static String makeUniqueSheetName(String raw, Set<String> existing) {
    final existingUpper = existing.map((e) => e.toUpperCase()).toSet();
    var clean = raw
        .replaceAll(RegExp(r"[:\\/?*\[\]']"), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (clean.isEmpty) clean = 'TEACHER';
    if (clean.length > 31) {
      clean = clean.substring(0, 31).trim();
    }
    if (!existingUpper.contains(clean.toUpperCase())) return clean;

    var suffix = 2;
    while (true) {
      final tag = ' $suffix';
      final maxBase = 31 - tag.length;
      final base =
          clean.length > maxBase ? clean.substring(0, maxBase).trim() : clean;
      final candidate = '$base$tag';
      if (!existingUpper.contains(candidate.toUpperCase())) {
        return candidate;
      }
      suffix++;
    }
  }

  /// Quotes a worksheet name for use in Excel formulas (`'SHEET NAME'!A1`).
  static String quoteSheetName(String sheetName) {
    final escaped = sheetName.replaceAll("'", "''");
    return "'$escaped'";
  }
}

/// Surgical XML editor for a single worksheet inside [OoxmlTemplateWorkbook].
class OoxmlSheetEditor {
  OoxmlSheetEditor._({
    required OoxmlTemplateWorkbook workbook,
    required this.name,
    required this.archivePath,
    required XmlDocument doc,
  })  : _workbook = workbook,
        _doc = doc;

  final OoxmlTemplateWorkbook _workbook;
  final String name;
  final String archivePath;
  final XmlDocument _doc;

  XmlElement get _worksheet => _doc.rootElement;

  XmlElement get sheetData => _worksheet.children
      .whereType<XmlElement>()
      .firstWhere((e) => e.localName == 'sheetData');

  /// Finds existing `<row r="rowNum">` or returns null.
  XmlElement? findRow(int rowNum) {
    for (final r in sheetData.children.whereType<XmlElement>()) {
      if (r.localName == 'row' &&
          int.tryParse(r.getAttribute('r') ?? '') == rowNum) {
        return r;
      }
    }
    return null;
  }

  /// Ensures `<row r="rowNum">` exists in exact ascending row order.
  XmlElement ensureRow(int rowNum, {XmlElement? styleSourceRow}) {
    final existing = findRow(rowNum);
    if (existing != null) return existing;

    final newRow = XmlElement(
      XmlName('row'),
      [
        XmlAttribute(XmlName('r'), '$rowNum'),
        if (styleSourceRow != null) ...[
          if (styleSourceRow.getAttribute('ht') != null)
            XmlAttribute(XmlName('ht'), styleSourceRow.getAttribute('ht')!),
          if (styleSourceRow.getAttribute('customHeight') != null)
            XmlAttribute(
              XmlName('customHeight'),
              styleSourceRow.getAttribute('customHeight')!,
            ),
          if (styleSourceRow.getAttribute('s') != null)
            XmlAttribute(XmlName('s'), styleSourceRow.getAttribute('s')!),
          if (styleSourceRow.getAttribute('customFormat') != null)
            XmlAttribute(
              XmlName('customFormat'),
              styleSourceRow.getAttribute('customFormat')!,
            ),
        ],
      ],
    );

    final children = sheetData.children;
    var insertIdx = children.length;
    for (var i = 0; i < children.length; i++) {
      final node = children[i];
      if (node is XmlElement && node.localName == 'row') {
        final rn = int.tryParse(node.getAttribute('r') ?? '') ?? 0;
        if (rn > rowNum) {
          insertIdx = i;
          break;
        }
      }
    }
    children.insert(insertIdx, newRow);
    return newRow;
  }

  /// Deep-clones an existing row to serve as a visual style blueprint (retaining
  /// exact cell styles `s="..."`, row height `ht`, borders, fills, fonts).
  XmlElement? captureRowTemplate(int rowNum) {
    final row = findRow(rowNum);
    if (row == null) return null;
    return row.copy();
  }

  /// Stamps a clean copy of [templateRow] at [targetRowNum] (preserving 100% of
  /// cell style indices `s="..."` and row height while optionally clearing values).
  XmlElement stampRowTemplate(
    XmlElement templateRow,
    int targetRowNum, {
    bool clearValues = true,
  }) {
    final clone = templateRow.copy();
    clone.setAttribute('r', '$targetRowNum');
    for (final c in clone.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'c')) {
      final oldRef = c.getAttribute('r') ?? '';
      final col = OoxmlCoords.columnOf(oldRef);
      c.setAttribute('r', '$col$targetRowNum');
      if (clearValues) {
        final sAttr = c.getAttribute('s');
        c.attributes.clear();
        c.setAttribute('r', '$col$targetRowNum');
        if (sAttr != null) c.setAttribute('s', sAttr);
        c.children.clear();
      }
    }

    // Replace existing row or insert in sorted order
    final existing = findRow(targetRowNum);
    if (existing != null) {
      final idx = sheetData.children.indexOf(existing);
      sheetData.children[idx] = clone;
      return clone;
    }

    var insertIdx = sheetData.children.length;
    for (var i = 0; i < sheetData.children.length; i++) {
      final node = sheetData.children[i];
      if (node is XmlElement && node.localName == 'row') {
        final rn = int.tryParse(node.getAttribute('r') ?? '') ?? 0;
        if (rn > targetRowNum) {
          insertIdx = i;
          break;
        }
      }
    }
    sheetData.children.insert(insertIdx, clone);
    return clone;
  }

  /// Removes all rows with row number >= [fromRow] (and <= [toRow] if given).
  void removeRows({required int fromRow, int? toRow}) {
    sheetData.children.removeWhere((node) {
      if (node is! XmlElement || node.localName != 'row') return false;
      final rn = int.tryParse(node.getAttribute('r') ?? '') ?? 0;
      if (rn < fromRow) return false;
      if (toRow != null && rn > toRow) return false;
      return true;
    });
  }

  /// Ensures cell [cellRef] (e.g. `D8`) exists in exact column order,
  /// preserving its existing `s` style index if present.
  XmlElement _ensureCell(String cellRef, {String? fallbackStyle}) {
    final (col, rowNum) = OoxmlCoords.splitRef(cellRef);
    final targetColIdx = OoxmlCoords.colToIndex(col);
    final rowEl = ensureRow(rowNum);

    for (final c in rowEl.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'c')) {
      if (c.getAttribute('r') == cellRef) {
        if (c.getAttribute('s') == null && fallbackStyle != null) {
          c.setAttribute('s', fallbackStyle);
        }
        return c;
      }
    }

    final newCell = XmlElement(
      XmlName('c'),
      [
        XmlAttribute(XmlName('r'), cellRef),
        if (fallbackStyle != null) XmlAttribute(XmlName('s'), fallbackStyle),
      ],
    );

    var insertIdx = rowEl.children.length;
    for (var i = 0; i < rowEl.children.length; i++) {
      final node = rowEl.children[i];
      if (node is XmlElement && node.localName == 'c') {
        final cIdx = OoxmlCoords.colToIndex(
          OoxmlCoords.columnOf(node.getAttribute('r') ?? ''),
        );
        if (cIdx > targetColIdx) {
          insertIdx = i;
          break;
        }
      }
    }
    rowEl.children.insert(insertIdx, newCell);
    return newCell;
  }

  /// Writes a string value using `inlineStr` while keeping the cell's exact
  /// template style `s="..."`.
  void setString(String cellRef, String value, {String? fallbackStyle}) {
    final c = _ensureCell(cellRef, fallbackStyle: fallbackStyle);
    final style = c.getAttribute('s');
    c.attributes.clear();
    c.setAttribute('r', cellRef);
    if (style != null) c.setAttribute('s', style);
    c.setAttribute('t', 'inlineStr');
    c.children
      ..clear()
      ..add(
        XmlElement(
          XmlName('is'),
          const [],
          [
            XmlElement(
              XmlName('t'),
              [
                if (value.startsWith(' ') || value.endsWith(' '))
                  XmlAttribute(XmlName('space', 'xml'), 'preserve'),
              ],
              [XmlText(value)],
            ),
          ],
        ),
      );
  }

  /// Writes a numeric value (int or double) while keeping the cell's exact
  /// template style `s="..."`.
  void setNumber(String cellRef, num value, {String? fallbackStyle}) {
    if (value is double && (value.isNaN || value.isInfinite)) {
      clearCell(cellRef);
      return;
    }
    final c = _ensureCell(cellRef, fallbackStyle: fallbackStyle);
    final style = c.getAttribute('s');
    c.attributes.clear();
    c.setAttribute('r', cellRef);
    if (style != null) c.setAttribute('s', style);
    final formatted = value is int
        ? value.toString()
        : (value == value.roundToDouble() && value.abs() < 1e12
            ? value.toInt().toString()
            : value.toString());
    c.children
      ..clear()
      ..add(XmlElement(XmlName('v'), const [], [XmlText(formatted)]));
  }

  /// Writes an Excel serial date (days since 1899-12-30) as a number, keeping
  /// the cell's existing Excel date number-format style!
  void setExcelDate(String cellRef, DateTime date, {String? fallbackStyle}) {
    final serial = OoxmlCoords.toExcelDateSerial(date);
    setNumber(cellRef, serial, fallbackStyle: fallbackStyle);
  }

  /// Writes an Excel formula (without leading `=`) while keeping the cell's
  /// exact template style `s="..."`. When [cachedNumber] or [cachedString] is
  /// supplied, embeds `<v>` so spreadsheet viewers without auto-recalc on open
  /// display the exact result immediately while Excel preserves live formulas.
  void setFormula(
    String cellRef,
    String formula, {
    num? cachedNumber,
    String? cachedString,
    String? fallbackStyle,
  }) {
    final clean = formula.startsWith('=') ? formula.substring(1) : formula;
    final c = _ensureCell(cellRef, fallbackStyle: fallbackStyle);
    final style = c.getAttribute('s');
    c.attributes.clear();
    c.setAttribute('r', cellRef);
    if (style != null) c.setAttribute('s', style);
    c.children
      ..clear()
      ..add(XmlElement(XmlName('f'), const [], [XmlText(clean)]));
    if (cachedNumber != null) {
      final formatted = cachedNumber is int
          ? cachedNumber.toString()
          : (cachedNumber == cachedNumber.roundToDouble() &&
                  cachedNumber.abs() < 1e12
              ? cachedNumber.toInt().toString()
              : cachedNumber.toString());
      c.children.add(XmlElement(XmlName('v'), const [], [XmlText(formatted)]));
    } else if (cachedString != null) {
      c.setAttribute('t', 'str');
      c.children.add(
        XmlElement(XmlName('v'), const [], [XmlText(cachedString)]),
      );
    }
  }

  /// Attaches or replaces cached `<v>` on an existing formula cell (including
  /// shared-formula cells) without altering its `<f>` element.
  void setFormulaCachedValue(
    String cellRef, {
    num? number,
    String? text,
  }) {
    final (_, rowNum) = OoxmlCoords.splitRef(cellRef);
    final rowEl = findRow(rowNum);
    if (rowEl == null) return;
    final c = rowEl.children
        .whereType<XmlElement>()
        .cast<XmlElement?>()
        .firstWhere(
          (e) => e!.localName == 'c' && e.getAttribute('r') == cellRef,
          orElse: () => null,
        );
    if (c == null) return;
    final hasFormula =
        c.children.whereType<XmlElement>().any((e) => e.localName == 'f');
    if (!hasFormula) return;

    c.children.removeWhere((n) => n is XmlElement && n.localName == 'v');
    if (number != null) {
      if (c.getAttribute('t') == 'e' || c.getAttribute('t') == 'str') {
        c.removeAttribute('t');
      }
      final formatted = number is int
          ? number.toString()
          : (number == number.roundToDouble() && number.abs() < 1e12
              ? number.toInt().toString()
              : number.toString());
      c.children.add(XmlElement(XmlName('v'), const [], [XmlText(formatted)]));
    } else if (text != null) {
      c.setAttribute('t', 'str');
      c.children.add(XmlElement(XmlName('v'), const [], [XmlText(text)]));
    }
  }

  /// Clears a cell's value/formula while keeping its style `s="..."`.
  void clearCell(String cellRef) {
    final (_, rowNum) = OoxmlCoords.splitRef(cellRef);
    final rowEl = findRow(rowNum);
    if (rowEl == null) return;
    for (final c in rowEl.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'c')) {
      if (c.getAttribute('r') == cellRef) {
        final style = c.getAttribute('s');
        c.attributes.clear();
        c.setAttribute('r', cellRef);
        if (style != null) c.setAttribute('s', style);
        c.children.clear();
        return;
      }
    }
  }

  /// Removes cached `<v>` values from formula cells in [rowNum] (or whole sheet)
  /// so Excel refreshes formulas using the new numbers.
  void clearFormulaCachedValues({int? rowNum}) {
    for (final r in sheetData.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'row')) {
      if (rowNum != null && int.tryParse(r.getAttribute('r') ?? '') != rowNum) {
        continue;
      }
      for (final c in r.children
          .whereType<XmlElement>()
          .where((e) => e.localName == 'c')) {
        final hasFormula = c.children
            .whereType<XmlElement>()
            .any((e) => e.localName == 'f');
        if (!hasFormula) continue;
        c.children.removeWhere(
          (n) => n is XmlElement && n.localName == 'v',
        );
        if (c.getAttribute('t') == 'e' || c.getAttribute('t') == 'str') {
          c.removeAttribute('t');
        }
      }
    }
  }

  /// Replaces `<mergeCells>` in exact ECMA-376 child-element order.
  void setMergedCells(List<String> refs) {
    _worksheet.children.removeWhere(
      (n) => n is XmlElement && n.localName == 'mergeCells',
    );
    if (refs.isEmpty) return;

    final mergeParent = XmlElement(
      XmlName('mergeCells'),
      [XmlAttribute(XmlName('count'), '${refs.length}')],
      refs
          .map(
            (ref) => XmlElement(
              XmlName('mergeCell'),
              [XmlAttribute(XmlName('ref'), ref)],
            ),
          )
          .toList(),
    );

    // Per ECMA-376 §18.3.1.99, mergeCells goes right after sheetData/autoFilter/sortState
    // and before phoneticPr, conditionalFormatting, dataValidations, hyperlinks,
    // printOptions, pageMargins, pageSetup, headerFooter, drawing, extLst.
    const afterMerge = {
      'phoneticPr',
      'conditionalFormatting',
      'dataValidations',
      'hyperlinks',
      'printOptions',
      'pageMargins',
      'pageSetup',
      'headerFooter',
      'rowBreaks',
      'colBreaks',
      'customProperties',
      'cellWatches',
      'ignoredErrors',
      'smartTags',
      'drawing',
      'legacyDrawing',
      'legacyDrawingHF',
      'picture',
      'oleObjects',
      'controls',
      'webPublishItems',
      'tableParts',
      'extLst',
    };
    var insertIdx = _worksheet.children.length;
    for (var i = 0; i < _worksheet.children.length; i++) {
      final n = _worksheet.children[i];
      if (n is XmlElement && afterMerge.contains(n.localName)) {
        insertIdx = i;
        break;
      }
    }
    _worksheet.children.insert(insertIdx, mergeParent);
  }

  /// Updates `<dimension ref="..."/>` if present.
  void setDimension(String ref) {
    final dim = _worksheet.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'dimension')
        .firstOrNull;
    if (dim != null) {
      dim.setAttribute('ref', ref);
    }
  }

  /// Updates cell [cellRef] style so `<protection locked="0|1"/>` matches [locked].
  void setCellLocked(String cellRef, {required bool locked}) {
    final c = _ensureCell(cellRef);
    final nextStyle = _workbook.protectionVariantStyle(
      c.getAttribute('s'),
      locked: locked,
    );
    if (nextStyle != null) {
      c.setAttribute('s', nextStyle);
    }
  }

  /// Ensures every cell containing a formula `<f>` remains strictly `locked="1"`.
  void lockFormulaCells() {
    for (final rowEl in sheetData.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'row')) {
      for (final c in rowEl.children
          .whereType<XmlElement>()
          .where((e) => e.localName == 'c')) {
        final hasFormula = c.children.any(
          (n) => n is XmlElement && n.localName == 'f',
        );
        if (!hasFormula) continue;
        final s = _workbook.protectionVariantStyle(
          c.getAttribute('s'),
          locked: true,
        );
        if (s != null) {
          c.setAttribute('s', s);
        }
      }
    }
  }

  /// Enforces strict worksheet locking across all existing cells and column
  /// definitions: ONLY cells in [unlockedRefs] get `locked="0"`, while every
  /// other header, title, code, position, footer, and column default gets `locked="1"`.
  void enforceStrictSheetLocking({required Set<String> unlockedRefs}) {
    // 1. Ensure active editable cells exist & are unlocked
    for (final ref in unlockedRefs) {
      final c = _ensureCell(ref);
      final s = _workbook.protectionVariantStyle(
        c.getAttribute('s'),
        locked: false,
      );
      if (s != null) c.setAttribute('s', s);
    }

    // 2. Lock every existing cell NOT in unlockedRefs
    for (final rowEl in sheetData.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'row')) {
      for (final c in rowEl.children
          .whereType<XmlElement>()
          .where((e) => e.localName == 'c')) {
        final ref = c.getAttribute('r') ?? '';
        if (ref.isEmpty || unlockedRefs.contains(ref)) continue;
        final s = _workbook.protectionVariantStyle(
          c.getAttribute('s'),
          locked: true,
        );
        if (s != null) c.setAttribute('s', s);
      }
    }

    // 3. Ensure <col style="..."> defaults also lock unstyled cells
    final colsParent = _worksheet.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'cols')
        .firstOrNull;
    if (colsParent != null) {
      for (final colEl in colsParent.children
          .whereType<XmlElement>()
          .where((e) => e.localName == 'col')) {
        final colStyle = colEl.getAttribute('style');
        if (colStyle != null) {
          final lockedStyle = _workbook.protectionVariantStyle(
            colStyle,
            locked: true,
          );
          if (lockedStyle != null) {
            colEl.setAttribute('style', lockedStyle);
          }
        }
      }
    }
  }

  /// Computes the 0-based max column index and 1-based max row index of
  /// cells with non-empty values or formulas on this worksheet.
  ({int maxColIdx, int maxRowIdx}) detectContentBounds() {
    var maxRow = 1;
    var maxCol = 0;
    for (final rowEl in sheetData.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'row')) {
      final rn = int.tryParse(rowEl.getAttribute('r') ?? '') ?? 0;
      var rowHasContent = false;
      for (final c in rowEl.children
          .whereType<XmlElement>()
          .where((e) => e.localName == 'c')) {
        final hasVal = c.children.whereType<XmlElement>().any(
              (n) => n.localName == 'v' || n.localName == 'f' || n.localName == 'is',
            );
        if (!hasVal) continue;
        rowHasContent = true;
        final ref = c.getAttribute('r') ?? '';
        if (ref.isNotEmpty) {
          final colIdx = OoxmlCoords.colToIndex(OoxmlCoords.columnOf(ref));
          if (colIdx > maxCol) maxCol = colIdx;
        }
      }
      if (rowHasContent && rn > maxRow) maxRow = rn;
    }
    return (maxColIdx: maxCol, maxRowIdx: maxRow);
  }

  /// Deletes rows [startRow]..[endRow] (1-based, inclusive) and shifts all rows
  /// below [endRow] upward by `(endRow - startRow + 1)`, updating `<row r>`,
  /// cell coordinates `<c r>`, formula references/ranges, and `<mergeCell>` refs
  /// while expanding any shared formulas so zero `#REF!` errors are introduced.
  void deleteRowRangeAndShift(int startRow, int endRow) {
    if (startRow > endRow || startRow < 1) return;
    final delta = endRow - startRow + 1;

    // 1. Expand shared formulas across rows >= startRow so slaves don't break
    final sharedMasters = <String, ({String refRange, String baseCell, String formula})>{};
    for (final rowEl in sheetData.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'row')) {
      for (final c in rowEl.children
          .whereType<XmlElement>()
          .where((e) => e.localName == 'c')) {
        final f = c.children
            .whereType<XmlElement>()
            .cast<XmlElement?>()
            .firstWhere((n) => n!.localName == 'f', orElse: () => null);
        if (f == null || f.getAttribute('t') != 'shared') continue;
        final si = f.getAttribute('si') ?? '';
        final fText = f.innerText.trim();
        final fRef = f.getAttribute('ref') ?? '';
        if (si.isNotEmpty && fText.isNotEmpty && fRef.isNotEmpty) {
          sharedMasters[si] = (
            refRange: fRef,
            baseCell: c.getAttribute('r') ?? '',
            formula: fText,
          );
        }
      }
    }
    if (sharedMasters.isNotEmpty) {
      for (final rowEl in sheetData.children
          .whereType<XmlElement>()
          .where((e) => e.localName == 'row')) {
        for (final c in rowEl.children
            .whereType<XmlElement>()
            .where((e) => e.localName == 'c')) {
          final f = c.children
              .whereType<XmlElement>()
              .cast<XmlElement?>()
              .firstWhere((n) => n!.localName == 'f', orElse: () => null);
          if (f == null || f.getAttribute('t') != 'shared') continue;
          final si = f.getAttribute('si') ?? '';
          final curRef = c.getAttribute('r') ?? '';
          final master = sharedMasters[si];
          if (master != null && curRef.isNotEmpty) {
            final expanded = _translateSharedFormula(
              master.formula,
              fromCell: master.baseCell,
              toCell: curRef,
            );
            f.attributes.removeWhere(
              (a) =>
                  a.localName == 't' ||
                  a.localName == 'ref' ||
                  a.localName == 'si',
            );
            f.children
              ..clear()
              ..add(XmlText(expanded));
          }
        }
      }
    }

    // 2. Remove rows inside [startRow..endRow] & shift rows > endRow upward
    sheetData.children.removeWhere((node) {
      if (node is! XmlElement || node.localName != 'row') return false;
      final rn = int.tryParse(node.getAttribute('r') ?? '') ?? 0;
      return rn >= startRow && rn <= endRow;
    });

    for (final rowEl in sheetData.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'row')) {
      final oldR = int.tryParse(rowEl.getAttribute('r') ?? '') ?? 0;
      if (oldR > endRow) {
        final newR = oldR - delta;
        rowEl.setAttribute('r', '$newR');
        for (final c in rowEl.children
            .whereType<XmlElement>()
            .where((e) => e.localName == 'c')) {
          final ref = c.getAttribute('r') ?? '';
          if (ref.isNotEmpty) {
            c.setAttribute('r', '${OoxmlCoords.columnOf(ref)}$newR');
          }
        }
      }

      // Update formula cell references inside every remaining row
      for (final c in rowEl.children
          .whereType<XmlElement>()
          .where((e) => e.localName == 'c')) {
        final f = c.children
            .whereType<XmlElement>()
            .cast<XmlElement?>()
            .firstWhere((n) => n!.localName == 'f', orElse: () => null);
        if (f == null) continue;
        final text = f.innerText;
        if (text.isEmpty) continue;
        final updated = _shiftFormulaRefs(
          text,
          startRow: startRow,
          endRow: endRow,
          delta: delta,
        );
        if (updated != text) {
          f.children
            ..clear()
            ..add(XmlText(updated));
        }
      }
    }

    // 3. Shift or prune <mergeCells>
    final mergeParent = _worksheet.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'mergeCells')
        .firstOrNull;
    if (mergeParent != null) {
      final nextRefs = <String>[];
      for (final mEl in mergeParent.children
          .whereType<XmlElement>()
          .where((e) => e.localName == 'mergeCell')) {
        final ref = mEl.getAttribute('ref') ?? '';
        final parts = ref.split(':');
        if (parts.length != 2) continue;
        final (c1Str, r1) = OoxmlCoords.splitRef(parts[0]);
        final (c2Str, r2) = OoxmlCoords.splitRef(parts[1]);
        if (r1 >= startRow && r2 <= endRow) continue;
        final nr1 = r1 > endRow ? r1 - delta : (r1 >= startRow ? startRow : r1);
        final nr2 = r2 > endRow
            ? r2 - delta
            : (r2 >= startRow ? startRow - 1 : r2);
        if (nr2 < nr1) continue;
        nextRefs.add('$c1Str$nr1:$c2Str$nr2');
      }
      setMergedCells(nextRefs);
    }
  }

  static String _translateSharedFormula(
    String formula, {
    required String fromCell,
    required String toCell,
  }) {
    if (fromCell.isEmpty || toCell.isEmpty || fromCell == toCell) return formula;
    final (fromColStr, fromRow) = OoxmlCoords.splitRef(fromCell);
    final (toColStr, toRow) = OoxmlCoords.splitRef(toCell);
    final dCol = OoxmlCoords.colToIndex(toColStr) - OoxmlCoords.colToIndex(fromColStr);
    final dRow = toRow - fromRow;
    if (dCol == 0 && dRow == 0) return formula;

    // Skip single-quoted sheet prefixes & string literals
    final buf = StringBuffer();
    var idx = 0;
    while (idx < formula.length) {
      final ch = formula[idx];
      if (ch == "'" || ch == '"') {
        final close = formula.indexOf(ch, idx + 1);
        if (close == -1) {
          buf.write(formula.substring(idx));
          break;
        }
        buf.write(formula.substring(idx, close + 1));
        idx = close + 1;
        continue;
      }
      final rem = formula.substring(idx);
      final m = RegExp(r'^(\$?)([A-Z]{1,3})(\$?)(\d+)(?![A-Z0-9_(])').firstMatch(rem);
      if (m != null && (idx == 0 || !RegExp(r'[A-Z0-9_!]').hasMatch(formula[idx - 1]))) {
        final colAbs = m.group(1) == r'$';
        final colStr = m.group(2)!;
        final rowAbs = m.group(3) == r'$';
        final rowNum = int.parse(m.group(4)!);
        final nextCol = colAbs
            ? colStr
            : OoxmlCoords.indexToCol(
                (OoxmlCoords.colToIndex(colStr) + dCol).clamp(0, 16383),
              );
        final nextRow = rowAbs ? rowNum : (rowNum + dRow).clamp(1, 1048576);
        buf.write('${colAbs ? r'$' : ''}$nextCol${rowAbs ? r'$' : ''}$nextRow');
        idx += m.group(0)!.length;
        continue;
      }
      buf.write(ch);
      idx++;
    }
    return buf.toString();
  }

  static String _shiftFormulaRefs(
    String formula, {
    required int startRow,
    required int endRow,
    required int delta,
  }) {
    final buf = StringBuffer();
    var idx = 0;
    while (idx < formula.length) {
      final ch = formula[idx];
      // Leave cross-sheet prefixes `'Sheet Name'!...` or string literals untouched
      if (ch == "'") {
        final close = formula.indexOf("'", idx + 1);
        if (close == -1) {
          buf.write(formula.substring(idx));
          break;
        }
        buf.write(formula.substring(idx, close + 1));
        idx = close + 1;
        // Skip optional `!CellRef` right after `'Sheet Name'!`
        if (idx < formula.length && formula[idx] == '!') {
          buf.write('!');
          idx++;
          final mCross = RegExp(r'^(\$?[A-Z]{1,3}\$?\d+(?::\$?[A-Z]{1,3}\$?\d+)?)')
              .firstMatch(formula.substring(idx));
          if (mCross != null) {
            buf.write(mCross.group(0)!);
            idx += mCross.group(0)!.length;
          }
        }
        continue;
      }
      if (ch == '"') {
        final close = formula.indexOf('"', idx + 1);
        if (close == -1) {
          buf.write(formula.substring(idx));
          break;
        }
        buf.write(formula.substring(idx, close + 1));
        idx = close + 1;
        continue;
      }

      final rem = formula.substring(idx);
      final m = RegExp(
        r'^(\$?[A-Z]{1,3})(\$?)(\d+)(?::(\$?[A-Z]{1,3})(\$?)(\d+))?(?![A-Z0-9_(])',
      ).firstMatch(rem);
      if (m != null && (idx == 0 || !RegExp(r'[A-Z0-9_!]').hasMatch(formula[idx - 1]))) {
        final c1 = m.group(1)!;
        final d1 = m.group(2)!;
        final r1 = int.parse(m.group(3)!);
        final c2 = m.group(4);
        final d2 = m.group(5);
        final r2Str = m.group(6);

        if (c2 != null && r2Str != null) {
          final r2 = int.parse(r2Str);
          final nr1 = r1 > endRow ? r1 - delta : r1;
          int nr2 = r2;
          if (r2 > endRow) {
            nr2 = r2 - delta;
          } else if (r2 >= startRow) {
            nr2 = (startRow - 1).clamp(nr1, r2);
          }
          buf.write('$c1$d1$nr1:$c2${d2 ?? ''}$nr2');
        } else {
          final nr1 = r1 > endRow ? r1 - delta : r1;
          buf.write('$c1$d1$nr1');
        }
        idx += m.group(0)!.length;
        continue;
      }

      buf.write(ch);
      idx++;
    }
    return buf.toString();
  }

  /// Trims all ghost rows (> [maxRowIdx]) and cells past 0-based [maxColIdx],
  /// hides all trailing columns (`lastContentCol + 1` to `16384`), emits a
  /// compact [hiddenRowBuffer] of collapsed hidden rows immediately below
  /// [maxRowIdx], turns off gridlines outside active borders (`showGridLines="0"`),
  /// clamps `<mergeCell>` refs, and updates `<dimension>`.
  void trimSheetToBounds({
    required int maxColIdx,
    required int maxRowIdx,
    int hiddenRowBuffer = 1000,
    bool hideGridLines = true,
  }) {
    // 1. Remove existing rows beyond maxRowIdx & prune cells past maxColIdx
    sheetData.children.removeWhere((node) {
      if (node is! XmlElement || node.localName != 'row') return false;
      final rn = int.tryParse(node.getAttribute('r') ?? '') ?? 0;
      return rn > maxRowIdx;
    });

    for (final rowEl in sheetData.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'row')) {
      rowEl.children.removeWhere((cNode) {
        if (cNode is! XmlElement || cNode.localName != 'c') return false;
        final ref = cNode.getAttribute('r') ?? '';
        if (ref.isEmpty) return false;
        final colIdx = OoxmlCoords.colToIndex(OoxmlCoords.columnOf(ref));
        return colIdx > maxColIdx;
      });
    }

    // Emit compact hidden row buffer immediately below lastContentRow
    for (var r = maxRowIdx + 1; r <= maxRowIdx + hiddenRowBuffer; r++) {
      sheetData.children.add(
        XmlElement(
          XmlName('row'),
          [
            XmlAttribute(XmlName('r'), '$r'),
            XmlAttribute(XmlName('hidden'), '1'),
            XmlAttribute(XmlName('ht'), '0'),
            XmlAttribute(XmlName('customHeight'), '1'),
          ],
        ),
      );
    }

    // 2. Clamp <cols> to lastContentCol (1-based = maxColIdx + 1) and hide
    //    all remaining columns from (lastContentCol + 1) to 16384 (XFD).
    final maxColOneBased = maxColIdx + 1;
    var colsParent = _worksheet.children
        .whereType<XmlElement>()
        .cast<XmlElement?>()
        .firstWhere((e) => e!.localName == 'cols', orElse: () => null);
    if (colsParent != null) {
      final toRemove = <XmlElement>[];
      for (final colEl in colsParent.children
          .whereType<XmlElement>()
          .where((e) => e.localName == 'col')) {
        final minC = int.tryParse(colEl.getAttribute('min') ?? '') ?? 1;
        final maxC = int.tryParse(colEl.getAttribute('max') ?? '') ?? 1;
        if (minC > maxColOneBased) {
          toRemove.add(colEl);
        } else if (maxC > maxColOneBased) {
          colEl.setAttribute('max', '$maxColOneBased');
        }
      }
      for (final r in toRemove) {
        colsParent.children.remove(r);
      }
    } else {
      colsParent = XmlElement(XmlName('cols'));
      var insertIdx = 0;
      for (var i = 0; i < _worksheet.children.length; i++) {
        final n = _worksheet.children[i];
        if (n is XmlElement &&
            (n.localName == 'sheetPr' ||
                n.localName == 'dimension' ||
                n.localName == 'sheetViews' ||
                n.localName == 'sheetFormatPr')) {
          insertIdx = i + 1;
        }
      }
      _worksheet.children.insert(insertIdx, colsParent);
    }

    if (maxColOneBased + 1 <= 16384) {
      colsParent.children.add(
        XmlElement(
          XmlName('col'),
          [
            XmlAttribute(XmlName('min'), '${maxColOneBased + 1}'),
            XmlAttribute(XmlName('max'), '16384'),
            XmlAttribute(XmlName('width'), '0'),
            XmlAttribute(XmlName('hidden'), '1'),
            XmlAttribute(XmlName('customWidth'), '1'),
          ],
        ),
      );
    }

    // 3. Turn off empty gridlines outside the styled table
    if (hideGridLines) {
      setShowGridLines(false);
    }

    // 4. Clamp or remove <mergeCells> past maxColIdx / maxRowIdx
    final mergeParent = _worksheet.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'mergeCells')
        .firstOrNull;
    if (mergeParent != null) {
      final nextRefs = <String>[];
      for (final mEl in mergeParent.children
          .whereType<XmlElement>()
          .where((e) => e.localName == 'mergeCell')) {
        final ref = mEl.getAttribute('ref') ?? '';
        final parts = ref.split(':');
        if (parts.length != 2) continue;
        final (c1Str, r1) = OoxmlCoords.splitRef(parts[0]);
        final (c2Str, r2) = OoxmlCoords.splitRef(parts[1]);
        final c1 = OoxmlCoords.colToIndex(c1Str);
        final c2 = OoxmlCoords.colToIndex(c2Str);
        if (c1 > maxColIdx || r1 > maxRowIdx) continue;
        final clampedC2 = c2 > maxColIdx ? maxColIdx : c2;
        final clampedR2 = r2 > maxRowIdx ? maxRowIdx : r2;
        final c1Out = OoxmlCoords.indexToCol(c1);
        final c2Out = OoxmlCoords.indexToCol(clampedC2);
        nextRefs.add('$c1Out$r1:$c2Out$clampedR2');
      }
      setMergedCells(nextRefs);
    }

    // 5. Update <dimension>
    final lastCol = OoxmlCoords.indexToCol(maxColIdx);
    setDimension('A1:$lastCol$maxRowIdx');
  }

  /// Sets `showGridLines` on `<sheetView>` inside `<sheetViews>`.
  void setShowGridLines(bool show) {
    var sheetViews = _worksheet.children
        .whereType<XmlElement>()
        .cast<XmlElement?>()
        .firstWhere((e) => e!.localName == 'sheetViews', orElse: () => null);
    if (sheetViews == null) {
      sheetViews = XmlElement(XmlName('sheetViews'));
      var insertIdx = 0;
      for (var i = 0; i < _worksheet.children.length; i++) {
        final n = _worksheet.children[i];
        if (n is XmlElement &&
            (n.localName == 'sheetPr' || n.localName == 'dimension')) {
          insertIdx = i + 1;
        }
      }
      _worksheet.children.insert(insertIdx, sheetViews);
    }
    var sheetView = sheetViews.children
        .whereType<XmlElement>()
        .cast<XmlElement?>()
        .firstWhere((e) => e!.localName == 'sheetView', orElse: () => null);
    if (sheetView == null) {
      sheetView = XmlElement(
        XmlName('sheetView'),
        [XmlAttribute(XmlName('workbookViewId'), '0')],
      );
      sheetViews.children.add(sheetView);
    }
    sheetView.setAttribute('showGridLines', show ? '1' : '0');
  }

  /// Replaces any existing non-list `<dataValidation>` `sqref` (e.g. score rules)
  /// or removes it if [sqref] is empty.
  void setDecimalValidationSqref(String sqref) {
    final dvParent = _worksheet.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'dataValidations')
        .firstOrNull;
    if (dvParent == null) return;
    final toRemove = <XmlElement>[];
    for (final dv in dvParent.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'dataValidation')) {
      final type = dv.getAttribute('type') ?? '';
      if (type != 'list') {
        if (sqref.trim().isEmpty) {
          toRemove.add(dv);
        } else {
          dv.setAttribute('sqref', sqref);
        }
      }
    }
    for (final r in toRemove) {
      dvParent.children.remove(r);
    }
    final remaining = dvParent.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'dataValidation')
        .length;
    if (remaining == 0) {
      _worksheet.children.remove(dvParent);
    } else {
      dvParent.setAttribute('count', '$remaining');
    }
  }

  /// Adds an Excel Dropdown List `<dataValidation type="list">` backed by a
  /// formula range (e.g. `'_LISTS'!$A$2:$A$15`) without disturbing any existing
  /// score validations on the sheet.
  void addListDataValidation({
    required String sqref,
    required String formulaRange,
    String errorStyle = 'stop',
    bool showErrorMessage = true,
    String? promptTitle,
    String? prompt,
    String? errorTitle,
    String? error,
  }) {
    var dvParent = _worksheet.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'dataValidations')
        .firstOrNull;

    if (dvParent == null) {
      dvParent = XmlElement(
        XmlName('dataValidations'),
        [XmlAttribute(XmlName('count'), '0')],
      );
      const afterDv = {
        'hyperlinks',
        'printOptions',
        'pageMargins',
        'pageSetup',
        'headerFooter',
        'rowBreaks',
        'colBreaks',
        'customProperties',
        'cellWatches',
        'ignoredErrors',
        'smartTags',
        'drawing',
        'legacyDrawing',
        'legacyDrawingHF',
        'picture',
        'oleObjects',
        'controls',
        'webPublishItems',
        'tableParts',
        'extLst',
      };
      var insertIdx = _worksheet.children.length;
      for (var i = 0; i < _worksheet.children.length; i++) {
        final n = _worksheet.children[i];
        if (n is XmlElement && afterDv.contains(n.localName)) {
          insertIdx = i;
          break;
        }
      }
      _worksheet.children.insert(insertIdx, dvParent);
    }

    final attrs = <XmlAttribute>[
      XmlAttribute(XmlName('type'), 'list'),
      XmlAttribute(XmlName('allowBlank'), '1'),
      XmlAttribute(XmlName('showInputMessage'), '1'),
      XmlAttribute(XmlName('showErrorMessage'), showErrorMessage ? '1' : '0'),
      XmlAttribute(XmlName('errorStyle'), errorStyle),
      if (errorTitle != null) XmlAttribute(XmlName('errorTitle'), errorTitle),
      if (error != null) XmlAttribute(XmlName('error'), error),
      if (promptTitle != null)
        XmlAttribute(XmlName('promptTitle'), promptTitle),
      if (prompt != null) XmlAttribute(XmlName('prompt'), prompt),
      XmlAttribute(XmlName('sqref'), sqref),
    ];

    dvParent.children.add(
      XmlElement(
        XmlName('dataValidation'),
        attrs,
        [
          XmlElement(XmlName('formula1'), const [], [XmlText(formulaRange)]),
        ],
      ),
    );

    final count = dvParent.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'dataValidation')
        .length;
    dvParent.setAttribute('count', '$count');
  }

  /// Ensures column [colNum1Based] (1 = A, 2 = B, ...) has at least [minWidth]
  /// Excel character units so long names or numbers never spill across columns.
  void ensureMinColumnWidth(int colNum1Based, double minWidth) {
    if (colNum1Based < 1) return;
    var colsEl = _worksheet.children
        .whereType<XmlElement>()
        .cast<XmlElement?>()
        .firstWhere((e) => e!.localName == 'cols', orElse: () => null);
    if (colsEl == null) {
      colsEl = XmlElement(XmlName('cols'));
      var insertIdx = 0;
      for (var i = 0; i < _worksheet.children.length; i++) {
        final n = _worksheet.children[i];
        if (n is XmlElement &&
            (n.localName == 'sheetPr' ||
                n.localName == 'dimension' ||
                n.localName == 'sheetViews' ||
                n.localName == 'sheetFormatPr')) {
          insertIdx = i + 1;
        }
      }
      _worksheet.children.insert(insertIdx, colsEl);
    }

    final existingCols = colsEl.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'col')
        .toList();

    for (final colEl in existingCols) {
      final minC = int.tryParse(colEl.getAttribute('min') ?? '') ?? 0;
      final maxC = int.tryParse(colEl.getAttribute('max') ?? '') ?? 0;
      if (colNum1Based < minC || colNum1Based > maxC) continue;

      final curW = double.tryParse(colEl.getAttribute('width') ?? '') ?? 8.43;
      if (curW >= minWidth) return;

      if (minC == maxC) {
        colEl.setAttribute('width', minWidth.toStringAsFixed(2));
        colEl.setAttribute('customWidth', '1');
        return;
      }

      // Split range [minC..maxC] around colNum1Based cleanly
      final idx = colsEl.children.indexOf(colEl);
      XmlElement cloneWithRange(int a, int b, {double? widthOverride}) {
        final attrs = <XmlAttribute>[];
        for (final attr in colEl.attributes) {
          final n = attr.localName;
          if (n == 'min' || n == 'max' || n == 'width' || n == 'customWidth') {
            continue;
          }
          attrs.add(XmlAttribute(XmlName(n), attr.value));
        }
        attrs.add(XmlAttribute(XmlName('min'), '$a'));
        attrs.add(XmlAttribute(XmlName('max'), '$b'));
        final w = widthOverride ?? curW;
        attrs.add(XmlAttribute(XmlName('width'), w.toStringAsFixed(2)));
        attrs.add(XmlAttribute(XmlName('customWidth'), '1'));
        return XmlElement(XmlName('col'), attrs);
      }

      final replacements = <XmlElement>[
        if (minC < colNum1Based) cloneWithRange(minC, colNum1Based - 1),
        cloneWithRange(colNum1Based, colNum1Based, widthOverride: minWidth),
        if (colNum1Based < maxC) cloneWithRange(colNum1Based + 1, maxC),
      ];
      colsEl.children.removeAt(idx);
      for (var k = 0; k < replacements.length; k++) {
        colsEl.children.insert(idx + k, replacements[k]);
      }
      return;
    }

    // Column not covered by any <col> element -> insert ordered <col>
    final newCol = XmlElement(
      XmlName('col'),
      [
        XmlAttribute(XmlName('min'), '$colNum1Based'),
        XmlAttribute(XmlName('max'), '$colNum1Based'),
        XmlAttribute(XmlName('width'), minWidth.toStringAsFixed(2)),
        XmlAttribute(XmlName('customWidth'), '1'),
      ],
    );
    var insertPos = colsEl.children.length;
    for (var i = 0; i < colsEl.children.length; i++) {
      final n = colsEl.children[i];
      if (n is XmlElement && n.localName == 'col') {
        final minC = int.tryParse(n.getAttribute('min') ?? '') ?? 9999;
        if (colNum1Based < minC) {
          insertPos = i;
          break;
        }
      }
    }
    colsEl.children.insert(insertPos, newCol);
  }

  /// Sets the sheet protection password hash (ECMA-376) on `<sheetProtection>`.
  /// Always replaces any existing `<sheetProtection>` with the canonical
  /// Microsoft Excel tag (`password`, `sheet="1"`, `objects="1"`, `scenarios="1"`),
  /// omitting `selectLockedCells="0"` / `selectUnlockedCells="0"` which iPhone
  /// WPS Office and strict mobile editors misinterpret as disabling selection
  /// across the entire worksheet.
  void setSheetProtectionPassword(String password) {
    final hash = OoxmlTemplateWorkbook.computeExcelPasswordHash(password);
    final prot = XmlElement(
      XmlName('sheetProtection'),
      [
        XmlAttribute(XmlName('password'), hash),
        XmlAttribute(XmlName('sheet'), '1'),
        XmlAttribute(XmlName('objects'), '1'),
        XmlAttribute(XmlName('scenarios'), '1'),
        XmlAttribute(XmlName('selectLockedCells'), '1'),
        XmlAttribute(XmlName('insertRows'), '0'),
        XmlAttribute(XmlName('formatRows'), '0'),
      ],
    );
    _worksheet.children.removeWhere(
      (n) => n is XmlElement && n.localName == 'sheetProtection',
    );
    // Insert right after sheetData / sheetCalcPr (ECMA-376 CT_Worksheet order)
    var insertIdx = _worksheet.children.length;
    for (var i = 0; i < _worksheet.children.length; i++) {
      final n = _worksheet.children[i];
      if (n is XmlElement &&
          (n.localName == 'sheetData' || n.localName == 'sheetCalcPr')) {
        insertIdx = i + 1;
      }
    }
    _worksheet.children.insert(insertIdx, prot);
  }

  /// Freezes the leftmost [freezeColumns] and topmost [freezeRows] in Excel
  /// (`<sheetViews><sheetView><pane state="frozen".../></sheetView></sheetViews>`),
  /// preserving all existing sheet styling, column widths, and selections.
  void setFreezePanes({required int freezeColumns, int freezeRows = 0}) {
    if (freezeColumns <= 0 && freezeRows <= 0) return;

    var sheetViews = _worksheet.children
        .whereType<XmlElement>()
        .cast<XmlElement?>()
        .firstWhere((e) => e!.localName == 'sheetViews', orElse: () => null);

    if (sheetViews == null) {
      sheetViews = XmlElement(XmlName('sheetViews'));
      var insertIdx = 0;
      for (var i = 0; i < _worksheet.children.length; i++) {
        final n = _worksheet.children[i];
        if (n is XmlElement && n.localName == 'sheetPr') {
          insertIdx = i + 1;
        }
      }
      _worksheet.children.insert(insertIdx, sheetViews);
    }

    var sheetView = sheetViews.children
        .whereType<XmlElement>()
        .cast<XmlElement?>()
        .firstWhere((e) => e!.localName == 'sheetView', orElse: () => null);

    if (sheetView == null) {
      sheetView = XmlElement(
        XmlName('sheetView'),
        [XmlAttribute(XmlName('workbookViewId'), '0')],
      );
      sheetViews.children.add(sheetView);
    }

    sheetView.children.removeWhere(
      (n) => n is XmlElement && n.localName == 'pane',
    );

    final activePane = (freezeColumns > 0 && freezeRows > 0)
        ? 'bottomRight'
        : (freezeColumns > 0 ? 'topRight' : 'bottomLeft');
    final topLeftCol = OoxmlCoords.indexToCol(freezeColumns);
    final topLeftRow = freezeRows + 1;

    final pane = XmlElement(
      XmlName('pane'),
      [
        if (freezeColumns > 0)
          XmlAttribute(XmlName('xSplit'), '$freezeColumns'),
        if (freezeRows > 0) XmlAttribute(XmlName('ySplit'), '$freezeRows'),
        XmlAttribute(XmlName('topLeftCell'), '$topLeftCol$topLeftRow'),
        XmlAttribute(XmlName('activePane'), activePane),
        XmlAttribute(XmlName('state'), 'frozen'),
      ],
    );
    // ECMA-376 CT_SheetView requires <pane> before <selection>
    sheetView.children.insert(0, pane);

    for (final sel in sheetView.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'selection')) {
      sel.setAttribute('pane', activePane);
      sel.setAttribute('activeCell', '$topLeftCol$topLeftRow');
      sel.setAttribute('sqref', '$topLeftCol$topLeftRow');
    }
  }

  String toXmlString() => _doc.toXmlString(pretty: false);
}

/// Lightweight, 100% spec-compliant OOXML `.xlsx` cell reader (handles
/// `sharedStrings`, `inlineStr`, numbers, booleans, formulas, and Excel serial
/// dates reliably across all workbooks).
class OoxmlWorkbookReader {
  OoxmlWorkbookReader._({
    required this.sheets,
    required this.sheetOrder,
  });

  final Map<String, OoxmlSheetData> sheets;
  final List<String> sheetOrder;

  factory OoxmlWorkbookReader.fromBytes(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final entries = <String, Uint8List>{};
    for (final file in archive) {
      if (!file.isFile) continue;
      final content = file.content;
      entries[file.name] = content is Uint8List
          ? content
          : Uint8List.fromList(content as List<int>);
    }

    if (!entries.containsKey('xl/workbook.xml') ||
        !entries.containsKey('xl/_rels/workbook.xml.rels')) {
      throw const FormatException(
        'Invalid .xlsx file: missing xl/workbook.xml or relationships.',
      );
    }

    // Parse sharedStrings.xml if present
    final sst = <String>[];
    if (entries.containsKey('xl/sharedStrings.xml')) {
      final sstDoc = XmlDocument.parse(
        utf8.decode(entries['xl/sharedStrings.xml']!),
      );
      for (final si in sstDoc.rootElement.children
          .whereType<XmlElement>()
          .where((e) => e.localName == 'si')) {
        final buf = StringBuffer();
        for (final t in si.findAllElements('t')) {
          buf.write(t.innerText);
        }
        sst.add(buf.toString());
      }
    }

    // Parse workbook rels
    final relsDoc = XmlDocument.parse(
      utf8.decode(entries['xl/_rels/workbook.xml.rels']!),
    );
    final relMap = <String, String>{};
    for (final rel in relsDoc.rootElement.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'Relationship')) {
      final id = rel.getAttribute('Id') ?? '';
      final tgt =
          (rel.getAttribute('Target') ?? '').replaceFirst(RegExp(r'^/+'), '');
      if (id.isNotEmpty && tgt.isNotEmpty) {
        relMap[id] = tgt.startsWith('xl/') ? tgt : 'xl/$tgt';
      }
    }

    final wbDoc = XmlDocument.parse(utf8.decode(entries['xl/workbook.xml']!));
    final sheetsEl = wbDoc.rootElement.children
        .whereType<XmlElement>()
        .firstWhere((e) => e.localName == 'sheets');

    final sheets = <String, OoxmlSheetData>{};
    final order = <String>[];

    for (final s in sheetsEl.children
        .whereType<XmlElement>()
        .where((e) => e.localName == 'sheet')) {
      final name = s.getAttribute('name') ?? '';
      final rid = s.getAttribute('r:id') ??
          s.getAttribute('id', namespace: OoxmlTemplateWorkbook.nsRelDoc) ??
          '';
      final target = relMap[rid];
      if (name.isEmpty || target == null || !entries.containsKey(target)) {
        continue;
      }

      final doc = XmlDocument.parse(utf8.decode(entries[target]!));
      final cells = <String, OoxmlReadCell>{};
      final sd = doc.rootElement.children
          .whereType<XmlElement>()
          .where((e) => e.localName == 'sheetData')
          .firstOrNull;
      var maxRow = 0;
      var maxCol = 0;

      if (sd != null) {
        for (final row in sd.children
            .whereType<XmlElement>()
            .where((e) => e.localName == 'row')) {
          final rNum = int.tryParse(row.getAttribute('r') ?? '') ?? 0;
          if (rNum > maxRow) maxRow = rNum;
          for (final c in row.children
              .whereType<XmlElement>()
              .where((e) => e.localName == 'c')) {
            final ref = c.getAttribute('r') ?? '';
            if (ref.isEmpty) continue;
            final (colStr, rowIdx) = OoxmlCoords.splitRef(ref);
            final colIdx = OoxmlCoords.colToIndex(colStr);
            if (colIdx > maxCol) maxCol = colIdx;
            if (rowIdx > maxRow) maxRow = rowIdx;

            final type = c.getAttribute('t') ?? '';
            final fEl = c.children
                .whereType<XmlElement>()
                .where((e) => e.localName == 'f')
                .firstOrNull;
            final vEl = c.children
                .whereType<XmlElement>()
                .where((e) => e.localName == 'v')
                .firstOrNull;

            String text = '';
            double? numeric;

            if (type == 'inlineStr') {
              final isEl = c.children
                  .whereType<XmlElement>()
                  .where((e) => e.localName == 'is')
                  .firstOrNull;
              if (isEl != null) {
                text = isEl.findAllElements('t').map((e) => e.innerText).join();
              }
            } else if (type == 's') {
              final idx = int.tryParse(vEl?.innerText ?? '');
              if (idx != null && idx >= 0 && idx < sst.length) {
                text = sst[idx];
              }
            } else if (type == 'b') {
              text = vEl?.innerText == '1' ? 'TRUE' : 'FALSE';
            } else if (type == 'str' || type == 'e') {
              text = vEl?.innerText ?? '';
            } else {
              final raw = vEl?.innerText ?? '';
              text = raw;
              numeric = double.tryParse(raw);
            }

            if (text.isNotEmpty || fEl != null) {
              cells[ref] = OoxmlReadCell(
                ref: ref,
                row: rowIdx,
                colIndex: colIdx,
                colLetter: colStr,
                text: text,
                numericValue: numeric,
                formula: fEl?.innerText,
              );
            }
          }
        }
      }

      sheets[name] = OoxmlSheetData(
        name: name,
        cells: cells,
        maxRow: maxRow,
        maxCol: maxCol,
      );
      order.add(name);
    }

    return OoxmlWorkbookReader._(sheets: sheets, sheetOrder: order);
  }
}

class OoxmlSheetData {
  const OoxmlSheetData({
    required this.name,
    required this.cells,
    required this.maxRow,
    required this.maxCol,
  });

  final String name;
  final Map<String, OoxmlReadCell> cells;
  final int maxRow;
  final int maxCol;

  OoxmlReadCell? cell(String ref) => cells[ref];

  OoxmlReadCell? cellAt(int colIndex, int row) =>
      cells['${OoxmlCoords.indexToCol(colIndex)}$row'];

  String textAt(int colIndex, int row) => (cellAt(colIndex, row)?.text ?? '').trim();

  String textOf(String ref) => (cells[ref]?.text ?? '').trim();
}

class OoxmlReadCell {
  const OoxmlReadCell({
    required this.ref,
    required this.row,
    required this.colIndex,
    required this.colLetter,
    required this.text,
    this.numericValue,
    this.formula,
  });

  final String ref;
  final int row;
  final int colIndex; // 0-based (A=0, B=1, ...)
  final String colLetter;
  final String text;
  final double? numericValue;
  final String? formula;
}

/// Column/row coordinate & Excel serial date utilities.
class OoxmlCoords {
  const OoxmlCoords._();

  static final DateTime _excelEpoch = DateTime.utc(1899, 12, 30);

  static String indexToCol(int colIndex) {
    var n = colIndex + 1;
    final buf = StringBuffer();
    while (n > 0) {
      final rem = (n - 1) % 26;
      buf.writeCharCode(65 + rem);
      n = (n - 1) ~/ 26;
    }
    return buf.toString().split('').reversed.join();
  }

  static int colToIndex(String col) {
    var result = 0;
    for (var i = 0; i < col.length; i++) {
      final code = col.codeUnitAt(i);
      if (code >= 65 && code <= 90) {
        result = result * 26 + (code - 64);
      }
    }
    return result - 1;
  }

  static String columnOf(String cellRef) {
    final m = RegExp(r'^([A-Z]+)').firstMatch(cellRef.toUpperCase());
    return m?.group(1) ?? 'A';
  }

  static (String col, int row) splitRef(String cellRef) {
    final m = RegExp(r'^([A-Z]+)(\d+)$').firstMatch(cellRef.toUpperCase());
    if (m == null) {
      throw FormatException('Invalid cell reference: "$cellRef"');
    }
    return (m.group(1)!, int.parse(m.group(2)!));
  }

  static int toExcelDateSerial(DateTime dt) {
    final utcDay = DateTime.utc(dt.year, dt.month, dt.day);
    return utcDay.difference(_excelEpoch).inDays;
  }

  static DateTime? fromExcelDateSerial(num serial) {
    if (serial < 25000 || serial > 90000) return null;
    final utc = _excelEpoch.add(Duration(days: serial.round()));
    return DateTime(utc.year, utc.month, utc.day);
  }
}
