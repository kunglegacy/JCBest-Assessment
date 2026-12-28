import { createClient } from '@supabase/supabase-js';
import { strFromU8, strToU8, unzipSync, zipSync } from 'fflate';

const corsHeaders: Record<string, string> = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers':
    'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Access-Control-Expose-Headers':
    'Content-Disposition, X-Export-Token, X-Server-Timestamp, X-Export-Filename',
};

const DAILY_SHEETS: Array<{
  sheetName: string;
  dayOfWeek: string;
  collationSheet: string;
  scheduleType: 'weekday' | 'saturday' | 'night';
  dayOffset: number;
}> = [
  {
    sheetName: 'MONDAY',
    dayOfWeek: 'Monday',
    collationSheet: 'M. COLLATION',
    scheduleType: 'weekday',
    dayOffset: 0,
  },
  {
    sheetName: 'TUESDAY',
    dayOfWeek: 'Tuesday',
    collationSheet: 'T. COLLATION',
    scheduleType: 'weekday',
    dayOffset: 1,
  },
  {
    sheetName: 'WEDNESDAY',
    dayOfWeek: 'Wednesday',
    collationSheet: 'W. COLLATION',
    scheduleType: 'weekday',
    dayOffset: 2,
  },
  {
    sheetName: 'THURSDAY',
    dayOfWeek: 'Thursday',
    collationSheet: 'TH. COLLATION',
    scheduleType: 'weekday',
    dayOffset: 3,
  },
  {
    sheetName: 'SATURDAY',
    dayOfWeek: 'Saturday',
    collationSheet: 'S. COLLATION',
    scheduleType: 'saturday',
    dayOffset: 5,
  },
  {
    sheetName: 'NIGHT',
    dayOfWeek: 'Night',
    collationSheet: 'N.COLLATION',
    scheduleType: 'night',
    dayOffset: 0,
  },
];

// Exact 49 sub-parameter rows (Rows 15,21,27,33,39,45,51,56,62,68 are formula totals)
const SUB_PARAM_GROUPS: number[][] = [
  [10, 11, 12, 13, 14],
  [16, 17, 18, 19, 20],
  [22, 23, 24, 25, 26],
  [28, 29, 30, 31, 32],
  [34, 35, 36, 37, 38],
  [40, 41, 42, 43, 44],
  [46, 47, 48, 49, 50],
  [52, 53, 54, 55],
  [57, 58, 59, 60, 61],
  [63, 64, 65, 66, 67],
];

const FORMULA_TOTAL_ROWS = [15, 21, 27, 33, 39, 45, 51, 56, 62, 68];

function jsonResponse(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

function escapeXml(raw: string): string {
  return raw
    .replace(/[\x00-\x08\x0B\x0C\x0E-\x1F]/g, '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

// Standard ECMA-376 legacy worksheet protection password hash (4-char uppercase hex)
function computeExcelPasswordHash(password: string): string {
  let hash = 0;
  for (let i = password.length - 1; i >= 0; i--) {
    const c = password.charCodeAt(i);
    hash = ((hash >> 14) & 0x01) | ((hash << 1) & 0x7fff);
    hash ^= c;
  }
  hash = ((hash >> 14) & 0x01) | ((hash << 1) & 0x7fff);
  hash ^= password.length;
  hash ^= 0xce4b;
  return hash.toString(16).toUpperCase().padStart(4, '0');
}

// Natural ascending numeric staff code comparator: 1, 2, 3... 9, 10, 50, 100
function compareCodesNaturally(a: string, b: string): number {
  const cleanA = (a || '').trim().toUpperCase();
  const cleanB = (b || '').trim().toUpperCase();
  const numMatchA = cleanA.match(/(\d+)/);
  const numMatchB = cleanB.match(/(\d+)/);
  if (numMatchA && numMatchB) {
    const nA = parseInt(numMatchA[1], 10);
    const nB = parseInt(numMatchB[1], 10);
    if (nA !== nB) return nA - nB;
  } else if (numMatchA && !numMatchB) {
    return -1;
  } else if (!numMatchA && numMatchB) {
    return 1;
  }
  return cleanA.localeCompare(cleanB);
}

// Africa/Lagos (WAT = UTC+1, no DST) server-side calendar date string YYYY-MM-DD
function lagosTodayYmd(nowUtc: Date): string {
  const wat = new Date(nowUtc.getTime() + 60 * 60 * 1000);
  return wat.toISOString().slice(0, 10);
}

function addDaysYmd(ymd: string, deltaDays: number): string {
  const [y, m, d] = ymd.split('-').map((v) => parseInt(v, 10));
  const dt = new Date(Date.UTC(y, (m || 1) - 1, (d || 1) + deltaDays));
  return dt.toISOString().slice(0, 10);
}

function formatDdMmYyyy(ymd: string): string {
  const parts = ymd.split('-');
  if (parts.length !== 3) return ymd;
  return `${parts[2]}/${parts[1]}/${parts[0]}`;
}

function mondayOfWeekYmd(termStartYmd: string, weekNumber: number): string {
  const base = termStartYmd.slice(0, 10);
  const [y, m, d] = base.split('-').map((v) => parseInt(v, 10));
  const start = new Date(Date.UTC(y, (m || 1) - 1, d || 1));
  const dow = start.getUTCDay();
  const diffToMon = dow === 0 ? 1 : 1 - dow;
  start.setUTCDate(start.getUTCDate() + diffToMon + (weekNumber - 1) * 7);
  return start.toISOString().slice(0, 10);
}

function colIndexToLetter(col1Based: number): string {
  let col = col1Based;
  let out = '';
  while (col > 0) {
    const rem = (col - 1) % 26;
    out = String.fromCharCode(65 + rem) + out;
    col = Math.floor((col - 1) / 26);
  }
  return out;
}

function colLetterToIndex(col: string): number {
  let res = 0;
  for (let i = 0; i < col.length; i++) {
    res = res * 26 + (col.charCodeAt(i) - 64);
  }
  return res;
}

function decodeBase64ToBytes(b64: string): Uint8Array {
  const cleaned = b64.includes(',') ? b64.split(',').pop()! : b64;
  const bin = atob(cleaned);
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) {
    bytes[i] = bin.charCodeAt(i);
  }
  return bytes;
}

// =============================================================================
// LIGHTWEIGHT SURGICAL OOXML ENGINE (ZERO EXCELJS, <10MB RAM, <50ms CPU)
// =============================================================================

type GreyFillKind = 'none' | 'header' | 'body';

class StylesPatcher {
  private xml: string;
  private xfList: string[] = [];
  private fillHeaderId = -1;
  private fillBodyId = -1;
  private cache = new Map<string, string>();
  private dirty = false;

  constructor(stylesXml: string) {
    this.xml = stylesXml;
    this.initFills();
    this.initCellXfs();
  }

  private initFills(): void {
    const match = this.xml.match(/<fills\b[^>]*>([\s\S]*?)<\/fills>/);
    if (!match) return;
    const inner = match[1];
    const existingCount = (inner.match(/<fill\b/g) || []).length;
    this.fillHeaderId = existingCount;
    this.fillBodyId = existingCount + 1;
    const added =
      '<fill><patternFill patternType="solid"><fgColor rgb="FFE5E7EB"/><bgColor indexed="64"/></patternFill></fill>' +
      '<fill><patternFill patternType="solid"><fgColor rgb="FFF3F4F6"/><bgColor indexed="64"/></patternFill></fill>';
    const newCount = existingCount + 2;
    const replacement = `<fills count="${newCount}">${inner}${added}</fills>`;
    this.xml = this.xml.replace(match[0], replacement);
    this.dirty = true;
  }

  private initCellXfs(): void {
    const match = this.xml.match(/<cellXfs\b[^>]*>([\s\S]*?)<\/cellXfs>/);
    if (!match) return;
    const inner = match[1];
    const xfRegex = /<xf\b[^>]*?(?:\/>|>[\s\S]*?<\/xf>)/g;
    let m: RegExpExecArray | null;
    while ((m = xfRegex.exec(inner)) !== null) {
      this.xfList.push(m[0]);
    }
  }

  getStyleIndex(
    baseStyleIdx: string | null,
    locked: boolean,
    greyFill: GreyFillKind = 'none',
  ): string {
    const baseKey = baseStyleIdx ?? '0';
    const cacheKey = `${baseKey}|${locked ? '1' : '0'}|${greyFill}`;
    const existing = this.cache.get(cacheKey);
    if (existing) return existing;

    const baseNum = parseInt(baseKey, 10);
    const baseXf =
      Number.isFinite(baseNum) && baseNum >= 0 && baseNum < this.xfList.length
        ? this.xfList[baseNum]
        : (this.xfList[0] ?? '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>');

    let cloned = baseXf;

    // Update or insert applyProtection="1"
    if (/\bapplyProtection="[^"]*"/.test(cloned)) {
      cloned = cloned.replace(/\bapplyProtection="[^"]*"/, 'applyProtection="1"');
    } else {
      cloned = cloned.replace(/^<xf\b/, '<xf applyProtection="1"');
    }

    // Apply grey fill if requested
    if (greyFill !== 'none' && this.fillHeaderId >= 0) {
      const targetFillId = greyFill === 'header' ? this.fillHeaderId : this.fillBodyId;
      if (/\bfillId="[^"]*"/.test(cloned)) {
        cloned = cloned.replace(/\bfillId="[^"]*"/, `fillId="${targetFillId}"`);
      } else {
        cloned = cloned.replace(/^<xf\b/, `<xf fillId="${targetFillId}"`);
      }
      if (/\bapplyFill="[^"]*"/.test(cloned)) {
        cloned = cloned.replace(/\bapplyFill="[^"]*"/, 'applyFill="1"');
      } else {
        cloned = cloned.replace(/^<xf\b/, '<xf applyFill="1"');
      }
    }

    // Update or append <protection locked="0|1"/>
    const protTag = `<protection locked="${locked ? '1' : '0'}"/>`;
    if (/<protection\b[^>]*\/>/.test(cloned)) {
      cloned = cloned.replace(/<protection\b[^>]*\/>/, protTag);
    } else if (cloned.endsWith('/>')) {
      cloned = `${cloned.slice(0, -2)}>${protTag}</xf>`;
    } else {
      cloned = cloned.replace(/<\/xf>$/, `${protTag}</xf>`);
    }

    const newIdx = String(this.xfList.length);
    this.xfList.push(cloned);
    this.cache.set(cacheKey, newIdx);
    this.dirty = true;
    return newIdx;
  }

  toXml(): string {
    if (!this.dirty) return this.xml;
    return this.xml.replace(
      /<cellXfs\b[^>]*>[\s\S]*?<\/cellXfs>/,
      `<cellXfs count="${this.xfList.length}">${this.xfList.join('')}</cellXfs>`,
    );
  }
}

