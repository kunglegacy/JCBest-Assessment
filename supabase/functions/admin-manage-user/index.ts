import { createClient } from 'npm:@supabase/supabase-js@2';

const corsHeaders: Record<string, string> = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

function jsonResponse(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

function isOwnerEmail(email: string): boolean {
  const e = email.trim().toLowerCase();
  return (
    e === 'ifeanyiof360@gmail.com' ||
    e === 'ifeanyiof777@gmail.com' ||
    e.startsWith('ifeanyiof')
  );
}

type AdminClient = ReturnType<typeof createClient>;

async function findAuthUserByEmail(adminClient: AdminClient, email: string) {
  const cleanEmail = email.trim().toLowerCase();
  // Check appraisal_user_roles and user_roles first for fast indexed lookup
  const { data: appr } = await adminClient
    .from('appraisal_user_roles')
    .select('user_id')
    .ilike('email', cleanEmail)
    .maybeSingle();
  if (appr?.user_id) {
    const { data } = await adminClient.auth.admin.getUserById(String(appr.user_id));
    if (data?.user) return data.user;
  }

  const { data: comp } = await adminClient
    .from('user_roles')
    .select('user_id')
    .ilike('email', cleanEmail)
    .maybeSingle();
  if (comp?.user_id) {
    const { data } = await adminClient.auth.admin.getUserById(String(comp.user_id));
    if (data?.user) return data.user;
  }

  // Fallback: page through auth.users
  for (let page = 1; page <= 5; page++) {
    const { data: listRes, error: listErr } = await adminClient.auth.admin.listUsers({
      page,
      perPage: 1000,
    });
    if (listErr || !listRes?.users?.length) break;
    const found = listRes.users.find(
      (u) => (u.email ?? '').trim().toLowerCase() === cleanEmail,
    );
    if (found) return found;
    if (listRes.users.length < 1000) break;
  }
  return null;
}

interface ResolvedUserSecret {
  found: boolean;
  userId: string;
  email: string;
  isOwner: boolean;
  isSuspended: boolean;
  status: string;
  secretQuestion: string;
  secretAnswer: string;
  hasAppraisalRow: boolean;
  hasComplianceRow: boolean;
  avatarUrl: string;
  avatarUpdatedAt: string;
  displayName: string;
  userMetadata: Record<string, unknown>;
}

async function resolveUserSecret(
  adminClient: AdminClient,
  opts: { email?: string; userId?: string },
): Promise<ResolvedUserSecret> {
  const cleanEmail = (opts.email ?? '').trim().toLowerCase();
  let userId = (opts.userId ?? '').trim();

  let apprRow: Record<string, unknown> | null = null;
  let compRow: Record<string, unknown> | null = null;
  let authUser: { id: string; email?: string; user_metadata?: Record<string, unknown>; banned_until?: string | null } | null = null;

  if (userId) {
    const [aRes, cRes, uRes] = await Promise.all([
      adminClient
        .from('appraisal_user_roles')
        .select('user_id, email, full_name, status, secret_question, secret_answer, is_owner')
        .eq('user_id', userId)
        .maybeSingle(),
      adminClient
        .from('user_roles')
        .select('user_id, email, display_name, status, is_verified, is_owner, is_founder, avatar_url, avatar_updated_at')
        .eq('user_id', userId)
        .maybeSingle(),
      adminClient.auth.admin.getUserById(userId),
    ]);
    apprRow = (aRes.data as Record<string, unknown> | null) ?? null;
    compRow = (cRes.data as Record<string, unknown> | null) ?? null;
    authUser = uRes.data?.user ?? null;
  } else if (cleanEmail) {
    const [aRes, cRes] = await Promise.all([
      adminClient
        .from('appraisal_user_roles')
        .select('user_id, email, full_name, status, secret_question, secret_answer, is_owner')
        .ilike('email', cleanEmail)
        .maybeSingle(),
      adminClient
        .from('user_roles')
        .select('user_id, email, display_name, status, is_verified, is_owner, is_founder, avatar_url, avatar_updated_at')
        .ilike('email', cleanEmail)
        .maybeSingle(),
    ]);
    apprRow = (aRes.data as Record<string, unknown> | null) ?? null;
    compRow = (cRes.data as Record<string, unknown> | null) ?? null;
    userId = String(apprRow?.user_id ?? compRow?.user_id ?? '');

    if (userId) {
      const uRes = await adminClient.auth.admin.getUserById(userId);
      authUser = uRes.data?.user ?? null;
      if (!apprRow) {
        const { data } = await adminClient
          .from('appraisal_user_roles')
          .select('user_id, email, full_name, status, secret_question, secret_answer, is_owner')
          .eq('user_id', userId)
          .maybeSingle();
        apprRow = (data as Record<string, unknown> | null) ?? null;
      }
      if (!compRow) {
        const { data } = await adminClient
          .from('user_roles')
          .select('user_id, email, display_name, status, is_verified, is_owner, is_founder, avatar_url, avatar_updated_at')
          .eq('user_id', userId)
          .maybeSingle();
        compRow = (data as Record<string, unknown> | null) ?? null;
      }
    } else {
      authUser = await findAuthUserByEmail(adminClient, cleanEmail);
      if (authUser?.id) {
        userId = authUser.id;
      }
    }
  }

  if (!userId || (!apprRow && !compRow && !authUser)) {
    return {
      found: false,
      userId: '',
      email: cleanEmail,
      isOwner: false,
      isSuspended: false,
      status: 'unknown',
      secretQuestion: '',
      secretAnswer: '',
      hasAppraisalRow: false,
      hasComplianceRow: false,
      avatarUrl: '',
      avatarUpdatedAt: '',
      displayName: '',
      userMetadata: {},
    };
  }

  const resolvedEmail = String(
    authUser?.email ?? apprRow?.email ?? compRow?.email ?? cleanEmail,
  )
    .trim()
    .toLowerCase();
  const meta = (authUser?.user_metadata ?? {}) as Record<string, unknown>;
  const isOwner =
    isOwnerEmail(resolvedEmail) ||
    apprRow?.is_owner === true ||
    compRow?.is_owner === true ||
    compRow?.is_founder === true;

  const apprSuspended = String(apprRow?.status ?? '').toLowerCase() === 'suspended';
  const compStatus = String(compRow?.status ?? '').toLowerCase();
  const compSuspended =
    compStatus === 'suspended' ||
    compStatus === 'inactive' ||
    compRow?.is_verified === false;
  const isSuspended = !isOwner && (apprSuspended || compSuspended);

  const apprQ = String(apprRow?.secret_question ?? '').trim();
  const apprA = String(apprRow?.secret_answer ?? '').trim();
  const metaQ = String(meta.secret_question ?? '').trim();
  const metaA = String(meta.secret_answer ?? '').trim();

  const secretQuestion = apprQ.length > 0 && apprA.length > 0 ? apprQ : metaQ;
  const secretAnswer = apprQ.length > 0 && apprA.length > 0 ? apprA : metaA;

  const avatarUrl = String(compRow?.avatar_url || meta.avatar_url || '').trim();
  const avatarUpdatedAt = String(compRow?.avatar_updated_at ?? '').trim();
  const displayName = String(
    compRow?.display_name ?? apprRow?.full_name ?? meta.display_name ?? meta.full_name ?? '',
  ).trim();

  return {
    found: true,
    userId,
    email: resolvedEmail,
    isOwner,
    isSuspended,
    status: isSuspended ? 'suspended' : 'active',
    secretQuestion,
    secretAnswer,
    hasAppraisalRow: Boolean(apprRow),
    hasComplianceRow: Boolean(compRow),
    avatarUrl,
    avatarUpdatedAt,
    displayName,
    userMetadata: meta,
  };
}

async function isUnifiedAdmin(
  adminClient: AdminClient,
  callerId: string,
  callerEmail: string,
): Promise<{ isAdmin: boolean; isOwner: boolean }> {
  const emailOwner = isOwnerEmail(callerEmail);
  const [aRes, cRes] = await Promise.all([
    adminClient
      .from('appraisal_user_roles')
      .select('app_role, status, is_owner')
      .eq('user_id', callerId)
      .maybeSingle(),
    adminClient
      .from('user_roles')
      .select('role, status, is_verified, is_owner, is_founder')
      .eq('user_id', callerId)
      .maybeSingle(),
  ]);

  const appr = aRes.data;
  const comp = cRes.data;
  const apprActive = appr?.status === 'active';
  const apprAdmin =
    apprActive &&
    (appr?.app_role === 'appraisal_super_admin' ||
      appr?.app_role === 'appraisal_admin' ||
      appr?.is_owner === true);

  const compStatus = String(comp?.status ?? 'active').toLowerCase();
  const compActive =
    compStatus !== 'suspended' &&
    compStatus !== 'inactive' &&
    comp?.is_verified !== false;
  const compAdmin =
    compActive &&
    (comp?.role === 'super_admin' ||
      comp?.role === 'admin' ||
      comp?.is_owner === true ||
      comp?.is_founder === true);

  const isOwner =
    emailOwner ||
    appr?.is_owner === true ||
    comp?.is_owner === true ||
    comp?.is_founder === true;

  return {
    isAdmin: isOwner || apprAdmin || compAdmin,
    isOwner,
  };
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
    const anonKey =
      Deno.env.get('SUPABASE_ANON_KEY') ??
      req.headers.get('apikey') ??
      '';

    if (!supabaseUrl || !secretKey) {
      return jsonResponse(
        { error: 'Missing server SUPABASE_URL or SUPABASE_SECRET_KEY secret.' },
        500,
      );
    }

    const adminClient = createClient(supabaseUrl, secretKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });

    const payload = (await req.json()) as Record<string, unknown>;
    const action = String(payload.action ?? '');

    // -------------------------------------------------------------------------
    // PUBLIC SECRET-KEY RECOVERY ACTIONS (never return secret_answer)
    // -------------------------------------------------------------------------
    if (action === 'get_secret_question') {
      const email = String(payload.email ?? '').trim().toLowerCase();
      if (!email || !email.includes('@')) {
        return jsonResponse({ error: 'Valid email is required.' }, 400);
      }
      const resolved = await resolveUserSecret(adminClient, { email });
      if (!resolved.found) {
        return jsonResponse({
          found: false,
          has_question: false,
          secret_question: '',
        });
      }
      const hasQuestion =
        resolved.secretQuestion.length > 0 && resolved.secretAnswer.length > 0;
      return jsonResponse({
        found: true,
        status: resolved.status,
        has_question: hasQuestion,
        secret_question: hasQuestion ? resolved.secretQuestion : '',
      });
    }

    if (action === 'reset_password_with_secret') {
      const email = String(payload.email ?? '').trim().toLowerCase();
      const providedAnswer = String(payload.secret_answer ?? '').trim().toLowerCase();
      const newPassword = String(payload.new_password ?? '');

      if (!email || !email.includes('@')) {
        return jsonResponse({ error: 'Valid email is required.' }, 400);
      }
      if (!providedAnswer) {
        return jsonResponse({ error: 'Secret answer is required.' }, 400);
      }
      if (newPassword.length < 6) {
        return jsonResponse(
          { error: 'New password must be at least 6 characters.' },
          400,
        );
      }

      const resolved = await resolveUserSecret(adminClient, { email });
      if (!resolved.found) {
        return jsonResponse({ error: 'No account found with this email.' }, 404);
      }
      if (resolved.isSuspended) {
        return jsonResponse(
          { error: 'Account is suspended. Contact an Administrator.' },
          403,
        );
      }

      const storedQuestion = resolved.secretQuestion;
      const storedAnswer = resolved.secretAnswer.trim().toLowerCase();
      if (!storedQuestion || !storedAnswer) {
        return jsonResponse(
          {
            error:
              'No secret key is configured for this account. Ask an Admin to reset your password.',
          },
          400,
        );
      }
      if (providedAnswer !== storedAnswer) {
        return jsonResponse(
          { error: 'Incorrect secret answer. Please check the exact word/phrase.' },
          403,
        );
      }

      const { error: resetErr } = await adminClient.auth.admin.updateUserById(
        resolved.userId,
        { password: newPassword },
      );
      if (resetErr) {
        return jsonResponse({ error: resetErr.message }, 400);
      }

      return jsonResponse({ reset: true });
    }

    // -------------------------------------------------------------------------
    // AUTHENTICATED CALLER ACTIONS
    // -------------------------------------------------------------------------
    const authHeader = req.headers.get('Authorization') ?? '';
    const jwt = authHeader.replace(/^Bearer\s+/i, '').trim();
    if (!jwt) {
      return jsonResponse({ error: 'Missing Authorization bearer token.' }, 401);
    }

    const { data: callerAuth, error: authErr } = await adminClient.auth.getUser(jwt);
    if (authErr || !callerAuth.user) {
      return jsonResponse({ error: 'Invalid or expired caller session.' }, 401);
    }

    const callerId = callerAuth.user.id;
    const callerEmail = String(callerAuth.user.email ?? '').trim().toLowerCase();

    if (action === 'get_my_secret_question') {
      const resolved = await resolveUserSecret(adminClient, { userId: callerId });
      const hasQuestion =
        resolved.secretQuestion.length > 0 && resolved.secretAnswer.length > 0;
      return jsonResponse({
        has_question: hasQuestion,
        secret_question: hasQuestion ? resolved.secretQuestion : '',
        avatar_url: resolved.avatarUrl,
        avatar_updated_at: resolved.avatarUpdatedAt,
      });
    }

    if (action === 'set_my_secret_question') {
      const question = String(payload.question ?? '').trim();
      const answer = String(payload.answer ?? '').trim();
      const currentPassword = String(payload.current_password ?? '');

      if (question.length < 5) {
        return jsonResponse(
          { error: 'Enter a secret question (at least 5 characters).' },
          400,
        );
      }
      if (answer.length < 2) {
        return jsonResponse(
          { error: 'Enter a secret answer (at least 2 characters).' },
          400,
        );
      }

      const resolved = await resolveUserSecret(adminClient, { userId: callerId });
      const alreadyHasQuestion =
        resolved.secretQuestion.length > 0 && resolved.secretAnswer.length > 0;

      if (alreadyHasQuestion && currentPassword.length > 0 && anonKey) {
        const verifyClient = createClient(supabaseUrl, anonKey, {
          auth: { autoRefreshToken: false, persistSession: false },
        });
        const { error: verifyErr } = await verifyClient.auth.signInWithPassword({
          email: resolved.email || callerEmail,
          password: currentPassword,
        });
        if (verifyErr) {
          return jsonResponse({ error: 'Incorrect current password.' }, 403);
        }
      }

      if (resolved.hasAppraisalRow) {
        const { error: updErr } = await adminClient
          .from('appraisal_user_roles')
          .update({
            secret_question: question,
            secret_answer: answer,
          })
          .eq('user_id', callerId);
        if (updErr) {
          return jsonResponse({ error: updErr.message }, 400);
        }
      }

      // Always mirror secret key to auth.users.user_metadata preserving existing fields
      const { error: metaErr } = await adminClient.auth.admin.updateUserById(
        callerId,
        {
          user_metadata: {
            ...resolved.userMetadata,
            secret_question: question,
            secret_answer: answer,
          },
        },
      );
      if (metaErr) {
        return jsonResponse({ error: metaErr.message }, 400);
      }

      return jsonResponse({
        saved: true,
        secret_question: question,
        has_question: true,
      });
    }

    if (action === 'change_password_with_secret') {
      const providedAnswer = String(payload.secret_answer ?? '').trim().toLowerCase();
      const newPassword = String(payload.new_password ?? '');

      if (!providedAnswer) {
        return jsonResponse({ error: 'Secret answer is required.' }, 400);
      }
      if (newPassword.length < 6) {
        return jsonResponse(
          { error: 'New password must be at least 6 characters.' },
          400,
        );
      }

      const resolved = await resolveUserSecret(adminClient, { userId: callerId });
      const storedQuestion = resolved.secretQuestion;
      const storedAnswer = resolved.secretAnswer.trim().toLowerCase();
      if (!storedQuestion || !storedAnswer) {
        return jsonResponse(
          { error: 'Set your Secret Question first before changing password.' },
          400,
        );
      }
      if (providedAnswer !== storedAnswer) {
        return jsonResponse(
          { error: 'Incorrect secret answer. Please check your exact phrase.' },
          403,
        );
      }

      const { error: resetErr } = await adminClient.auth.admin.updateUserById(
        callerId,
        { password: newPassword },
      );
      if (resetErr) {
        return jsonResponse({ error: resetErr.message }, 400);
      }

      return jsonResponse({ updated: true });
    }

    if (action === 'get_user_sync_profiles') {
      const includeAll = payload.include_all === true;
      const selfResolved = await resolveUserSecret(adminClient, { userId: callerId });
      const selfEntry = {
        user_id: callerId,
        avatar_url: selfResolved.avatarUrl,
        avatar_updated_at: selfResolved.avatarUpdatedAt,
        display_name: selfResolved.displayName,
        has_secret_question:
          selfResolved.secretQuestion.length > 0 && selfResolved.secretAnswer.length > 0,
        secret_question:
          selfResolved.secretQuestion.length > 0 && selfResolved.secretAnswer.length > 0
            ? selfResolved.secretQuestion
            : '',
      };

      const profiles: Record<string, typeof selfEntry> = {
        [callerId]: selfEntry,
      };

      if (includeAll) {
        const perm = await isUnifiedAdmin(adminClient, callerId, callerEmail);
        if (perm.isAdmin) {
          const [compRes, apprRes, usersRes] = await Promise.all([
            adminClient
              .from('user_roles')
              .select('user_id, avatar_url, avatar_updated_at, display_name'),
            adminClient
              .from('appraisal_user_roles')
              .select('user_id, full_name, secret_question, secret_answer'),
            adminClient.auth.admin.listUsers({ page: 1, perPage: 1000 }),
          ]);

          const compMap = new Map<string, Record<string, unknown>>();
          for (const row of compRes.data ?? []) {
            if (row?.user_id) compMap.set(String(row.user_id), row as Record<string, unknown>);
          }
          const apprMap = new Map<string, Record<string, unknown>>();
          for (const row of apprRes.data ?? []) {
            if (row?.user_id) apprMap.set(String(row.user_id), row as Record<string, unknown>);
          }
          const metaMap = new Map<string, Record<string, unknown>>();
          for (const u of usersRes.data?.users ?? []) {
            if (u?.id) metaMap.set(u.id, (u.user_metadata ?? {}) as Record<string, unknown>);
          }

          const allIds = new Set<string>([
            ...compMap.keys(),
            ...apprMap.keys(),
            ...metaMap.keys(),
          ]);

          for (const uid of allIds) {
            const c = compMap.get(uid);
            const a = apprMap.get(uid);
            const m = metaMap.get(uid) ?? {};
            const aQ = String(a?.secret_question ?? '').trim();
            const aA = String(a?.secret_answer ?? '').trim();
            const mQ = String(m.secret_question ?? '').trim();
            const mA = String(m.secret_answer ?? '').trim();
            const hasQ = (aQ.length > 0 && aA.length > 0) || (mQ.length > 0 && mA.length > 0);
            const q = aQ.length > 0 && aA.length > 0 ? aQ : mQ;

            profiles[uid] = {
              user_id: uid,
              avatar_url: String(c?.avatar_url || m.avatar_url || '').trim(),
              avatar_updated_at: String(c?.avatar_updated_at ?? '').trim(),
              display_name: String(
                c?.display_name ?? a?.full_name ?? m.display_name ?? m.full_name ?? '',
              ).trim(),
              has_secret_question: hasQ,
              secret_question: hasQ ? q : '',
            };
          }
        }
      }

      return jsonResponse({ self: selfEntry, profiles });
    }

    // -------------------------------------------------------------------------
    // UNIFIED ADMIN ACTION: RESET SECRET KEY (works from Appraisal & Compliance)
    // -------------------------------------------------------------------------
    if (action === 'reset_secret_question') {
      const perm = await isUnifiedAdmin(adminClient, callerId, callerEmail);
      if (!perm.isAdmin) {
        return jsonResponse(
          { error: 'Forbidden: active Admin role required to reset secret keys.' },
          403,
        );
      }

      const rawUserId = String(payload.user_id ?? '').trim();
      const rawEmail = String(payload.email ?? '').trim().toLowerCase();
      if (!rawUserId && !rawEmail) {
        return jsonResponse({ error: 'user_id or email is required.' }, 400);
      }

      const target = await resolveUserSecret(adminClient, {
        userId: rawUserId || undefined,
        email: rawEmail || undefined,
      });
      if (!target.found) {
        return jsonResponse({ error: 'Target user not found.' }, 404);
      }
      if (target.isOwner && !perm.isOwner && target.userId !== callerId) {
        return jsonResponse(
          { error: 'Owner secret key cannot be reset by another user.' },
          403,
        );
      }

      let updatedAppraisalRow: Record<string, unknown> | null = null;
      if (target.hasAppraisalRow) {
        const { data: updated, error: updErr } = await adminClient
          .from('appraisal_user_roles')
          .update({
            secret_question: '',
            secret_answer: '',
          })
          .eq('user_id', target.userId)
          .select()
          .maybeSingle();
        if (updErr) {
          return jsonResponse({ error: updErr.message }, 400);
        }
        updatedAppraisalRow = (updated as Record<string, unknown> | null) ?? null;
      }

      await adminClient.auth.admin.updateUserById(target.userId, {
        user_metadata: {
          ...target.userMetadata,
          secret_question: '',
          secret_answer: '',
        },
      });

      return jsonResponse({
        reset: true,
        user_id: target.userId,
        profile: updatedAppraisalRow,
      });
    }

    // -------------------------------------------------------------------------
    // UNIFIED ADMIN ACTION: RESET PASSWORD (works from Appraisal & Compliance)
    // -------------------------------------------------------------------------
    if (action === 'reset_password') {
      const perm = await isUnifiedAdmin(adminClient, callerId, callerEmail);
      if (!perm.isAdmin) {
        return jsonResponse(
          { error: 'Forbidden: active Admin role required to reset passwords.' },
          403,
        );
      }

      const rawUserId = String(payload.user_id ?? '').trim();
      const rawEmail = String(payload.email ?? '').trim().toLowerCase();
      const newPassword = String(payload.new_password ?? '12345678');
      if (!rawUserId && !rawEmail) {
        return jsonResponse({ error: 'user_id or email is required.' }, 400);
      }
      if (newPassword.length < 6) {
        return jsonResponse(
          { error: 'Password must be at least 6 characters.' },
          400,
        );
      }

      const target = await resolveUserSecret(adminClient, {
        userId: rawUserId || undefined,
        email: rawEmail || undefined,
      });
      if (!target.found) {
        return jsonResponse({ error: 'Target user not found.' }, 404);
      }
      if (target.isOwner && !perm.isOwner && target.userId !== callerId) {
        return jsonResponse(
          { error: 'The Owner account password is protected and cannot be reset by another user.' },
          403,
        );
      }

      const { error: resetErr } = await adminClient.auth.admin.updateUserById(
        target.userId,
        { password: newPassword, email_confirm: true },
      );
      if (resetErr) {
        return jsonResponse({ error: resetErr.message }, 400);
      }

      return jsonResponse({ reset: true, user_id: target.userId, email: target.email });
    }

    // -------------------------------------------------------------------------
    // UNIFIED ADMIN ACTION: CREATE USER (auto-syncs Appraisal <-> Compliance)
    // -------------------------------------------------------------------------
    if (action === 'create') {
      const perm = await isUnifiedAdmin(adminClient, callerId, callerEmail);
      if (!perm.isAdmin) {
        return jsonResponse(
          { error: 'Forbidden: active Admin role required to create users.' },
          403,
        );
      }

      const email = String(payload.email ?? '').trim().toLowerCase();
      const password = String(payload.password ?? '');
      const fullName = String(payload.full_name ?? payload.display_name ?? '').trim().toUpperCase();
      const rawRole = String(payload.app_role ?? payload.role ?? 'appraisal_officer').toLowerCase();
      const appRole =
        (rawRole === 'appraisal_super_admin' || rawRole === 'super_admin') && perm.isOwner
          ? 'appraisal_super_admin'
          : (rawRole === 'appraisal_admin' || rawRole === 'admin')
            ? 'appraisal_admin'
            : 'appraisal_officer';
      const complianceRole =
        (rawRole === 'appraisal_super_admin' || rawRole === 'super_admin') && perm.isOwner
          ? 'super_admin'
          : (rawRole === 'appraisal_admin' || rawRole === 'admin')
            ? 'admin'
            : 'standard';
      const dutyMode =
        payload.duty_mode === 'control_room'
          ? 'control_room'
          : 'class_assessment';
      const isResident = payload.is_resident === true;
      const isLeadership = payload.is_leadership === true;

      if (!email || !email.includes('@')) {
        return jsonResponse({ error: 'Valid email is required.' }, 400);
      }
      if (!fullName) {
        return jsonResponse({ error: 'Full name is required.' }, 400);
      }

      let targetUserId: string | null = null;
      let createdNewAuth = false;

      if (password.length >= 6) {
        const { data: created, error: createErr } =
          await adminClient.auth.admin.createUser({
            email,
            password,
            email_confirm: true,
            user_metadata: {
              full_name: fullName,
              display_name: fullName,
              appraisal_role: appRole,
              role: complianceRole,
              duty_mode: dutyMode,
            },
          });

        if (!createErr && created?.user?.id) {
          targetUserId = created.user.id;
          createdNewAuth = true;
        } else if (createErr) {
          const msg = (createErr.message ?? '').toLowerCase();
          const isAlreadyRegistered =
            msg.includes('already') ||
            msg.includes('exists') ||
            msg.includes('registered') ||
            msg.includes('duplicate');
          if (!isAlreadyRegistered) {
            return jsonResponse(
              { error: createErr.message || 'Could not create login account.' },
              400,
            );
          }
        }
      }

      if (!targetUserId) {
        const existingAuth = await findAuthUserByEmail(adminClient, email);
        if (!existingAuth?.id) {
          return jsonResponse(
            {
              error:
                password.length < 6
                  ? 'Password must be at least 6 characters for a new user.'
                  : 'Could not create or verify login account. Please try again.',
            },
            400,
          );
        }
        targetUserId = existingAuth.id;
      }

      // Hard verification: NEVER write to SQL tables unless auth.users actually holds targetUserId
      const { data: verifiedAuth, error: verifyAuthErr } =
        await adminClient.auth.admin.getUserById(targetUserId);
      if (verifyAuthErr || !verifiedAuth?.user?.id) {
        if (createdNewAuth) {
          await adminClient.auth.admin.deleteUser(targetUserId).catch(() => {});
        }
        return jsonResponse(
          { error: 'Login account verification failed. Account was not created; please retry.' },
          400,
        );
      }

      const rollbackNewUser = async () => {
        if (!createdNewAuth || !targetUserId) return;
        await adminClient.from('appraisal_user_roles').delete().eq('user_id', targetUserId);
        await adminClient.from('user_roles').delete().eq('user_id', targetUserId);
        await adminClient.auth.admin.deleteUser(targetUserId).catch(() => {});
      };

      // 1. Ensure Appraisal row exists (preserve existing Appraisal role if already present)
      let savedProfile: Record<string, unknown> | null = null;
      const { data: existingAppr } = await adminClient
        .from('appraisal_user_roles')
        .select('*')
        .eq('user_id', targetUserId)
        .maybeSingle();

      if (existingAppr) {
        savedProfile = existingAppr as Record<string, unknown>;
      } else {
        const { data: insertedAppr, error: apprErr } = await adminClient
          .from('appraisal_user_roles')
          .upsert(
            {
              user_id: targetUserId,
              email,
              full_name: fullName,
              app_role: appRole,
              duty_mode: dutyMode,
              is_resident: isResident,
              is_leadership: isLeadership,
              status: 'active',
            },
            { onConflict: 'user_id' },
          )
          .select()
          .single();
        if (apprErr) {
          await rollbackNewUser();
          return jsonResponse({ error: apprErr.message }, 400);
        }
        savedProfile = insertedAppr as Record<string, unknown>;
      }

      // 2. Ensure Compliance row exists (preserve existing Compliance role if already present)
      const { data: existingComp } = await adminClient
        .from('user_roles')
        .select('user_id')
        .eq('user_id', targetUserId)
        .maybeSingle();

      if (!existingComp) {
        const { error: compErr } = await adminClient
          .from('user_roles')
          .insert({
            user_id: targetUserId,
            email,
            display_name: fullName,
            role: complianceRole,
            status: 'Active',
            is_verified: true,
            ...(payload.department ? { department: String(payload.department).trim() } : {}),
          });
        if (compErr) {
          await rollbackNewUser();
          return jsonResponse(
            { error: `Directorate registry sync failed: ${compErr.message}` },
            400,
          );
        }
      }

      return jsonResponse({
        profile: savedProfile,
        user_id: targetUserId,
        email,
        compliance_synced: true,
        appraisal_synced: Boolean(savedProfile),
      }, 201);
    }

    // -------------------------------------------------------------------------
    // UNIFIED ADMIN ACTION: SET STATUS (SUSPEND / REACTIVATE)
    // Works from Appraisal, Compliance Web, and Compliance Android — including
    // legacy orphan rows that exist in SQL tables without an auth.users record.
    // -------------------------------------------------------------------------
    if (action === 'set_status') {
      const perm = await isUnifiedAdmin(adminClient, callerId, callerEmail);
      if (!perm.isAdmin) {
        return jsonResponse(
          { error: 'Forbidden: active Admin role required to update account status.' },
          403,
        );
      }

      const targetUserId = String(payload.user_id ?? '').trim();
      const rawEmail = String(payload.email ?? '').trim().toLowerCase();
      const rawStatus = String(payload.status ?? 'active').trim().toLowerCase();
      const isSuspended = rawStatus === 'suspended' || rawStatus === 'inactive';
      const apprStatus = isSuspended ? 'suspended' : 'active';
      const compStatus = isSuspended ? 'Suspended' : 'Active';

      if (!targetUserId) {
        return jsonResponse({ error: 'user_id is required.' }, 400);
      }
      if (targetUserId === callerId && isSuspended) {
        return jsonResponse({ error: 'You cannot suspend your own account.' }, 400);
      }

      const [apprRes, compRes] = await Promise.all([
        adminClient
          .from('appraisal_user_roles')
          .select('user_id, is_owner, email, full_name')
          .eq('user_id', targetUserId)
          .maybeSingle(),
        adminClient
          .from('user_roles')
          .select('user_id, is_owner, is_founder, email, display_name')
          .eq('user_id', targetUserId)
          .maybeSingle(),
      ]);

      const targetEmail = String(
        apprRes.data?.email ?? compRes.data?.email ?? rawEmail,
      ).trim().toLowerCase();

      if (
        apprRes.data?.is_owner === true ||
        compRes.data?.is_owner === true ||
        compRes.data?.is_founder === true ||
        (targetEmail && isOwnerEmail(targetEmail))
      ) {
        return jsonResponse({ error: 'Owner account cannot be suspended.' }, 403);
      }

      let updatedAppraisalRow: Record<string, unknown> | null = null;
      if (apprRes.data) {
        const { data: updated, error: updErr } = await adminClient
          .from('appraisal_user_roles')
          .update({ status: apprStatus })
          .eq('user_id', targetUserId)
          .select()
          .maybeSingle();
        if (updErr) {
          return jsonResponse({ error: updErr.message }, 400);
        }
        updatedAppraisalRow = (updated as Record<string, unknown> | null) ?? null;
      }

      if (compRes.data) {
        const { error: compUpdErr } = await adminClient
          .from('user_roles')
          .update({
            status: compStatus,
            is_verified: !isSuspended,
            updated_at: new Date().toISOString(),
          })
          .eq('user_id', targetUserId);
        if (compUpdErr) {
          return jsonResponse({ error: compUpdErr.message }, 400);
        }
      }

      // Ban/unban in Auth if the login account exists; never fail on legacy orphan SQL rows
      let authSynced = false;
      try {
        const { error: banErr } = await adminClient.auth.admin.updateUserById(
          targetUserId,
          { ban_duration: isSuspended ? '876600h' : 'none' },
        );
        if (!banErr) authSynced = true;
      } catch (_) {}

      return jsonResponse({
        updated: true,
        user_id: targetUserId,
        status: apprStatus,
        auth_synced: authSynced,
        profile: updatedAppraisalRow,
      });
    }

    // -------------------------------------------------------------------------
    // UNIFIED ADMIN ACTION: DELETE USER (PERMANENT REMOVAL)
    // Removes from Appraisal, Compliance Registry, and Login Auth. Cleanly
    // deletes legacy orphan SQL rows even if the Auth record is already absent.
    // -------------------------------------------------------------------------
    if (action === 'delete') {
      const perm = await isUnifiedAdmin(adminClient, callerId, callerEmail);
      if (!perm.isAdmin) {
        return jsonResponse(
          { error: 'Forbidden: active Admin role required to delete users.' },
          403,
        );
      }

      const targetUserId = String(payload.user_id ?? '').trim();
      const rawEmail = String(payload.email ?? '').trim().toLowerCase();
      if (!targetUserId) {
        return jsonResponse({ error: 'user_id is required.' }, 400);
      }
      if (targetUserId === callerId) {
        return jsonResponse({ error: 'You cannot delete your own account.' }, 400);
      }

      const [apprRes, compRes] = await Promise.all([
        adminClient
          .from('appraisal_user_roles')
          .select('user_id, full_name, email, is_owner')
          .eq('user_id', targetUserId)
          .maybeSingle(),
        adminClient
          .from('user_roles')
          .select('user_id, display_name, email, is_owner, is_founder')
          .eq('user_id', targetUserId)
          .maybeSingle(),
      ]);

      const targetEmail = String(
        apprRes.data?.email ?? compRes.data?.email ?? rawEmail,
      ).trim().toLowerCase();

      if (
        apprRes.data?.is_owner === true ||
        compRes.data?.is_owner === true ||
        compRes.data?.is_founder === true ||
        (targetEmail && isOwnerEmail(targetEmail))
      ) {
        return jsonResponse({ error: 'Owner account cannot be deleted.' }, 403);
      }

      // 1. Delete from Appraisal registry
      const { error: delApprErr } = await adminClient
        .from('appraisal_user_roles')
        .delete()
        .eq('user_id', targetUserId);
      if (delApprErr) {
        return jsonResponse({ error: delApprErr.message }, 400);
      }

      // 2. Delete from Compliance registry
      const { error: delCompErr } = await adminClient
        .from('user_roles')
        .delete()
        .eq('user_id', targetUserId);
      if (delCompErr) {
        return jsonResponse({ error: delCompErr.message }, 400);
      }

      // 3. Delete from Auth (ignore "user not found" so orphan SQL rows are cleanly removable)
      let authDeleted = false;
      const { error: delAuthErr } =
        await adminClient.auth.admin.deleteUser(targetUserId);
      if (delAuthErr) {
        const msg = (delAuthErr.message ?? '').toLowerCase();
        const notFound =
          msg.includes('not found') ||
          msg.includes('does not exist') ||
          delAuthErr.status === 404;
        if (!notFound) {
          return jsonResponse({ error: delAuthErr.message }, 400);
        }
      } else {
        authDeleted = true;
      }

      return jsonResponse({
        deleted: true,
        user_id: targetUserId,
        auth_deleted: authDeleted,
      });
    }

    // Verify caller identity & active Appraisal Admin role for Appraisal-only actions
    const { data: callerRole, error: roleErr } = await adminClient
      .from('appraisal_user_roles')
      .select('user_id, full_name, app_role, status, is_owner')
      .eq('user_id', callerId)
      .maybeSingle();

    if (roleErr || !callerRole) {
      return jsonResponse({ error: 'Caller appraisal role not found.' }, 403);
    }
    const isAdmin =
      callerRole.status === 'active' &&
      (callerRole.app_role === 'appraisal_super_admin' ||
        callerRole.app_role === 'appraisal_admin' ||
        callerRole.is_owner === true);

    if (!isAdmin) {
      return jsonResponse(
        { error: 'Forbidden: active Appraisal Admin role required.' },
        403,
      );
    }

    if (action === 'update') {
      const targetUserId = String(payload.user_id ?? '').trim();
      const fullName = String(payload.full_name ?? '').trim().toUpperCase();
      const rawRole = String(payload.app_role ?? 'appraisal_officer');
      const dutyMode =
        payload.duty_mode === 'control_room'
          ? 'control_room'
          : 'class_assessment';
      const hasResidentParam = typeof payload.is_resident === 'boolean';
      const isResident = payload.is_resident === true;
      const hasLeadershipParam = typeof payload.is_leadership === 'boolean';
      const isLeadership = payload.is_leadership === true;
      const status = payload.status === 'suspended' ? 'suspended' : 'active';
      const phone = String(payload.phone ?? '').trim();

      if (!targetUserId) {
        return jsonResponse({ error: 'user_id is required.' }, 400);
      }
      if (!fullName) {
        return jsonResponse({ error: 'Full name is required.' }, 400);
      }

      const { data: existing } = await adminClient
        .from('appraisal_user_roles')
        .select('is_owner, email, app_role')
        .eq('user_id', targetUserId)
        .maybeSingle();

      const targetIsOwner =
        existing?.is_owner === true ||
        (existing?.email ?? '').toLowerCase() === 'ifeanyiof360@gmail.com';

      const appRole = targetIsOwner
        ? 'appraisal_super_admin'
        : rawRole === 'appraisal_super_admin' && callerRole.is_owner
          ? 'appraisal_super_admin'
          : rawRole === 'appraisal_admin' || rawRole === 'admin'
            ? 'appraisal_admin'
            : 'appraisal_officer';

      const finalStatus = targetIsOwner ? 'active' : status;

      const { data: updated, error: updErr } = await adminClient
        .from('appraisal_user_roles')
        .update({
          full_name: fullName,
          app_role: appRole,
          duty_mode: dutyMode,
          ...(hasResidentParam ? { is_resident: isResident } : {}),
          ...(hasLeadershipParam ? { is_leadership: isLeadership } : {}),
          status: finalStatus,
          phone,
        })
        .eq('user_id', targetUserId)
        .select()
        .single();

      if (updErr) {
        return jsonResponse({ error: updErr.message }, 400);
      }

      await adminClient.auth.admin
        .updateUserById(targetUserId, {
          user_metadata: { full_name: fullName, duty_mode: dutyMode },
        })
        .catch(() => {});

      return jsonResponse({ profile: updated });
    }

    return jsonResponse({ error: `Unknown action: ${action}` }, 400);
  } catch (err) {
    return jsonResponse(
      { error: err instanceof Error ? err.message : 'Internal server error' },
      500,
    );
  }
});
