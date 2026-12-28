import { createClient } from '@supabase/supabase-js';
import ExcelJS from 'exceljs';

const corsHeaders: Record<string, string> = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers':
    'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

const DAILY_SHEETS: Array<{
  sheetName: string;
  dayOfWeek: string;
  scheduleType: 'weekday' | 'saturday' | 'night';
  dayOffset: number;
}> = [
  { sheetName: 'MONDAY', dayOfWeek: 'Monday', scheduleType: 'weekday', dayOffset: 0 },
  { sheetName: 'TUESDAY', dayOfWeek: 'Tuesday', scheduleType: 'weekday', dayOffset: 1 },
  { sheetName: 'WEDNESDAY', dayOfWeek: 'Wednesday', scheduleType: 'weekday', dayOffset: 2 },
  { sheetName: 'THURSDAY', dayOfWeek: 'Thursday', scheduleType: 'weekday', dayOffset: 3 },
  { sheetName: 'SATURDAY', dayOfWeek: 'Saturday', scheduleType: 'saturday', dayOffset: 5 },
  { sheetName: 'NIGHT', dayOfWeek: 'Night', scheduleType: 'night', dayOffset: 0 },
];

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

const PARAMETER_NAMES: string[] = [
  'Appearance',
  'Tutorial Time Management',
  'Class Management & Discipline',
  'Teaching Knowledge & Job Communication',
  'Critical Thinking',
  'Knowledge of Teaching Topic',
  "Focus on Pupil/Student's Satisfaction",
  'Value Addition / Innovation',
  'Flexible Grouping',
  'Output Quality of Work / Note Checking',
];

const EXCEL_ERRORS = new Set([
  '#REF!',
  '#NAME?',
  '#VALUE!',
  '#N/A',
  '#DIV/0!',
  '#NUM!',
  '#NULL!',
]);

function jsonResponse(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

function lagosTodayYmd(nowUtc: Date): string {
  const wat = new Date(nowUtc.getTime() + 60 * 60 * 1000);
  return wat.toISOString().slice(0, 10);
}

function addDaysYmd(ymd: string, deltaDays: number): string {
  const [y, m, d] = ymd.split('-').map((v) => parseInt(v, 10));
  const dt = new Date(Date.UTC(y, (m || 1) - 1, (d || 1) + deltaDays));
  return dt.toISOString().slice(0, 10);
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

function decodeBase64ToBytes(b64: string): Uint8Array {
  const cleaned = b64.includes(',') ? b64.split(',').pop()! : b64;
  const bin = atob(cleaned);
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) {
    bytes[i] = bin.charCodeAt(i);
  }
  return bytes;
}

function cellText(cell: ExcelJS.Cell): string {
  const v = cell.value;
  if (v === null || v === undefined) return '';
  if (typeof v === 'string') return v.trim();
  if (typeof v === 'number' || typeof v === 'boolean') return String(v).trim();
  if (v instanceof Date) return v.toISOString().slice(0, 10);
  if (typeof v === 'object') {
    const obj = v as Record<string, unknown>;
    if (Array.isArray(obj.richText)) {
      return (obj.richText as Array<{ text?: string }>)
        .map((r) => r.text || '')
        .join('')
        .trim();
    }
    if ('result' in obj && obj.result !== undefined && obj.result !== null) {
      return String(obj.result).trim();
    }
    if ('text' in obj && obj.text !== undefined) {
      return String(obj.text).trim();
    }
  }
  return '';
}

function cellNumber(cell: ExcelJS.Cell): number | null {
  const v = cell.value;
  if (v === null || v === undefined) return null;
  if (typeof v === 'number') return Number.isFinite(v) ? v : null;
  if (typeof v === 'string') {
    const t = v.trim();
    if (!t || EXCEL_ERRORS.has(t.toUpperCase())) return null;
    const parsed = Number(t);
    return Number.isFinite(parsed) ? parsed : null;
  }
  if (typeof v === 'object') {
    const obj = v as Record<string, unknown>;
    if ('result' in obj && typeof obj.result === 'number' && Number.isFinite(obj.result)) {
      return obj.result;
    }
  }
  return null;
}

function extractCodeFromHeader(header: string): string {
  const paren = header.match(/\(([^)]+)\)\s*$/);
  if (paren && paren[1]) return paren[1].trim().toUpperCase();
  const numOnly = header.match(/^(?:[A-Z]+-\d+|\d+)$/i);
  if (numOnly) return numOnly[0].trim().toUpperCase();
  return '';
}