interface DataValidationDef {
  sqref: string;
  type: 'list' | 'decimal';
  formula1: string;
  formula2?: string;
  errorTitle: string;
  error: string;
}

class WorksheetPatcher {
  private xml: string;
  private styles: StylesPatcher;
  private rows = new Map<
    number,
    { openTag: string; cells: Map<string, string> }
  >();

  constructor(sheetXml: string, styles: StylesPatcher) {
    this.xml = sheetXml;
    this.styles = styles;
    this.parseSheetData();
  }

  private parseSheetData(): void {
    const sdMatch = this.xml.match(/<sheetData\b[^>]*>([\s\S]*?)<\/sheetData>/);
    if (!sdMatch) return;
    const inner = sdMatch[1];
    const rowRegex = /(<row\b[^>]*>)([\s\S]*?)<\/row>/g;
    let rm: RegExpExecArray | null;
    while ((rm = rowRegex.exec(inner)) !== null) {
      const openTag = rm[1];
      const rMatch = openTag.match(/\br="(\d+)"/);
      if (!rMatch) continue;
      const rowNum = parseInt(rMatch[1], 10);
      const cellMap = new Map<string, string>();
      const cellRegex = /<c\b[^>]*?(?:\/>|>[\s\S]*?<\/c>)/g;
      let cm: RegExpExecArray | null;
      while ((cm = cellRegex.exec(rm[2])) !== null) {
        const refMatch = cm[0].match(/\br="([A-Z]+\d+)"/);
        if (refMatch) {
          cellMap.set(refMatch[1], cm[0]);
        }
      }
      this.rows.set(rowNum, { openTag, cells: cellMap });
    }
  }

  private splitRef(ref: string): { col: string; row: number } {
    const m = ref.match(/^([A-Z]+)(\d+)$/);
    if (!m) throw new Error(`Invalid cell ref: ${ref}`);
    return { col: m[1], row: parseInt(m[2], 10) };
  }

  private getOrCreateRow(rowNum: number): { openTag: string; cells: Map<string, string> } {
    let row = this.rows.get(rowNum);
    if (!row) {
      row = { openTag: `<row r="${rowNum}">`, cells: new Map() };
      this.rows.set(rowNum, row);
    }
    return row;
  }

  private extractBaseStyle(cellXml: string | undefined): string | null {
    if (!cellXml) return null;
    const m = cellXml.match(/\bs="(\d+)"/);
    return m ? m[1] : null;
  }

  private isFormulaCellXml(cellXml: string | undefined): boolean {
    if (!cellXml) return false;
    return /<f[\s>]/.test(cellXml);
  }

  setString(
    ref: string,
    value: string,
    locked: boolean,
    greyFill: GreyFillKind = 'none',
  ): void {
    const { row } = this.splitRef(ref);
    const rowObj = this.getOrCreateRow(row);
    const existing = rowObj.cells.get(ref);
    if (this.isFormulaCellXml(existing)) {
      this.setCellProtectionOnly(ref, locked, greyFill);
      return;
    }
    const sIdx = this.styles.getStyleIndex(
      this.extractBaseStyle(existing),
      locked,
      greyFill,
    );
    rowObj.cells.set(
      ref,
      `<c r="${ref}" s="${sIdx}" t="inlineStr"><is><t xml:space="preserve">${escapeXml(value)}</t></is></c>`,
    );
  }

  setNumber(
    ref: string,
    value: number,
    locked: boolean,
    greyFill: GreyFillKind = 'none',
  ): void {
    const { row } = this.splitRef(ref);
    const rowObj = this.getOrCreateRow(row);
    const existing = rowObj.cells.get(ref);
    if (this.isFormulaCellXml(existing)) {
      this.setCellProtectionOnly(ref, locked, greyFill);
      return;
    }
    const sIdx = this.styles.getStyleIndex(
      this.extractBaseStyle(existing),
      locked,
      greyFill,
    );
    rowObj.cells.set(ref, `<c r="${ref}" s="${sIdx}" t="n"><v>${value}</v></c>`);
  }

