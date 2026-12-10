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
        { error: 'Missing server SUPABASE_URL or SUPABASE_SECRET_KEY secret.' },
        500,
      );
    }

    const adminClient = createClient(supabaseUrl, secretKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });

    const payload = (await req.json()) as Record<string, unknown>;
    const action = String(payload.action ?? '');

    if (action === 'get_secret_question') {
      const email = String(payload.email ?? '').trim().toLowerCase();
      if (!email || !email.includes('@')) {
        return jsonResponse({ error: 'Valid email is required.' }, 400);
      }
      const { data: row, error: qErr } = await adminClient
        .from('appraisal_user_roles')
        .select('email, status, secret_question, secret_answer')
        .ilike('email', email)
        .maybeSingle();

      if (qErr) {
        return jsonResponse({ error: qErr.message }, 400);
      }
      if (!row) {
        return jsonResponse({
          found: false,
          has_question: false,
          secret_question: '',
        });
      }
      const q = String(row.secret_question ?? '').trim();
      const a = String(row.secret_answer ?? '').trim();
      return jsonResponse({
        found: true,
        status: row.status,
        has_question: q.length > 0 && a.length > 0,
        secret_question: q,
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

      const { data: row, error: lookupErr } = await adminClient
        .from('appraisal_user_roles')
        .select('user_id, full_name, status, secret_question, secret_answer')
        .ilike('email', email)
        .maybeSingle();

      if (lookupErr) {
        return jsonResponse({ error: lookupErr.message }, 400);
      }
      if (!row) {
        return jsonResponse({ error: 'No account found with this email.' }, 404);
      }
      if (row.status === 'suspended') {
        return jsonResponse(
          { error: 'Account is suspended. Contact the Head of Assessment.' },
          403,
        );
      }

      const storedQuestion = String(row.secret_question ?? '').trim();
      const storedAnswer = String(row.secret_answer ?? '').trim().toLowerCase();
      if (!storedQuestion || !storedAnswer) {
        return jsonResponse(
          { error: 'No secret question is configured for this account. Ask an Admin to reset your password.' },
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
        String(row.user_id),
        { password: newPassword },
      );
      if (resetErr) {
        return jsonResponse({ error: resetErr.message }, 400);
      }

      await adminClient.from('appraisal_audit_logs').insert({
        actor_user_id: row.user_id,
        actor_name: row.full_name,
        action: 'password_reset_via_secret_question',
        entity_type: 'appraisal_user_roles',
        entity_id: row.user_id,
        details: { email },
      });

      return jsonResponse({ reset: true });
    }

    const authHeader = req.headers.get('Authorization') ?? '';
    const jwt = authHeader.replace(/^Bearer\s+/i, '').trim();
    if (!jwt) {
      return jsonResponse({ error: 'Missing Authorization bearer token.' }, 401);
    }

    // Verify caller identity & active Appraisal Admin role
    const { data: callerAuth, error: authErr } = await adminClient.auth.getUser(jwt);
    if (authErr || !callerAuth.user) {
      return jsonResponse({ error: 'Invalid or expired caller session.' }, 401);
    }

    const callerId = callerAuth.user.id;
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

    if (action === 'create') {
      const email = String(payload.email ?? '').trim().toLowerCase();
      const password = String(payload.password ?? '');
      const fullName = String(payload.full_name ?? '').trim().toUpperCase();
      const rawRole = String(payload.app_role ?? payload.role ?? 'appraisal_officer');
      const appRole =
        rawRole === 'appraisal_super_admin' && callerRole.is_owner
          ? 'appraisal_super_admin'
          : rawRole === 'appraisal_admin' || rawRole === 'admin'
            ? 'appraisal_admin'
            : 'appraisal_officer';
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
              appraisal_role: appRole,
              duty_mode: dutyMode,
            },
          });

        if (!createErr && created.user) {
          targetUserId = created.user.id;
          createdNewAuth = true;
        }
      }

      // If user already exists in the shared school Auth pool (e.g., Compliance app),
      // find and link them into `appraisal_user_roles` cleanly without failing!
      if (!targetUserId) {
        const { data: listRes, error: listErr } =
          await adminClient.auth.admin.listUsers({ page: 1, perPage: 1000 });
        if (listErr) {
          return jsonResponse({ error: listErr.message }, 400);
        }
        const existingAuth = listRes.users.find(
          (u) => (u.email ?? '').trim().toLowerCase() === email,
        );
        if (!existingAuth) {
          return jsonResponse(
            {
              error:
                password.length < 6
                  ? 'Password must be at least 6 characters for a new user.'
                  : 'Could not create or locate auth user.',
            },
            400,
          );
        }
        targetUserId = existingAuth.id;
      }

      const row = {
        user_id: targetUserId,
        email,
        full_name: fullName,
        app_role: appRole,
        duty_mode: dutyMode,
        is_resident: isResident,
        is_leadership: isLeadership,
        status: 'active',
      };

      const { data: savedProfile, error: upsertErr } = await adminClient
        .from('appraisal_user_roles')
        .upsert(row, { onConflict: 'user_id' })
        .select()
        .single();

      if (upsertErr) {
        if (createdNewAuth) {
          await adminClient.auth.admin.deleteUser(targetUserId);
        }
        return jsonResponse({ error: upsertErr.message }, 400);
      }

      await adminClient.from('appraisal_audit_logs').insert({
        actor_user_id: callerId,
        actor_name: callerRole.full_name,
        action: createdNewAuth ? 'user_created' : 'user_linked_to_appraisal',
        entity_type: 'appraisal_user_roles',
        entity_id: targetUserId,
        details: { email, full_name: fullName, app_role: appRole, duty_mode: dutyMode },
      });

      return jsonResponse({ profile: savedProfile }, 201);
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

      await adminClient.from('appraisal_audit_logs').insert({
        actor_user_id: callerId,
        actor_name: callerRole.full_name,
        action: 'user_updated',
        entity_type: 'appraisal_user_roles',
        entity_id: targetUserId,
        details: {
          full_name: fullName,
          app_role: appRole,
          duty_mode: dutyMode,
          status: finalStatus,
        },
      });

      return jsonResponse({ profile: updated });
    }

    if (action === 'set_status') {
      const targetUserId = String(payload.user_id ?? '').trim();
      const status = payload.status === 'suspended' ? 'suspended' : 'active';

      if (!targetUserId) {
        return jsonResponse({ error: 'user_id is required.' }, 400);
      }
      if (targetUserId === callerId && status === 'suspended') {
        return jsonResponse({ error: 'You cannot suspend your own account.' }, 400);
      }

      const { data: existing } = await adminClient
        .from('appraisal_user_roles')
        .select('is_owner, email, full_name')
        .eq('user_id', targetUserId)
        .maybeSingle();

      if (
        existing?.is_owner ||
        (existing?.email ?? '').toLowerCase() === 'ifeanyiof360@gmail.com'
      ) {
        return jsonResponse({ error: 'Owner account cannot be suspended.' }, 403);
      }

      const { data: updated, error: updErr } = await adminClient
        .from('appraisal_user_roles')
        .update({ status })
        .eq('user_id', targetUserId)
        .select()
        .single();

      if (updErr) {
        return jsonResponse({ error: updErr.message }, 400);
      }

      await adminClient.from('appraisal_audit_logs').insert({
        actor_user_id: callerId,
        actor_name: callerRole.full_name,
        action: status === 'suspended' ? 'user_suspended' : 'user_reactivated',
        entity_type: 'appraisal_user_roles',
        entity_id: targetUserId,
        details: { status, full_name: updated.full_name },
      });

      return jsonResponse({ profile: updated });
    }

    if (action === 'delete') {
      const targetUserId = String(payload.user_id ?? '').trim();
      if (!targetUserId) {
        return jsonResponse({ error: 'user_id is required.' }, 400);
      }
      if (targetUserId === callerId) {
        return jsonResponse({ error: 'You cannot delete your own account.' }, 400);
      }

      const { data: existing } = await adminClient
        .from('appraisal_user_roles')
        .select('full_name, email, is_owner')
        .eq('user_id', targetUserId)
        .maybeSingle();

      if (
        existing?.is_owner ||
        (existing?.email ?? '').toLowerCase() === 'ifeanyiof360@gmail.com'
      ) {
        return jsonResponse({ error: 'Owner account cannot be deleted.' }, 403);
      }

      const { error: delRoleErr } = await adminClient
        .from('appraisal_user_roles')
        .delete()
        .eq('user_id', targetUserId);

      if (delRoleErr) {
        return jsonResponse({ error: delRoleErr.message }, 400);
      }

      // Remove from Compliance user_roles if present, and permanently remove from auth.users
      await adminClient
        .from('user_roles')
        .delete()
        .eq('user_id', targetUserId);

      const { error: delAuthErr } =
        await adminClient.auth.admin.deleteUser(targetUserId);
      if (delAuthErr) {
        return jsonResponse({ error: delAuthErr.message }, 400);
      }

      await adminClient.from('appraisal_audit_logs').insert({
        actor_user_id: callerId,
        actor_name: callerRole.full_name,
        action: 'user_removed_from_appraisal',
        entity_type: 'appraisal_user_roles',
        entity_id: targetUserId,
        details: {
          full_name: existing?.full_name ?? '',
          email: existing?.email ?? '',
        },
      });

      return jsonResponse({ deleted: true, user_id: targetUserId });
    }

    if (action === 'reset_password') {
      const targetUserId = String(payload.user_id ?? '').trim();
      const newPassword = String(payload.new_password ?? '12345678');
      if (!targetUserId) {
        return jsonResponse({ error: 'user_id is required.' }, 400);
      }
      if (newPassword.length < 6) {
        return jsonResponse(
          { error: 'Password must be at least 6 characters.' },
          400,
        );
      }

      const { data: existing } = await adminClient
        .from('appraisal_user_roles')
        .select('full_name, email')
        .eq('user_id', targetUserId)
        .maybeSingle();

      const { error: resetErr } = await adminClient.auth.admin.updateUserById(
        targetUserId,
        { password: newPassword },
      );
      if (resetErr) {
        return jsonResponse({ error: resetErr.message }, 400);
      }

      await adminClient.from('appraisal_audit_logs').insert({
        actor_user_id: callerId,
        actor_name: callerRole.full_name,
        action: 'password_reset_by_admin',
        entity_type: 'appraisal_user_roles',
        entity_id: targetUserId,
        details: {
          full_name: existing?.full_name ?? '',
          email: existing?.email ?? '',
        },
      });

      return jsonResponse({ reset: true, user_id: targetUserId });
    }

    if (action === 'reset_secret_question') {
      const targetUserId = String(payload.user_id ?? '').trim();
      if (!targetUserId) {
        return jsonResponse({ error: 'user_id is required.' }, 400);
      }

      const { data: updated, error: updErr } = await adminClient
        .from('appraisal_user_roles')
        .update({
          secret_question: '',
          secret_answer: '',
        })
        .eq('user_id', targetUserId)
        .select()
        .single();

      if (updErr) {
        return jsonResponse({ error: updErr.message }, 400);
      }

      await adminClient.from('appraisal_audit_logs').insert({
        actor_user_id: callerId,
        actor_name: callerRole.full_name,
        action: 'secret_question_reset_by_admin',
        entity_type: 'appraisal_user_roles',
        entity_id: targetUserId,
        details: {
          full_name: updated.full_name ?? '',
          email: updated.email ?? '',
        },
      });

      return jsonResponse({ reset: true, profile: updated });
    }

    return jsonResponse({ error: `Unknown action: ${action}` }, 400);
  } catch (err) {
    return jsonResponse(
      { error: err instanceof Error ? err.message : 'Internal server error' },
      500,
    );
  }
});