function inferCategory(
  scheduleType: 'weekday' | 'saturday' | 'night',
  staff: StaffRow | undefined,
  slotCategory?: string,
): string {
  if (scheduleType === 'night') return 'nightSchool';
  if (scheduleType === 'saturday') return 'saturdaySchool';
  if (slotCategory && slotCategory.trim()) return slotCategory.trim();
  const sec = (staff?.school_section || '').toUpperCase();
  if (sec.includes('NUR') || sec.includes('PRI')) return 'nurseryPrimary';
  return 'secondary';
}

interface StaffRow {
  id: string;
  staff_code: string | null;
  name: string | null;
  department: string | null;
  school_section: string | null;
  night_code: string | null;
}

interface ClassRow {
  id: string;
  name: string;
}

interface SubjectRow {
  id: string;
  name: string;
}

interface AllocationRow {
  id: string;
  week_number: number;
  day_of_week: string;
  scheduled_date: string | null;
  category: string;
  department: string | null;
  staff_codes: string[] | null;
}

interface AssessmentRow {
  id: string;
  staff_id: string | null;
  staff_code: string | null;
  day_of_week: string | null;
  category: string | null;
  assessment_date: string | null;
}

interface UnlockRow {
  id: string;
  assessment_date: string;
  schedule_type: string;
  officer_id: string;
  teacher_code: string;
  expires_at: string;
  is_used?: boolean | null;
}

interface MetaColumnEntry {
  code: string;
  name: string;
  status: string;
}