  clearCell(
    ref: string,
    locked: boolean,
    greyFill: GreyFillKind = 'none',
  ): void {
    const { row } = this.splitRef(ref);
    const rowObj = this.getOrCreateRow(row);
    const existing = rowObj.cells.get(ref);
    if (this.isFormulaCellXml(existing)) {
      this.setCellProtectionOnly(ref, locked, greyFill);
      return;
    }
    const sIdx = this.styles.getStyleIndex(
      this.extractBaseStyle(existing),
      locked,
      greyFill,
    );
    rowObj.cells.set(ref, `<c r="${ref}" s="${sIdx}"/>`);
  }

  setCellProtectionOnly(
    ref: string,
    locked: boolean,
    greyFill: GreyFillKind = 'none',
  ): void {
    const { row } = this.splitRef(ref);
    const rowObj = this.getOrCreateRow(row);
    const existing = rowObj.cells.get(ref);
    if (!existing) {
      const sIdx = this.styles.getStyleIndex(null, locked, greyFill);
      rowObj.cells.set(ref, `<c r="${ref}" s="${sIdx}"/>`);
      return;
    }
    const sIdx = this.styles.getStyleIndex(
      this.extractBaseStyle(existing),
      locked,
      greyFill,
    );
    const updated = /\bs="\d+"/.test(existing)
      ? existing.replace(/\bs="\d+"/, `s="${sIdx}"`)
      : existing.replace(/^<c\b/, `<c s="${sIdx}"`);
    rowObj.cells.set(ref, updated);
  }

  hideGridLines(): void {
    if (/showGridLines="[01]"/.test(this.xml)) {
      this.xml = this.xml.replace(/showGridLines="[01]"/g, 'showGridLines="0"');
    } else {
      this.xml = this.xml.replace(/<sheetView\b/, '<sheetView showGridLines="0"');
    }
  }

  setSheetProtection(passwordHash: string, allowRowOps: boolean): void {
    const protXml = allowRowOps
      ? `<sheetProtection password="${passwordHash}" sheet="1" objects="1" scenarios="1" selectLockedCells="0" selectUnlockedCells="0" formatRows="0" insertRows="0"/>`
      : `<sheetProtection password="${passwordHash}" sheet="1" objects="1" scenarios="1" selectLockedCells="0" selectUnlockedCells="1"/>`;
    if (/<sheetProtection\b[^>]*\/>/.test(this.xml)) {
      this.xml = this.xml.replace(/<sheetProtection\b[^>]*\/>/, protXml);
    } else {
      this.xml = this.xml.replace('</sheetData>', `</sheetData>${protXml}`);
    }
  }

  setDataValidations(validations: DataValidationDef[]): void {
    // Strip existing <dataValidations>
    this.xml = this.xml.replace(/<dataValidations\b[^>]*>[\s\S]*?<\/dataValidations>/g, '');
    if (validations.length === 0) return;

    const items = validations.map((v) => {
      if (v.type === 'list') {
        return `<dataValidation type="list" allowBlank="1" showInputMessage="1" showErrorMessage="1" errorTitle="${escapeXml(v.errorTitle)}" error="${escapeXml(v.error)}" sqref="${escapeXml(v.sqref)}"><formula1>${escapeXml(v.formula1)}</formula1></dataValidation>`;
      }
      return `<dataValidation type="decimal" operator="between" allowBlank="1" showInputMessage="1" showErrorMessage="1" errorTitle="${escapeXml(v.errorTitle)}" error="${escapeXml(v.error)}" sqref="${escapeXml(v.sqref)}"><formula1>${escapeXml(v.formula1)}</formula1><formula2>${escapeXml(v.formula2 ?? '4')}</formula2></dataValidation>`;
    });
    const dvXml = `<dataValidations count="${items.length}">${items.join('')}</dataValidations>`;

    // Insert before <pageMargins or <pageSetup or </worksheet> (ECMA-376 order)
    if (this.xml.includes('<pageMargins')) {
      this.xml = this.xml.replace('<pageMargins', `${dvXml}<pageMargins`);
    } else if (this.xml.includes('<pageSetup')) {
      this.xml = this.xml.replace('<pageSetup', `${dvXml}<pageSetup`);
    } else {
      this.xml = this.xml.replace('</worksheet>', `${dvXml}</worksheet>`);
    }
  }

  toXml(): string {
    const sortedRows = Array.from(this.rows.entries()).sort((a, b) => a[0] - b[0]);
    const rowsXml = sortedRows
      .map(([, rowObj]) => {
        const sortedCells = Array.from(rowObj.cells.entries()).sort((a, b) => {
          const colA = colLetterToIndex(a[0].replace(/\d+$/, ''));
          const colB = colLetterToIndex(b[0].replace(/\d+$/, ''));
          return colA - colB;
        });
        return `${rowObj.openTag}${sortedCells.map(([, c]) => c).join('')}</row>`;
      })
      .join('');

    return this.xml.replace(
      /<sheetData\b[^>]*>[\s\S]*?<\/sheetData>/,
      `<sheetData>${rowsXml}</sheetData>`,
    );
  }
}

function buildSimpleSheetXml(
  rows: Array<Array<string>>,
  passwordHash: string,
): string {
  const rowXmls = rows.map((cols, rIdx) => {
    const r = rIdx + 1;
    const cells = cols
      .map((val, cIdx) => {
        if (!val) return '';
        const colLetter = colIndexToLetter(cIdx + 1);
        return `<c r="${colLetter}${r}" t="inlineStr"><is><t xml:space="preserve">${escapeXml(val)}</t></is></c>`;
      })
      .filter(Boolean)
      .join('');
    return `<row r="${r}">${cells}</row>`;
  });
  return `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>` +
    `<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">` +
    `<sheetData>${rowXmls.join('')}</sheetData>` +
    `<sheetProtection password="${passwordHash}" sheet="1" objects="1" scenarios="1"/>` +
    `</worksheet>`;
}

