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

    const authHeader = req.headers.get('Authorization') ?? '';
    const jwt = authHeader.replace(/^Bearer\s+/i, '').trim();
    if (!jwt) {
      return jsonResponse({ error: 'Missing Authorization bearer token.' }, 401);
    }

    const adminClient = createClient(supabaseUrl, secretKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });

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

    const payload = (await req.json()) as Record<string, unknown>;
    const action = String(payload.action ?? '');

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

      // Only remove from auth.users if user is NOT linked to the Compliance app
      const { data: complianceRole } = await adminClient
        .from('user_roles')
        .select('id')
        .eq('user_id', targetUserId)
        .maybeSingle();

      if (!complianceRole) {
        await adminClient.auth.admin.deleteUser(targetUserId);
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

    return jsonResponse({ error: `Unknown action: ${action}` }, 400);
  } catch (err) {
    return jsonResponse(
      { error: err instanceof Error ? err.message : 'Internal server error' },
      500,
    );
  }
});