interface MetaDayEntry {
  date: string;
  scheduleType: string;
  columns: Record<string, MetaColumnEntry>;
}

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
      .select('user_id, full_name, app_role, is_owner')
      .eq('user_id', callerUser.id)
      .maybeSingle();

    const callerRoleLower = (callerProfile?.app_role || '').toString().toLowerCase();
    const isAdmin =
      callerRoleLower === 'appraisal_super_admin' ||
      callerRoleLower === 'appraisal_admin' ||
      callerRoleLower === 'admin' ||
      callerProfile?.is_owner === true;

    // Read uploaded .xlsx file
    let fileBytes: Uint8Array | null = null;
    let fileName = 'upload.xlsx';
    const contentType = (req.headers.get('content-type') || '').toLowerCase();
    if (contentType.includes('multipart/form-data')) {
      const form = await req.formData();
      const entry = form.get('file');
      if (entry instanceof File) {
        fileName = entry.name || fileName;
        fileBytes = new Uint8Array(await entry.arrayBuffer());
      }
    } else {
      const body = (await req.json()) as Record<string, unknown>;
      if (typeof body.file_base64 === 'string' && body.file_base64.length > 0) {
        fileBytes = decodeBase64ToBytes(body.file_base64);
      }
      if (typeof body.file_name === 'string' && body.file_name.trim()) {
        fileName = body.file_name.trim();
      }
    }

    if (!fileBytes || fileBytes.byteLength < 100) {
      return jsonResponse({ error: 'Uploaded .xlsx file is empty or invalid.' }, 400);
    }

    // Parse workbook with ExcelJS
    const workbook = new ExcelJS.Workbook();
    await workbook.xlsx.load(fileBytes.buffer);

    // 1. VERIFY HIDDEN `_meta` SHEET
    const metaSheet = workbook.getWorksheet('_meta');
    if (!metaSheet) {
      return jsonResponse(
        {
          error:
            'Missing verification metadata (_meta). Please download a fresh assessment sheet from the app and re-upload.',
        },
        400,
      );
    }

    const meta: Record<string, string> = {};
    metaSheet.eachRow((row) => {
      const k = cellText(row.getCell(1));
      const v = cellText(row.getCell(2));
      if (k) meta[k] = v;
    });

    const metaOfficerId = (meta.officer_id || '').trim();
    const metaTermTitle = (meta.term_title || '').trim();
    const metaWeekNumber = parseInt(meta.week_number || '0', 10) || 0;
    const metaOfficerName = (meta.officer_name || '').trim().toUpperCase();

    if (!metaOfficerId || metaWeekNumber <= 0) {
      return jsonResponse(
        {
          error:
            'Workbook metadata is incomplete or corrupted. Download a fresh assessment sheet and try again.',
        },
        400,
      );
    }

    // Prevent officers from uploading another officer's sheet
    if (!isAdmin && metaOfficerId !== callerUser.id) {
      return jsonResponse(
        {
          error:
            'Sheet ownership mismatch: this workbook belongs to a different officer and cannot be uploaded under your account.',
        },
        403,
      );
    }

    let allocatedMap: Record<string, MetaDayEntry> = {};
    if (meta.allocated_map) {
      try {
        allocatedMap = JSON.parse(meta.allocated_map) as Record<
          string,
          MetaDayEntry
        >;
      } catch {
        allocatedMap = {};
      }
    }

    // Server time (Africa/Lagos) — NEVER trust client date
    const nowUtc = new Date();
    const todayLagosYmd = lagosTodayYmd(nowUtc);

    // Query authoritative DB state in parallel
    const [
      configRes,
      officerRes,
      allocRes,
      existingAssessRes,
      unlocksRes,
      staffRes,
      classesRes,
      subjectsRes,
    ] = await Promise.all([
      adminClient
        .from('appraisal_term_config')
        .select('term_title, term_start_date, current_cycle')
        .limit(1)
        .maybeSingle(),
      adminClient
        .from('appraisal_user_roles')
        .select('user_id, full_name')
        .eq('user_id', metaOfficerId)
        .maybeSingle(),
      adminClient
        .from('appraisal_allocations')
        .select(
          'id, week_number, day_of_week, scheduled_date, category, department, staff_codes',
        )
        .eq('officer_user_id', metaOfficerId)
        .eq('week_number', metaWeekNumber),
      adminClient
        .from('appraisal_assessments')
        .select(
          'id, staff_id, staff_code, day_of_week, category, assessment_date',
        )
        .eq('officer_user_id', metaOfficerId)
        .eq('week_number', metaWeekNumber),
      adminClient
        .from('assessment_mercy_unlocks')
        .select(
          'id, assessment_date, schedule_type, officer_id, teacher_code, expires_at, is_used',
        )
        .eq('officer_id', metaOfficerId)
        .eq('week_number', metaWeekNumber),
      adminClient
        .from('staff')
        .select('id, staff_code, name, department, school_section, night_code'),
      adminClient.from('classes').select('id, name'),
      adminClient.from('subjects').select('id, name'),
    ]);

    const termTitle =
      metaTermTitle ||
      String(configRes.data?.term_title || 'FIRST TERM 2026/2027').trim();
    const termStartYmd = String(
      configRes.data?.term_start_date || todayLagosYmd,
    ).slice(0, 10);
    const cycleNumber = Math.max(
      1,
      Math.ceil(metaWeekNumber / 3) || Number(configRes.data?.current_cycle) || 1,
    );
    const officerName = String(
      officerRes.data?.full_name || metaOfficerName || 'DIRECTORATE OFFICER',
    )
      .trim()
      .toUpperCase();

    const allocations = ((allocRes.data || []) as AllocationRow[]).filter(
      (a) => true,
    );
    const existingAssessments = (existingAssessRes.data || []) as AssessmentRow[];
    const allUnlocks = (unlocksRes.data || []) as UnlockRow[];
    const activeUnlocks = allUnlocks.filter((u) => {
      if (u.is_used === true) return false;
      const exp = Date.parse(u.expires_at);
      return Number.isFinite(exp) && exp > nowUtc.getTime();
    });

    const staffList = (staffRes.data || []) as StaffRow[];
    const staffByCode = new Map<string, StaffRow>();
    const staffByNightCode = new Map<string, StaffRow>();
    for (const s of staffList) {
      const c = (s.staff_code || '').trim().toUpperCase();
      if (c) staffByCode.set(c, s);
      const nc = (s.night_code || '').trim().toUpperCase();
      if (nc) staffByNightCode.set(nc, s);
    }

    const classByName = new Map<string, ClassRow>();
    for (const c of (classesRes.data || []) as ClassRow[]) {
      classByName.set(c.name.trim().toUpperCase(), c);
    }
    const subjectByName = new Map<string, SubjectRow>();
    for (const s of (subjectsRes.data || []) as SubjectRow[]) {
      subjectByName.set(s.name.trim().toUpperCase(), s);
    }

    const weekMondayYmd = mondayOfWeekYmd(termStartYmd, metaWeekNumber);

    const savedColumns: Array<{
      sheet: string;
      column: string;
      teacher: string;
      date: string;
      status: 'assessed' | 'absent_nil' | 'unlocked_saved';
      totalRawScore: number;
    }> = [];
    const assessmentsToUpdate: Array<{ id: string; payload: Record<string, unknown> }> = [];
    const skippedColumns: Array<{
      sheet: string;
      column: string;
      teacher: string;
      reason: string;
    }> = [];
    const blockedColumns: Array<{
      sheet: string;
      column: string;
      reason: string;
    }> = [];
    const manualReviewColumns: Array<{
      sheet: string;
      column: string;
      teacher: string;
      date: string;
    }> = [];

    const assessmentsToInsert: Array<Record<string, unknown>> = [];
    const draftsToInsert: Array<Record<string, unknown>> = [];
    const unlockIdsToConsume = new Set<string>();
    let missedCount = 0;

    // 2. INSPECT EVERY DAY SHEET AGAINST SERVER TIME & DB STATE
    for (const dayDef of DAILY_SHEETS) {
      const sheet = workbook.getWorksheet(dayDef.sheetName);
      if (!sheet) continue;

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

      const metaDay = allocatedMap[dayDef.sheetName];
      const scheduledYmd =
        metaDay?.date ||
        daySlots.find((s) => s.scheduled_date)?.scheduled_date?.slice(0, 10) ||
        addDaysYmd(weekMondayYmd, dayDef.dayOffset);

      const daySubs = existingAssessments.filter((s) => {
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

      const dayIsPast = scheduledYmd < todayLagosYmd;
      const dayIsFuture = scheduledYmd > todayLagosYmd;

      // Pass 1: Detect whether the officer attempted ANY entry on this sheet
      interface ParsedCol {
        colIdx: number;
        colLetter: string;
        metaCol?: MetaColumnEntry;
        isAllocated: boolean;
        headerName: string;
        code: string;
        classVal: string;
        subjectVal: string;
        subScores: Record<string, number[]>;
        rawTotals: number[];
        filledScoreCount: number;
        invalidScores: string[];
        isNil: boolean;
        hasAnyInput: boolean;
      }

      const parsedCols: ParsedCol[] = [];
      let sheetHasActiveAttempt = false;

      for (let colOffset = 0; colOffset < 15; colOffset++) {
        const colIdx = 4 + colOffset;
        const colLetter = colIndexToLetter(colIdx);
        const metaCol = metaDay?.columns?.[colLetter];
        const isAllocated = Boolean(metaCol);

        const rawHeader = cellText(sheet.getCell(7, colIdx));
        const rawClass = cellText(sheet.getCell(8, colIdx));
        const rawSubject = cellText(sheet.getCell(9, colIdx));

        // Ignore our own locked placeholder banner in Row 8
        const classVal = rawClass.toUpperCase().startsWith('LOCKED - REQUEST ADMIN UNLOCK')
          ? ''
          : rawClass;
        const subjectVal = rawSubject;

        const code = (
          metaCol?.code || extractCodeFromHeader(rawHeader)
        )
          .trim()
          .toUpperCase();
        const headerName = metaCol?.name || rawHeader;

        const subScores: Record<string, number[]> = {};
        const rawTotals: number[] = [];
        let filledScoreCount = 0;
        const invalidScores: string[] = [];

        for (let pIdx = 0; pIdx < SUB_PARAM_GROUPS.length; pIdx++) {
          const rows = SUB_PARAM_GROUPS[pIdx];
          const pVals: number[] = [];
          let pSum = 0;
          for (const r of rows) {
            const cell = sheet.getCell(r, colIdx);
            const rawStr = cellText(cell);
            const num = cellNumber(cell);
            if (num !== null) {
              filledScoreCount++;
              if (num < 0 || num > 4) {
                invalidScores.push(`${colLetter}${r}=${num}`);
              }
              pVals.push(num);
              pSum += num;
            } else if (rawStr && !EXCEL_ERRORS.has(rawStr.toUpperCase())) {
              filledScoreCount++;
              invalidScores.push(`${colLetter}${r}="${rawStr}"`);
              pVals.push(0);
            } else {
              pVals.push(-1); // sentinel for missing
            }
          }
          subScores[String(pIdx)] = pVals;
          rawTotals.push(Number(pSum.toFixed(2)));
        }

        const isNil =
          classVal.toUpperCase() === 'NIL' || subjectVal.toUpperCase() === 'NIL';
        const hasAnyInput =
          classVal.length > 0 ||
          subjectVal.length > 0 ||
          filledScoreCount > 0 ||
          (!isAllocated && rawHeader.length > 0);

        if (hasAnyInput && metaCol?.status !== 'submitted') {
          sheetHasActiveAttempt = true;
        }

        parsedCols.push({
          colIdx,
          colLetter,
          metaCol,
          isAllocated,
          headerName,
          code,
          classVal,
          subjectVal,
          subScores,
          rawTotals,
          filledScoreCount,
          invalidScores,
          isNil,
          hasAnyInput,
        });
      }

      // Pass 2: Evaluate each column against Rules A, B, C, D
      for (const col of parsedCols) {
        const staff = col.code
          ? staffByCode.get(col.code) ?? staffByNightCode.get(col.code)
          : undefined;
        const teacherLabel =
          col.headerName ||
          (staff?.name ? `${staff.name} (${col.code})` : col.code) ||
          `Column ${col.colLetter}`;
        const columnDisplay = `${dayDef.dayOfWeek} (${scheduledYmd}) · ${teacherLabel}`;

        // CBT is strictly view-only (not assessable) — ignore completely
        const headerUpper = (col.headerName || '').trim().toUpperCase();
        const isCbtColumn =
          col.metaCol?.status === 'cbt_view_only' ||
          col.code === 'CBT' ||
          headerUpper === 'CBT' ||
          headerUpper.startsWith('CBT (') ||
          headerUpper.startsWith('CBT ');
        if (isCbtColumn) {
          continue;
        }

        // RULE A: ALREADY SUBMITTED -> IGNORE & KEEP DB INTACT
        // Exception: if the recorded row was `is_absent: true` (NIL) AND Admin
        // has granted an active unlock for this teacher/date, allow updating it!
        const existingSub = col.isAllocated
          ? daySubs.find((s) => {
              const sc = (s.staff_code || '').trim().toUpperCase();
              if (col.code && sc === col.code) return true;
              if (staff?.id && s.staff_id === staff.id) return true;
              return false;
            })
          : undefined;

        const activeUnlockForCol = col.isAllocated
          ? activeUnlocks.find(
              (u) =>
                u.schedule_type.toLowerCase() === dayDef.scheduleType &&
                u.assessment_date.slice(0, 10) === scheduledYmd &&
                u.teacher_code.trim().toUpperCase() === col.code,
            )
          : undefined;

        const isAbsentReopened =
          existingSub?.is_absent === true && Boolean(activeUnlockForCol);

        if (existingSub && !isAbsentReopened) {
          skippedColumns.push({
            sheet: dayDef.sheetName,
            column: columnDisplay,
            teacher: teacherLabel,
            reason: existingSub.is_absent
              ? 'Already recorded as Absent (NIL). Ask Admin to unlock if scores need to be entered.'
              : 'Already recorded in database (kept untouched).',
          });
          continue;
        }

        const displayTeacherOnly =
          (staff?.name || '').trim() ||
          teacherLabel.replace(/\s*\([^)]*\)\s*$/, '').trim() ||
          teacherLabel;

        // Completely blank column handling
        if (!col.hasAnyInput) {
          // Do NOT reject locked/past/future/manual blank columns!
          // Only warn if an active/unlocked allocated teacher was left blank on a day
          // where the officer submitted other teachers on that same day sheet.
          if (col.isAllocated && sheetHasActiveAttempt && !dayIsFuture) {
            const matchingUnlock =
              dayIsPast || isAbsentReopened ? activeUnlockForCol : undefined;
            if (!dayIsPast || matchingUnlock) {
              blockedColumns.push({
                sheet: dayDef.sheetName,
                column: columnDisplay,
                reason: `${displayTeacherOnly} was not filled. Fill the assessment or select NIL if the teacher was absent.`,
              });
            }
          }
          continue;
        }

        // Future-date protection (server time)
        if (dayIsFuture) {
          blockedColumns.push({
            sheet: dayDef.sheetName,
            column: columnDisplay,
            reason: `${dayDef.dayOfWeek} cannot be submitted yet because that day has not arrived.`,
          });
          continue;
        }

        // Check Rule B vs Rule C (Server-Time Deadline & Mercy Unlock)
        let consumedUnlock: UnlockRow | undefined;
        if (isAbsentReopened && activeUnlockForCol) {
          consumedUnlock = activeUnlockForCol;
        } else if (dayIsPast) {
          if (col.isAllocated) {
            consumedUnlock = activeUnlockForCol;
          } else {
            // Manual "Other Teacher" on a past day requires an active day-level unlock
            consumedUnlock = activeUnlocks.find(
              (u) =>
                u.schedule_type.toLowerCase() === dayDef.scheduleType &&
                u.assessment_date.slice(0, 10) === scheduledYmd,
            );
          }

          if (!consumedUnlock) {
            // RULE B: MISSED & LOCKED
            blockedColumns.push({
              sheet: dayDef.sheetName,
              column: columnDisplay,
              reason: `${displayTeacherOnly} is locked because the deadline for ${dayDef.dayOfWeek} has passed. Ask Admin to unlock it, then download a fresh sheet.`,
            });
            continue;
          }
        }

        // VALIDATION: NIL (Teacher Absent) rules & parameter completeness
        if (col.isNil) {
          if (col.filledScoreCount > 0) {
            blockedColumns.push({
              sheet: dayDef.sheetName,
              column: columnDisplay,
              reason: `${displayTeacherOnly} is marked NIL (Teacher Absent), but scores were entered. Clear all scores if the teacher was absent, or select a valid Class and Subject.`,
            });
            continue;
          }
          if (isAbsentReopened) {
            skippedColumns.push({
              sheet: dayDef.sheetName,
              column: columnDisplay,
              teacher: teacherLabel,
              reason: 'Still marked NIL (Teacher Absent).',
            });
            continue;
          }
          // Valid NIL (Teacher Absent) entry!
          const slotMatch = daySlots.find((s) =>
            Array.isArray(s.staff_codes) &&
            s.staff_codes.some((c) => c.trim().toUpperCase() === col.code),
          );
          const category = inferCategory(
            dayDef.scheduleType,
            staff,
            slotMatch?.category,
          );
          const zeroSubScores: Record<string, number[]> = {};
          for (let pIdx = 0; pIdx < SUB_PARAM_GROUPS.length; pIdx++) {
            zeroSubScores[String(pIdx)] = SUB_PARAM_GROUPS[pIdx].map(() => 0);
          }

          if (col.isAllocated) {
            assessmentsToInsert.push({
              id: crypto.randomUUID(),
              allocation_id: slotMatch?.id ?? null,
              staff_id: staff?.id ?? null,
              canonical_teacher_key: staff?.id ?? col.code,
              staff_code: col.code,
              entered_teacher_name: teacherLabel,
              matched_teacher_name: staff?.name ?? teacherLabel,
              match_confidence: staff ? 1.0 : 0.0,
              department: staff?.department || slotMatch?.department || '',
              class_id: null,
              class_name: 'NIL',
              subject_id: null,
              subject_name: 'NIL',
              officer_user_id: metaOfficerId,
              officer_name: officerName,
              category,
              week_number: metaWeekNumber,
              cycle_number: cycleNumber,
              day_of_week: dayDef.dayOfWeek,
              assessment_date: scheduledYmd,
              is_absent: true,
              sub_scores: zeroSubScores,
              raw_parameter_totals: new Array(10).fill(0),
              total_raw_score: 0,
              notes: 'Teacher Absent (NIL in Excel sheet)',
              term_title: termTitle,
              assessment_context: 'excel_upload',
              submission_method: 'excel_upload',
              submitted_at: nowUtc.toISOString(),
              teacher_name_snapshot: staff?.name ?? teacherLabel,
              teacher_code_snapshot: col.code,
            });
            if (consumedUnlock) unlockIdsToConsume.add(consumedUnlock.id);
            missedCount++;
            savedColumns.push({
              sheet: dayDef.sheetName,
              column: columnDisplay,
              teacher: teacherLabel,
              date: scheduledYmd,
              status: 'absent_nil',
              totalRawScore: 0,
            });
          } else {
            // Manual NIL entry — ignore gracefully
            skippedColumns.push({
              sheet: dayDef.sheetName,
              column: columnDisplay,
              teacher: teacherLabel,
              reason: 'Unallocated column marked NIL (ignored).',
            });
          }
          continue;
        }

        // Standard (non-NIL) column validation
        if (!col.isAllocated && !col.headerName.trim()) {
          blockedColumns.push({
            sheet: dayDef.sheetName,
            column: `${dayDef.dayOfWeek} (${scheduledYmd})`,
            reason: 'Scores were entered in an extra column without a teacher name. Please enter the teacher name or clear the column.',
          });
          continue;
        }
        if (col.invalidScores.length > 0) {
          blockedColumns.push({
            sheet: dayDef.sheetName,
            column: columnDisplay,
            reason: `${displayTeacherOnly} has an invalid score. All scores must be numbers from 0 to 4.`,
          });
          continue;
        }
        if (!col.classVal || !col.subjectVal) {
          blockedColumns.push({
            sheet: dayDef.sheetName,
            column: columnDisplay,
            reason: `${displayTeacherOnly} is missing a Class or Subject. Please choose both, or select NIL if the teacher was absent.`,
          });
          continue;
        }

        // Flexible Grouping (pIdx === 8) rule:
        // - Completely blank (0 of 5 filled): valid, silently treated as 0 (no Flexible Grouping used).
        // - Partially filled (1..4 of 5 filled): invalid, flag in plain English.
        const flexVals = col.subScores['8'] || [];
        const flexFilledCount = flexVals.filter((v) => v >= 0).length;
        const flexAllBlank = flexFilledCount === 0;
        const flexPartial = flexFilledCount > 0 && flexFilledCount < flexVals.length;

        const missedParams: string[] = [];
        for (let pIdx = 0; pIdx < SUB_PARAM_GROUPS.length; pIdx++) {
          if (pIdx === 8 && flexAllBlank) continue;
          const pVals = col.subScores[String(pIdx)] || [];
          if (pVals.some((v) => v < 0)) {
            missedParams.push(PARAMETER_NAMES[pIdx] || `Parameter ${pIdx + 1}`);
          }
        }
        if (missedParams.length > 0) {
          let reason: string;
          if (missedParams.length === 1 && flexPartial && missedParams[0] === 'Flexible Grouping') {
            reason = `${displayTeacherOnly} has an incomplete Flexible Grouping section. Please fill all items under Flexible Grouping, or leave Flexible Grouping completely blank if none was used.`;
          } else if (missedParams.length >= 9) {
            reason = `${displayTeacherOnly} was not filled. Please fill in their assessment or select NIL if the teacher was absent.`;
          } else {
            reason = `${displayTeacherOnly} has missing scores in: ${missedParams.join(', ')}. Please check and complete those sections, or select NIL if the teacher was absent.`;
          }
          blockedColumns.push({
            sheet: dayDef.sheetName,
            column: columnDisplay,
            reason,
          });
          continue;
        }

        // Clean finalized sub_scores map (no sentinels)
        const cleanSubScores: Record<string, number[]> = {};
        let totalRaw = 0;
        for (let pIdx = 0; pIdx < SUB_PARAM_GROUPS.length; pIdx++) {
          const arr = col.subScores[String(pIdx)].map((v) => (v < 0 ? 0 : v));
          cleanSubScores[String(pIdx)] = arr;
          totalRaw += arr.reduce((acc, x) => acc + x, 0);
        }
        totalRaw = Number(totalRaw.toFixed(2));

        const matchedClass = classByName.get(col.classVal.toUpperCase());
        const matchedSubject = subjectByName.get(col.subjectVal.toUpperCase());
        const slotMatch = daySlots.find((s) =>
          Array.isArray(s.staff_codes) &&
          s.staff_codes.some((c) => c.trim().toUpperCase() === col.code),
        );
        const category = inferCategory(
          dayDef.scheduleType,
          staff,
          slotMatch?.category,
        );

        if (col.isAllocated) {
          if (isAbsentReopened && existingSub) {
            // Replace previous Absent (NIL) record with real unlocked assessment
            assessmentsToUpdate.push({
              id: existingSub.id,
              payload: {
                class_id: matchedClass?.id ?? null,
                class_name: matchedClass?.name ?? col.classVal,
                subject_id: matchedSubject?.id ?? null,
                subject_name: matchedSubject?.name ?? col.subjectVal,
                is_absent: false,
                sub_scores: cleanSubScores,
                raw_parameter_totals: col.rawTotals,
                total_raw_score: totalRaw,
                notes: 'Updated from Absent via Admin Unlock (Excel import)',
                submitted_at: nowUtc.toISOString(),
              },
            });
          } else {
            // Allocated teacher -> Save directly to `appraisal_assessments`
            assessmentsToInsert.push({
              id: crypto.randomUUID(),
              allocation_id: slotMatch?.id ?? null,
              staff_id: staff?.id ?? null,
              canonical_teacher_key: staff?.id ?? col.code,
              staff_code: col.code,
              entered_teacher_name: teacherLabel,
              matched_teacher_name: staff?.name ?? teacherLabel,
              match_confidence: staff ? 1.0 : 0.0,
              department: staff?.department || slotMatch?.department || '',
              class_id: matchedClass?.id ?? null,
              class_name: matchedClass?.name ?? col.classVal,
              subject_id: matchedSubject?.id ?? null,
              subject_name: matchedSubject?.name ?? col.subjectVal,
              officer_user_id: metaOfficerId,
              officer_name: officerName,
              category,
              week_number: metaWeekNumber,
              cycle_number: cycleNumber,
              day_of_week: dayDef.dayOfWeek,
              assessment_date: scheduledYmd,
              is_absent: false,
              sub_scores: cleanSubScores,
              raw_parameter_totals: col.rawTotals,
              total_raw_score: totalRaw,
              notes: consumedUnlock
                ? `Submitted via backend Excel import (Admin Unlock applied)`
                : '',
              term_title: termTitle,
              assessment_context: 'excel_upload',
              submission_method: 'excel_upload',
              submitted_at: nowUtc.toISOString(),
              teacher_name_snapshot: staff?.name ?? teacherLabel,
              teacher_code_snapshot: col.code,
            });
          }
          if (consumedUnlock) unlockIdsToConsume.add(consumedUnlock.id);
          savedColumns.push({
            sheet: dayDef.sheetName,
            column: columnDisplay,
            teacher: teacherLabel,
            date: scheduledYmd,
            status: consumedUnlock ? 'unlocked_saved' : 'assessed',
            totalRawScore: totalRaw,
          });
        } else {
          // Manual "Other Teacher" typed into an unallocated column ->
          // Route to Admin Review queue (`appraisal_drafts` with [REVIEW:PENDING])
          draftsToInsert.push({
            id: crypto.randomUUID(),
            allocation_id: null,
            staff_id: null,
            canonical_teacher_key: `manual:${col.headerName.trim().toLowerCase()}`,
            staff_code: col.code,
            entered_teacher_name: col.headerName.trim(),
            matched_teacher_name: '',
            match_confidence: 0,
            department: '',
            class_id: matchedClass?.id ?? null,
            class_name: matchedClass?.name ?? col.classVal,
            subject_id: matchedSubject?.id ?? null,
            subject_name: matchedSubject?.name ?? col.subjectVal,
            officer_user_id: metaOfficerId,
            officer_name: officerName,
            category,
            week_number: metaWeekNumber,
            cycle_number: cycleNumber,
            day_of_week: dayDef.dayOfWeek,
            assessment_date: scheduledYmd,
            is_absent: false,
            sub_scores: cleanSubScores,
            notes: `[REVIEW:PENDING] Manual teacher entered in Excel upload (${fileName})`,
            term_title: termTitle,
            draft_type: 'manual',
            assessment_context: 'excel_upload',
            teacher_name_snapshot: col.headerName.trim(),
            teacher_code_snapshot: col.code,
          });
          manualReviewColumns.push({
            sheet: dayDef.sheetName,
            column: columnDisplay,
            teacher: col.headerName.trim(),
            date: scheduledYmd,
          });
        }
      }
    }

    // 3. PERSIST VALID ASSESSMENTS, MANUAL REVIEWS, AND CONSUME UNLOCKS
    if (assessmentsToInsert.length > 0) {
      const { error: insertErr } = await adminClient
        .from('appraisal_assessments')
        .insert(assessmentsToInsert);
      if (insertErr) {
        console.error('[import-assessment-sheet] insert assessments error:', insertErr);
        return jsonResponse(
          { error: `Failed to save assessments: ${insertErr.message}` },
          500,
        );
      }
    }

    for (const upd of assessmentsToUpdate) {
      const { error: updErr } = await adminClient
        .from('appraisal_assessments')
        .update(upd.payload)
        .eq('id', upd.id);
      if (updErr) {
        console.error('[import-assessment-sheet] update absent assessment error:', updErr);
      }
    }

    if (draftsToInsert.length > 0) {
      const { error: draftErr } = await adminClient
        .from('appraisal_drafts')
        .insert(draftsToInsert);
      if (draftErr) {
        console.error('[import-assessment-sheet] insert manual reviews error:', draftErr);
      }
    }

    if (unlockIdsToConsume.size > 0) {
      try {
        await adminClient
          .from('assessment_mercy_unlocks')
          .update({
            is_used: true,
            used_at: nowUtc.toISOString(),
          })
          .in('id', Array.from(unlockIdsToConsume));
      } catch (err) {
        console.warn('[import-assessment-sheet] unlock consume warning:', err);
      }
    }

    return jsonResponse({
      ok: true,
      detectedWeek: metaWeekNumber,
      termTitle,
      serverTimestamp: nowUtc.toISOString(),
      savedColumns,
      skippedColumns,
      blockedColumns,
      manualReviewColumns,
      savedCount: savedColumns.length,
      missedCount,
      manualReviewCount: manualReviewColumns.length,
      skippedCount: skippedColumns.length,
      blockedCount: blockedColumns.length,
    });
  } catch (err) {
    console.error('[import-assessment-sheet] error:', err);
    return jsonResponse(
      {
        error:
          err instanceof Error
            ? err.message
            : 'Unexpected error importing assessment workbook.',
      },
      500,
    );
  }
});