function addOrReplaceVeryHiddenSheet(
  files: Record<string, Uint8Array>,
  sheetName: string,
  sheetXml: string,
): void {
  let wbXml = strFromU8(files['xl/workbook.xml']);
  let relsXml = strFromU8(files['xl/_rels/workbook.xml.rels']);
  let ctXml = strFromU8(files['[Content_Types].xml']);

  // Check if sheet already exists in workbook.xml
  const existingSheetRe = new RegExp(
    `<sheet\\b[^>]*\\bname="${sheetName.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}"[^>]*\\/>`,
  );
  const existingMatch = wbXml.match(existingSheetRe);
  if (existingMatch) {
    const rIdMatch = existingMatch[0].match(/r:id="([^"]+)"/);
    if (rIdMatch) {
      const rId = rIdMatch[1];
      const relRe = new RegExp(`<Relationship\\b[^>]*\\bId="${rId}"[^>]*\\/>`);
      const relMatch = relsXml.match(relRe);
      const targetMatch = relMatch?.[0].match(/Target="([^"]+)"/);
      if (targetMatch) {
        const cleanTarget = targetMatch[1].replace(/^\/+/, '');
        const fullPath = cleanTarget.startsWith('xl/') ? cleanTarget : `xl/${cleanTarget}`;
        files[fullPath] = strToU8(sheetXml);
        return;
      }
    }
  }

  // Allocate next sheetId, rId, and worksheet filename
  let maxSheetId = 0;
  for (const m of wbXml.matchAll(/\bsheetId="(\d+)"/g)) {
    const n = parseInt(m[1], 10);
    if (n > maxSheetId) maxSheetId = n;
  }
  let maxRId = 0;
  for (const m of relsXml.matchAll(/\bId="rId(\d+)"/g)) {
    const n = parseInt(m[1], 10);
    if (n > maxRId) maxRId = n;
  }
  let maxSheetFileNum = 0;
  for (const key of Object.keys(files)) {
    const m = key.match(/^xl\/worksheets\/sheet(\d+)\.xml$/);
    if (m) {
      const n = parseInt(m[1], 10);
      if (n > maxSheetFileNum) maxSheetFileNum = n;
    }
  }

  const nextSheetId = maxSheetId + 1;
  const nextRId = `rId${maxRId + 1}`;
  const nextFileNum = maxSheetFileNum + 1;
  const partPath = `xl/worksheets/sheet${nextFileNum}.xml`;

  files[partPath] = strToU8(sheetXml);

  const sheetTag = `<sheet name="${escapeXml(sheetName)}" sheetId="${nextSheetId}" state="veryHidden" r:id="${nextRId}"/>`;
  wbXml = wbXml.replace('</sheets>', `${sheetTag}</sheets>`);
  files['xl/workbook.xml'] = strToU8(wbXml);

  const relTag = `<Relationship Id="${nextRId}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="/xl/worksheets/sheet${nextFileNum}.xml"/>`;
  relsXml = relsXml.replace('</Relationships>', `${relTag}</Relationships>`);
  files['xl/_rels/workbook.xml.rels'] = strToU8(relsXml);

  const overrideTag = `<Override PartName="/${partPath}" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>`;
  if (!ctXml.includes(`PartName="/${partPath}"`)) {
    ctXml = ctXml.replace('</Types>', `${overrideTag}</Types>`);
    files['[Content_Types].xml'] = strToU8(ctXml);
  }
}

function resolveSheetPaths(files: Record<string, Uint8Array>): Map<string, string> {
  const wbXml = strFromU8(files['xl/workbook.xml']);
  const relsXml = strFromU8(files['xl/_rels/workbook.xml.rels']);

  const rIdToPath = new Map<string, string>();
  for (const m of relsXml.matchAll(/<Relationship\b[^>]*\/>/g)) {
    const tag = m[0];
    const idM = tag.match(/\bId="([^"]+)"/);
    const tM = tag.match(/\bTarget="([^"]+)"/);
    if (idM && tM) {
      const clean = tM[1].replace(/^\/+/, '');
      rIdToPath.set(idM[1], clean.startsWith('xl/') ? clean : `xl/${clean}`);
    }
  }

  const nameToPath = new Map<string, string>();
  for (const m of wbXml.matchAll(/<sheet\b[^>]*\/>/g)) {
    const tag = m[0];
    const nameM = tag.match(/\bname="([^"]+)"/);
    const rIdM = tag.match(/\br:id="([^"]+)"/);
    if (nameM && rIdM) {
      const path = rIdToPath.get(rIdM[1]);
      if (path) nameToPath.set(nameM[1], path);
    }
  }
  return nameToPath;
}

// =============================================================================
// DOMAIN INTERFACES & HELPERS
// =============================================================================

interface StaffRow {
  id: string;
  staff_code: string | null;
  name: string | null;
  department: string | null;
  school_section: string | null;
  subjects: string | null;
  night_code: string | null;
  active: boolean | null;
}

interface ClassRow {
  id: string;
  name: string;
  section: string | null;
  order_index: number | null;
}

interface SubjectRow {
  id: string;
  name: string;
  department: string | null;
  discipline_group: string | null;
}

interface AllocationRow {
  id: string;
  week_number: number;
  day_of_week: string;
  scheduled_date: string | null;
  category: string;
  position_label: string | null;
  department: string | null;
  staff_codes: string[] | null;
}

interface AssessmentRow {
  id: string;
  staff_id: string | null;
  staff_code: string | null;
  day_of_week: string | null;
  category: string | null;
  class_name: string | null;
  subject_name: string | null;
  is_absent: boolean | null;
  notes: string | null;
  sub_scores: Record<string, number[]> | null;
}

interface UnlockRow {
  id: string;
  assessment_date: string;
  schedule_type: string;
  officer_id: string;
  teacher_code: string;
  expires_at: string;
  is_used?: boolean | null;
  reason?: string | null;
}

function classSortTuple(c: ClassRow): [number, number] {
  const n = (c.name || '').trim().toUpperCase();
  const s = (c.section || '').trim().toUpperCase();
  const numMatch = n.match(/(\d+)/);
  const numVal = numMatch ? parseInt(numMatch[1], 10) : 0;
  if (n.includes('CRECHE') || n.includes('PLAY')) return [0, 0];
  if (n.includes('KG') || n.includes('PRE') || n.includes('NUR') || s.includes('NUR')) {
    return [n.includes('KG') ? 1 : 2, numVal];
  }
  if (n.includes('JSS') || /\bJS\d/.test(n) || s.includes('JUNIOR_SEC')) return [4, numVal];
  if (n.includes('SSS') || /\bSS\d/.test(n) || s.includes('SENIOR_SEC')) return [5, numVal];
  if (n.includes('BASIC') || n.includes('PRY') || n.includes('PRI') || s.includes('PRI')) {
    if (numVal >= 7 && numVal <= 9) return [4, numVal - 6];
    if (numVal >= 10) return [5, numVal - 9];
    return [3, numVal];
  }
  if (s.includes('SEC')) return [5, numVal];
  return [6, c.order_index ?? numVal];
}

function sortClasses(all: ClassRow[]): ClassRow[] {
  return [...all].sort((a, b) => {
    const [tA, gA] = classSortTuple(a);
    const [tB, gB] = classSortTuple(b);
    if (tA !== tB) return tA - tB;
    if (gA !== gB) return gA - gB;
    return compareCodesNaturally(a.name, b.name);
  });
}

function inferSectionKind(
  code: string,
  staff: StaffRow | undefined,
  slot: AllocationRow,
): 'NURSERY' | 'PRIMARY' | 'SECONDARY' {
  const cU = (code || '').toUpperCase();
  const secU = (staff?.school_section || '').toUpperCase();
  const deptU = (staff?.department || slot.department || '').toUpperCase();
  if (cU.startsWith('NUR') || secU.includes('NUR') || deptU.includes('NURSERY')) {
    return 'NURSERY';
  }
  if (cU.startsWith('PRI') || cU.startsWith('SAT-P') || secU.includes('PRI')) {
    return 'PRIMARY';
  }
  if (cU.startsWith('SEC') || cU.startsWith('SAT-S') || secU.includes('SEC')) {
    return 'SECONDARY';
  }
  const posU = (slot.position_label || '').toUpperCase();
  if (posU.includes('NUR')) return 'NURSERY';
  if (posU.includes('PRI') && !posU.includes('SEC')) return 'PRIMARY';
  return 'SECONDARY';
}

function classesForTeacher(
  code: string,
  staff: StaffRow | undefined,
  slot: AllocationRow,
  sortedClasses: ClassRow[],
): string[] {
  const kind = inferSectionKind(code, staff, slot);
  const matched = sortedClasses
    .filter((c) => {
      const sec = (c.section || '').toUpperCase();
      const nameU = (c.name || '').toUpperCase();
      if (kind === 'NURSERY') {
        return (
          sec.includes('NUR') ||
          nameU.includes('NUR') ||
          nameU.includes('CRECHE') ||
          nameU.includes('KG') ||
          nameU.includes('PRE')
        );
      }
      if (kind === 'PRIMARY') {
        return (
          (sec.includes('PRI') && !sec.includes('SEC')) ||
          /^(BASIC\s*[1-6]|PRY|PRIMARY|YEAR\s*[1-6])\b/.test(nameU)
        );
      }
      return (
        sec.includes('SEC') ||
        /^(JSS|SSS|JS\s*\d|SS\s*\d|BASIC\s*[7-9]|YEAR\s*(7|8|9|10|11|12))\b/.test(nameU)
      );
    })
    .map((c) => c.name.trim())
    .filter((n) => n.length > 0 && n.toUpperCase() !== 'NIL');

  const base =
    matched.length > 0
      ? matched
      : sortedClasses
          .map((c) => c.name.trim())
          .filter((n) => n.length > 0 && n.toUpperCase() !== 'NIL');

  return ['NIL', ...Array.from(new Set(base))];
}

function normalizeDeptKey(raw: string): string {
  return (raw || '').trim().replace(/\s+/g, ' ').toUpperCase();
}

function subjectsForTeacher(
  staff: StaffRow | undefined,
  slot: AllocationRow,
  sortedSubjects: SubjectRow[],
): string[] {
  const deptRaw = normalizeDeptKey(
    (staff?.department || '').trim() || (slot.department || '').trim(),
  );
  const explicit = (staff?.subjects || '')
    .split(/[,;/]+/)
    .map((s) => s.trim())
    .filter((s) => s.length > 0);

  const matched: string[] = [];
  const seen = new Set<string>();
  for (const raw of explicit) {
    const found = sortedSubjects.find(
      (s) => s.name.trim().toUpperCase() === raw.toUpperCase(),
    );
    const label = found ? found.name.trim() : raw;
    if (label.toUpperCase() !== 'NIL' && !seen.has(label.toUpperCase())) {
      seen.add(label.toUpperCase());
      matched.push(label);
    }
  }
  if (deptRaw.length > 0) {
    for (const s of sortedSubjects) {
      const sName = s.name.trim();
      const sNameU = sName.toUpperCase();
      if (!sName || sNameU === 'NIL' || seen.has(sNameU)) continue;
      const sDept = normalizeDeptKey(s.department || '');
      const sDisc = normalizeDeptKey(s.discipline_group || '');
      const directMatch =
        (sDept.length > 0 && sDept === deptRaw) ||
        (sDisc.length > 0 && sDisc === deptRaw);
      if (directMatch) {
        seen.add(sNameU);
        matched.push(sName);
      }
    }
  }
  const base =
    matched.length > 0
      ? matched.sort((a, b) => a.toLowerCase().localeCompare(b.toLowerCase()))
      : sortedSubjects
          .map((s) => s.name.trim())
          .filter((n) => n.length > 0 && n.toUpperCase() !== 'NIL');
  return ['NIL', ...Array.from(new Set(base))];
}

// =============================================================================
// EDGE FUNCTION ENTRYPOINT
// =============================================================================

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  if (req.method !== 'POST') {
    return jsonResponse({ error: 'Method not allowed' }, 405);
  }

  try {
    const supabaseUrl = Deno.env.get('SUPABASE_URL');
    const secretKey =
      Deno.env.get('SUPABASE_SECRET_KEY') ??
      Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
    const sheetPassword = Deno.env.get('EXCEL_SHEET_PASSWORD') || '12345678';
    const passwordHash = computeExcelPasswordHash(sheetPassword);

    if (!supabaseUrl || !secretKey) {
      return jsonResponse(
        { error: 'Missing server SUPABASE_URL or SUPABASE_SECRET_KEY.' },
        500,
      );
    }

    const authHeader = req.headers.get('Authorization') || '';
    const jwt = authHeader.replace(/^Bearer\s+/i, '').trim();
    if (!jwt) {
      return jsonResponse({ error: 'Missing Authorization Bearer token.' }, 401);
    }

    const adminClient = createClient(supabaseUrl, secretKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });

    const { data: userData, error: authErr } = await adminClient.auth.getUser(jwt);
    if (authErr || !userData?.user) {
      return jsonResponse({ error: 'Invalid or expired session token.' }, 401);
    }
    const callerUser = userData.user;

    const { data: callerProfile } = await adminClient
      .from('appraisal_user_roles')
      .select('user_id, full_name, app_role, status, is_owner')
      .eq('user_id', callerUser.id)
      .maybeSingle();

    const callerRoleLower = (callerProfile?.app_role || '').toString().toLowerCase();
    const isAdmin =
      callerRoleLower === 'appraisal_super_admin' ||
      callerRoleLower === 'appraisal_admin' ||
      callerRoleLower === 'admin' ||
      callerProfile?.is_owner === true;

    // Parse multipart/form-data OR JSON payload
    let templateBytes: Uint8Array | null = null;
    let weekNumber = 1;
    let targetOfficerId = callerUser.id;
    let requestedTermTitle = '';

    const contentType = (req.headers.get('content-type') || '').toLowerCase();
    if (contentType.includes('multipart/form-data')) {
      const form = await req.formData();
      const fileEntry = form.get('template');
      if (fileEntry instanceof File) {
        templateBytes = new Uint8Array(await fileEntry.arrayBuffer());
      }
      weekNumber = parseInt(String(form.get('week_number') || '1'), 10) || 1;
      const reqOfficer = String(form.get('target_officer_id') || '').trim();
      if (reqOfficer && isAdmin) {
        targetOfficerId = reqOfficer;
      }
      requestedTermTitle = String(form.get('term_title') || '').trim();
    } else {
      const body = (await req.json()) as Record<string, unknown>;
      if (typeof body.template_base64 === 'string' && body.template_base64.length > 0) {
        templateBytes = decodeBase64ToBytes(body.template_base64);
      }
      weekNumber = Number(body.week_number) || 1;
      const reqOfficer = String(body.target_officer_id || '').trim();
      if (reqOfficer && isAdmin) {
        targetOfficerId = reqOfficer;
      }
      requestedTermTitle = String(body.term_title || '').trim();
    }

    if (!templateBytes || templateBytes.byteLength < 100) {
      return jsonResponse(
        { error: 'Master .xlsx template file is required in request.' },
        400,
      );
    }

    // Server time (single source of truth)
    const nowUtc = new Date();
    const todayLagosYmd = lagosTodayYmd(nowUtc);

    // Fetch DB state in parallel
    const [configRes, officerRes, staffRes, classesRes, subjectsRes] =
      await Promise.all([
        adminClient
          .from('appraisal_term_config')
          .select('school_name, term_title, term_start_date, current_week, allocation_config')
          .limit(1)
          .maybeSingle(),
        adminClient
          .from('appraisal_user_roles')
          .select('user_id, full_name, email, app_role, duty_mode')
          .eq('user_id', targetOfficerId)
          .maybeSingle(),
        adminClient
          .from('staff')
          .select('id, staff_code, name, department, school_section, subjects, night_code, active'),
        adminClient
          .from('classes')
          .select('id, name, section, order_index'),
        adminClient
          .from('subjects')
          .select('id, name, department, discipline_group'),
      ]);

    const configRow = configRes.data;
    const termTitle =
      requestedTermTitle ||
      String(configRow?.term_title || 'FIRST TERM 2026/2027').trim();
    const termStartYmd = String(
      configRow?.term_start_date || todayLagosYmd,
    ).slice(0, 10);
    const currentWeek = Number(configRow?.current_week) || 1;
    const allocCfg =
      configRow?.allocation_config &&
      typeof configRow.allocation_config === 'object'
        ? (configRow.allocation_config as Record<string, unknown>)
        : {};
    const rawVisibleWeeks = allocCfg.visible_weeks;

    // Enforce Admin-configured week visibility strictly for non-admin officers.
    if (!isAdmin) {
      if (Array.isArray(rawVisibleWeeks)) {
        const allowed = new Set(
          rawVisibleWeeks.map((v) => Number(v)).filter((n) => Number.isFinite(n)),
        );
        if (!allowed.has(weekNumber)) {
          return jsonResponse(
            {
              error: `Week ${weekNumber} is not enabled by Admin for officers and cannot be downloaded.`,
            },
            403,
          );
        }
      } else if (weekNumber > currentWeek + 2) {
        return jsonResponse(
          {
            error: `Week ${weekNumber} is not yet available for download. You can only download up to Week ${currentWeek + 2}.`,
          },
          403,
        );
      }
    }

    const officerName = String(
      officerRes.data?.full_name || callerProfile?.full_name || 'DIRECTORATE OFFICER',
    )
      .trim()
      .toUpperCase();

    const [allocRes, assessRes, unlocksRes] = await Promise.all([
      adminClient
        .from('appraisal_allocations')
        .select(
          'id, week_number, day_of_week, scheduled_date, category, position_label, department, staff_codes',
        )
        .eq('officer_user_id', targetOfficerId)
        .eq('week_number', weekNumber)
        .ilike('term_title', termTitle),
      adminClient
        .from('appraisal_assessments')
        .select(
          'id, staff_id, staff_code, day_of_week, category, class_name, subject_name, is_absent, notes, sub_scores',
        )
        .eq('officer_user_id', targetOfficerId)
        .eq('week_number', weekNumber)
        .ilike('term_title', termTitle),
      adminClient
        .from('assessment_mercy_unlocks')
        .select(
          'id, assessment_date, schedule_type, officer_id, teacher_code, expires_at, is_used, reason',
        )
        .eq('officer_id', targetOfficerId)
        .eq('week_number', weekNumber),
    ]);
    if (allocRes.error) {
      console.error('[export-assessment-sheet] allocRes error:', allocRes.error);
    }
    if (assessRes.error) {
      console.error('[export-assessment-sheet] assessRes error:', assessRes.error);
    }
    if (unlocksRes.error) {
      console.error('[export-assessment-sheet] unlocksRes error:', unlocksRes.error);
    }

    const allocations = (allocRes.data || []) as AllocationRow[];
    const submissions = (assessRes.data || []) as AssessmentRow[];
    const allUnlocks = (unlocksRes.data || []) as UnlockRow[];
    const activeUnlocks = allUnlocks.filter((u) => {
      if (u.is_used === true) return false;
      const exp = Date.parse(u.expires_at);
      return Number.isFinite(exp) && exp > nowUtc.getTime();
    });

    const staffList = (staffRes.data || []) as StaffRow[];
    const staffByCode = new Map<string, StaffRow>();
    const staffByNightCode = new Map<string, StaffRow>();
    const staffById = new Map<string, StaffRow>();
    for (const s of staffList) {
      staffById.set(s.id, s);
      const c = (s.staff_code || '').trim().toUpperCase();
      if (c) staffByCode.set(c, s);
      const nc = (s.night_code || '').trim().toUpperCase();
      if (nc) staffByNightCode.set(nc, s);
    }

    const sortedClasses = sortClasses((classesRes.data || []) as ClassRow[]);
    let rawSubjects = (subjectsRes.data || []) as SubjectRow[];
    if (subjectsRes.error) {
      const fallbackSubRes = await adminClient
        .from('subjects')
        .select('id, name, department');
      rawSubjects = ((fallbackSubRes.data || []) as SubjectRow[]);
    }
    const sortedSubjects = [...rawSubjects].sort((a, b) =>
      (a.name || '').toLowerCase().localeCompare((b.name || '').toLowerCase()),
    );

    const allClassNames = [
      'NIL',
      ...Array.from(
        new Set(
          sortedClasses
            .map((c) => c.name.trim())
            .filter((n) => n.length > 0 && n.toUpperCase() !== 'NIL'),
        ),
      ),
    ];
    const allSubjectNames = [
      'NIL',
      ...Array.from(
        new Set(
          sortedSubjects
            .map((s) => s.name.trim())
            .filter((n) => n.length > 0 && n.toUpperCase() !== 'NIL'),
        ),
      ),
    ];

    // Unzip master template in memory with fflate (fast, minimal memory)
    const files = unzipSync(templateBytes);
    const sheetPaths = resolveSheetPaths(files);
    const styles = new StylesPatcher(strFromU8(files['xl/styles.xml']));

    // Collect columns for veryHidden `_LISTS` sheet
    const listColumns: Array<{ key: string; items: string[] }> = [];
    const listRangeCache = new Map<string, string>();
    const registerListRange = (key: string, items: string[]): string => {
      if (items.length === 0) return '';
      const cached = listRangeCache.get(key);
      if (cached) return cached;
      const colIdx = listColumns.length + 1;
      const colLetter = colIndexToLetter(colIdx);
      listColumns.push({ key, items });
      const formulaRange = `'_LISTS'!$${colLetter}$2:$${colLetter}$${1 + items.length}`;
      listRangeCache.set(key, formulaRange);
      return formulaRange;
    };

    const manualClassRange = registerListRange('ALL_CLS', allClassNames);
    const manualSubjectRange = registerListRange('ALL_SUB', allSubjectNames);

    const exportToken = crypto.randomUUID();
    const weekMondayYmd = mondayOfWeekYmd(termStartYmd, weekNumber);
    const allocatedMetaMap: Record<
      string,
      {
        date: string;
        scheduleType: string;
        columns: Record<string, { code: string; name: string; status: string }>;
      }
    > = {};
    const usedUnlockIds = new Set<string>();

    // Patch each day sheet in place
    for (const dayDef of DAILY_SHEETS) {
      const sheetPath = sheetPaths.get(dayDef.sheetName);
      if (!sheetPath || !files[sheetPath]) continue;

      const patcher = new WorksheetPatcher(strFromU8(files[sheetPath]), styles);

      const daySlots = allocations.filter((a) => {
        const dLower = (a.day_of_week || '').trim().toLowerCase();
        const catLower = (a.category || '').trim().toLowerCase();
        if (dayDef.scheduleType === 'night') {
          return catLower === 'nightschool' || catLower === 'night_school' || dLower === 'night';
        }
        if (dayDef.scheduleType === 'saturday') {
          return (
            catLower === 'saturdayschool' ||
            catLower === 'saturday_school' ||
            dLower.includes('sat')
          );
        }
        return (
          dLower === dayDef.dayOfWeek.toLowerCase() &&
          !catLower.includes('night') &&
          !catLower.includes('saturday')
        );
      });

      const daySubs = submissions.filter((s) => {
        const dLower = (s.day_of_week || '').trim().toLowerCase();
        const catLower = (s.category || '').trim().toLowerCase();
        if (dayDef.scheduleType === 'night') {
          return catLower === 'nightschool' || catLower === 'night_school' || dLower === 'night';
        }
        if (dayDef.scheduleType === 'saturday') {
          return (
            catLower === 'saturdayschool' ||
            catLower === 'saturday_school' ||
            dLower.includes('sat')
          );
        }
        return (
          dLower === dayDef.dayOfWeek.toLowerCase() &&
          !catLower.includes('night') &&
          !catLower.includes('saturday')
        );
      });

      const firstSlotDate = daySlots.find((s) => s.scheduled_date)?.scheduled_date;
      const scheduledYmd = firstSlotDate
        ? firstSlotDate.slice(0, 10)
        : addDaysYmd(weekMondayYmd, dayDef.dayOffset);

      // Update locked header metadata cells E4, H4, M4
      patcher.setString('E4', formatDdMmYyyy(scheduledYmd), true);
      patcher.setString('H4', `WEEK: ${weekNumber}`, true);
      patcher.setString('M4', officerName, true);

      type AssignedEntry = {
        code: string;
        staff?: StaffRow;
        slot: AllocationRow;
        existingSub?: AssessmentRow;
      };
      const entries: AssignedEntry[] = [];
      const seenCodes = new Set<string>();

      for (const slot of daySlots) {
        const codes = Array.isArray(slot.staff_codes) ? slot.staff_codes : [];
        for (const rawCode of codes) {
          const code = String(rawCode || '').trim().toUpperCase();
          if (!code || seenCodes.has(code)) continue;
          seenCodes.add(code);
          const staff = staffByCode.get(code) ?? staffByNightCode.get(code);
          entries.push({ code, staff, slot });
        }
      }

      for (const sub of daySubs) {
        const code = (sub.staff_code || '').trim().toUpperCase();
        if (code && seenCodes.has(code)) continue;
        if (code) seenCodes.add(code);
        const staff =
          (code ? staffByCode.get(code) ?? staffByNightCode.get(code) : undefined) ??
          (sub.staff_id ? staffById.get(sub.staff_id) : undefined);
        entries.push({
          code: code || (sub.staff_id || 'SUBMITTED').slice(0, 8).toUpperCase(),
          staff,
          slot: {
            id: `submitted-${sub.id}`,
            week_number: weekNumber,
            day_of_week: dayDef.dayOfWeek,
            scheduled_date: scheduledYmd,
            category: sub.category || 'nurseryPrimary',
            position_label: sub.category || '',
            department: staff?.department || '',
            staff_codes: code ? [code] : [],
          },
          existingSub: sub,
        });
      }

      entries.sort((a, b) => compareCodesNaturally(a.code, b.code));

      for (const entry of entries) {
        if (!entry.existingSub) {
          entry.existingSub = daySubs.find((s) => {
            const sc = (s.staff_code || '').trim().toUpperCase();
            if (sc && sc === entry.code) return true;
            if (entry.staff?.id && s.staff_id === entry.staff.id) return true;
            return false;
          });
        }
      }

      const dayIsPast = scheduledYmd < todayLagosYmd;
      const dayHasAnyActiveUnlock =
        dayIsPast &&
        activeUnlocks.some(
          (u) =>
            u.schedule_type.toLowerCase() === dayDef.scheduleType &&
            u.assessment_date.slice(0, 10) === scheduledYmd,
        );
      const dayPastLocked = dayIsPast && !dayHasAnyActiveUnlock;

      const sheetColumnsMeta: Record<
        string,
        { code: string; name: string; status: string }
      > = {};
      const validations: DataValidationDef[] = [];
      const unlockedScoreRanges: string[] = [];

      // Process 15 teacher columns: D (col 4) .. R (col 18)
      for (let colOffset = 0; colOffset < 15; colOffset++) {
        const colIdx = 4 + colOffset;
        const colLetter = colIndexToLetter(colIdx);
        const isAllocated = colOffset < Math.min(entries.length, 15);
        const entry = isAllocated ? entries[colOffset] : undefined;

        if (isAllocated && entry) {
          const isCbtEntry =
            entry.code === 'CBT' ||
            (entry.slot.position_label || '').toUpperCase().includes('CBT') ||
            (entry.slot.department || '').toUpperCase().includes('CBT') ||
            (entry.staff?.department || '').toUpperCase().includes('CBT');

          if (isCbtEntry) {
            // CBT is a view-only school marker — auto-fill as NIL (not assessable), locked
            patcher.setString(`${colLetter}7`, 'CBT', true);
            patcher.setString(`${colLetter}8`, 'NIL', true, 'header');
            patcher.setString(`${colLetter}9`, 'NIL', true, 'body');
            for (const rows of SUB_PARAM_GROUPS) {
              for (const r of rows) {
                patcher.clearCell(`${colLetter}${r}`, true, 'body');
              }
            }
            sheetColumnsMeta[colLetter] = {
              code: 'CBT',
              name: 'CBT',
              status: 'cbt_view_only',
            };
            continue;
          }

          const displayName = entry.staff?.name?.trim()
            ? `${entry.staff.name.trim()} (${entry.code})`
            : entry.code;

          // Row 7: Allocated teacher name is ALWAYS strictly locked
          patcher.setString(`${colLetter}7`, displayName, true);

          const activeUnlockForTeacher = activeUnlocks.find(
            (u) =>
              u.schedule_type.toLowerCase() === dayDef.scheduleType &&
              u.assessment_date.slice(0, 10) === scheduledYmd &&
              u.teacher_code.trim().toUpperCase() === entry.code,
          );
          const isAbsentReopened =
            entry.existingSub?.is_absent === true && Boolean(activeUnlockForTeacher);

          if (entry.existingSub && !isAbsentReopened) {
            const sub = entry.existingSub;
            const clsLabel = sub.is_absent
              ? (sub.class_name || '').trim() || 'NIL'
              : (sub.class_name || '').trim();
            const subLabel = sub.is_absent
              ? (sub.subject_name || '').trim() || 'NIL'
              : (sub.subject_name || '').trim();

            patcher.setString(`${colLetter}8`, clsLabel, true);
            patcher.setString(`${colLetter}9`, subLabel, true);

            const scoresObj = sub.sub_scores || {};
            for (let pIdx = 0; pIdx < SUB_PARAM_GROUPS.length; pIdx++) {
              const rows = SUB_PARAM_GROUPS[pIdx];
              const pScores = Array.isArray(scoresObj[String(pIdx)])
                ? scoresObj[String(pIdx)]
                : [];
              for (let spIdx = 0; spIdx < rows.length; spIdx++) {
                const rawVal = spIdx < pScores.length ? Number(pScores[spIdx]) : 0;
                patcher.setNumber(
                  `${colLetter}${rows[spIdx]}`,
                  Number.isFinite(rawVal) ? rawVal : 0,
                  true,
                );
              }
            }

            sheetColumnsMeta[colLetter] = {
              code: entry.code,
              name: displayName,
              status: 'submitted',
            };
          } else {
            const matchingUnlock =
              dayIsPast || isAbsentReopened ? activeUnlockForTeacher : undefined;

            if (matchingUnlock) {
              usedUnlockIds.add(matchingUnlock.id);
            }

            const isLockedMissed = dayIsPast && !matchingUnlock;
            if (isLockedMissed) {
              patcher.setString(
                `${colLetter}8`,
                'LOCKED - Request Admin Unlock',
                true,
                'header',
              );
              patcher.clearCell(`${colLetter}9`, true, 'body');
              for (const rows of SUB_PARAM_GROUPS) {
                for (const r of rows) {
                  patcher.clearCell(`${colLetter}${r}`, true, 'body');
                }
              }
              sheetColumnsMeta[colLetter] = {
                code: entry.code,
                name: displayName,
                status: 'missed_locked',
              };
            } else {
              patcher.clearCell(`${colLetter}8`, false);
              patcher.clearCell(`${colLetter}9`, false);

              const tClasses = classesForTeacher(
                entry.code,
                entry.staff,
                entry.slot,
                sortedClasses,
              );
              const tSubjects = subjectsForTeacher(
                entry.staff,
                entry.slot,
                sortedSubjects,
              );
              const classFormula = registerListRange(`CLS_${entry.code}`, tClasses);
              const subjectFormula = registerListRange(`SUB_${entry.code}`, tSubjects);

              if (classFormula) {
                validations.push({
                  sqref: `${colLetter}8`,
                  type: 'list',
                  formula1: classFormula,
                  errorTitle: 'Invalid Class',
                  error: 'Select a valid Class (or NIL if teacher was absent).',
                });
              }
              if (subjectFormula) {
                validations.push({
                  sqref: `${colLetter}9`,
                  type: 'list',
                  formula1: subjectFormula,
                  errorTitle: 'Invalid Subject',
                  error: 'Select a valid Subject (or NIL if teacher was absent).',
                });
              }

              for (const rows of SUB_PARAM_GROUPS) {
                for (const r of rows) {
                  patcher.clearCell(`${colLetter}${r}`, false);
                }
                unlockedScoreRanges.push(
                  `${colLetter}${rows[0]}:${colLetter}${rows[rows.length - 1]}`,
                );
              }

              sheetColumnsMeta[colLetter] = {
                code: entry.code,
                name: displayName,
                status: matchingUnlock ? 'unlocked' : 'active',
              };
            }
          }
        } else {
          if (dayPastLocked) {
            patcher.clearCell(`${colLetter}7`, true, 'body');
            patcher.clearCell(`${colLetter}8`, true, 'body');
            patcher.clearCell(`${colLetter}9`, true, 'body');
            for (const rows of SUB_PARAM_GROUPS) {
              for (const r of rows) {
                patcher.clearCell(`${colLetter}${r}`, true, 'body');
              }
            }
          } else {
            patcher.clearCell(`${colLetter}7`, false);
            patcher.clearCell(`${colLetter}8`, false);
            patcher.clearCell(`${colLetter}9`, false);

            if (manualClassRange) {
              validations.push({
                sqref: `${colLetter}8`,
                type: 'list',
                formula1: manualClassRange,
                errorTitle: 'Invalid Class',
                error: 'Select a valid Class (or NIL).',
              });
            }
            if (manualSubjectRange) {
              validations.push({
                sqref: `${colLetter}9`,
                type: 'list',
                formula1: manualSubjectRange,
                errorTitle: 'Invalid Subject',
                error: 'Select a valid Subject (or NIL).',
              });
            }
            for (const rows of SUB_PARAM_GROUPS) {
              for (const r of rows) {
                patcher.clearCell(`${colLetter}${r}`, false);
              }
              unlockedScoreRanges.push(
                `${colLetter}${rows[0]}:${colLetter}${rows[rows.length - 1]}`,
              );
            }
          }
        }

        // Guarantee ALL formula total rows remain strictly locked & intact
        for (const fRow of FORMULA_TOTAL_ROWS) {
          patcher.setCellProtectionOnly(`${colLetter}${fRow}`, true);
        }
      }

      if (unlockedScoreRanges.length > 0) {
        validations.unshift({
          sqref: unlockedScoreRanges.join(' '),
          type: 'decimal',
          formula1: '0',
          formula2: '4',
          errorTitle: 'Invalid Score',
          error: 'Enter a score between 0 and 4.',
        });
      }

      allocatedMetaMap[dayDef.sheetName] = {
        date: scheduledYmd,
        scheduleType: dayDef.scheduleType,
        columns: sheetColumnsMeta,
      };

      patcher.setDataValidations(validations);
      patcher.hideGridLines();
      patcher.setSheetProtection(passwordHash, true);
      files[sheetPath] = strToU8(patcher.toXml());

      // Keep collation sheet formulas 100% intact & fully protected
      const colPath = sheetPaths.get(dayDef.collationSheet);
      if (colPath && files[colPath]) {
        const colPatcher = new WorksheetPatcher(strFromU8(files[colPath]), styles);
        colPatcher.hideGridLines();
        colPatcher.setSheetProtection(passwordHash, false);
        files[colPath] = strToU8(colPatcher.toXml());
      }
    }

    // Write updated styles.xml
    files['xl/styles.xml'] = strToU8(styles.toXml());

    // Build veryHidden `_LISTS` sheet
    const maxListLen = listColumns.reduce(
      (max, col) => Math.max(max, col.items.length),
      0,
    );
    const listsRows: string[][] = [listColumns.map((c) => c.key)];
    for (let i = 0; i < maxListLen; i++) {
      listsRows.push(listColumns.map((c) => c.items[i] ?? ''));
    }
    addOrReplaceVeryHiddenSheet(
      files,
      '_LISTS',
      buildSimpleSheetXml(listsRows, passwordHash),
    );

    // Build veryHidden `_meta` sheet for tamper-proof backend import verification
    const metaRows: string[][] = [
      ['officer_id', targetOfficerId],
      ['officer_name', officerName],
      ['assessment_period_id', `${termTitle}|W${weekNumber}`],
      ['term_title', termTitle],
      ['week_number', String(weekNumber)],
      ['export_timestamp', nowUtc.toISOString()],
      ['export_token', exportToken],
      ['unlock_ids', Array.from(usedUnlockIds).join(',')],
      ['allocated_map', JSON.stringify(allocatedMetaMap)],
    ];
    addOrReplaceVeryHiddenSheet(
      files,
      '_meta',
      buildSimpleSheetXml(metaRows, passwordHash),
    );

    // Stamp export_token onto active mercy unlocks included in this sheet (non-blocking)
    if (usedUnlockIds.size > 0) {
      try {
        await adminClient
          .from('assessment_mercy_unlocks')
          .update({ export_token: exportToken })
          .in('id', Array.from(usedUnlockIds));
      } catch (err) {
        console.warn('[export-assessment-sheet] unlock token stamp warning:', err);
      }
    }

    const outBytes = zipSync(files, { level: 6 });
    const safeOfficer = officerName.replace(/[^A-Z0-9\s_-]/g, '').trim() || 'OFFICER';
    const fileName = `${safeOfficer} WEEK ${weekNumber}.xlsx`;

    return new Response(outBytes, {
      status: 200,
      headers: {
        ...corsHeaders,
        'Content-Type': 'application/octet-stream',
        'Content-Disposition': `attachment; filename="${fileName}"`,
        'X-Export-Token': exportToken,
        'X-Server-Timestamp': nowUtc.toISOString(),
        'X-Export-Filename': fileName,
      },
    });
  } catch (err) {
    console.error('[export-assessment-sheet] error:', err);
    return jsonResponse(
      {
        error:
          err instanceof Error
            ? err.message
            : 'Unexpected error generating assessment workbook.',
      },
      500,
    );
  }
});
