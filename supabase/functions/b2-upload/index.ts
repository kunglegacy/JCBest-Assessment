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

function toHex(buffer: ArrayBuffer): string {
  const bytes = new Uint8Array(buffer);
  return Array.from(bytes)
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

function decodeBase64Bytes(base64Input: string): Uint8Array {
  const clean = base64Input.includes(',') ? base64Input.split(',')[1] : base64Input;
  const bin = atob(clean);
  const bytes = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) {
    bytes[i] = bin.charCodeAt(i);
  }
  return bytes;
}

async function resolveB2Credentials(
  adminClient: ReturnType<typeof createClient>,
): Promise<{
  keyId: string;
  appKey: string;
  bucketName: string;
  bucketId: string;
  endpoint: string;
  evidencePrefix: string;
}> {
  let keyId = Deno.env.get('B2_KEY_ID') ?? '';
  let appKey = Deno.env.get('B2_APPLICATION_KEY') ?? '';
  let bucketName = Deno.env.get('B2_BUCKET_NAME') ?? 'JC-Best-Compliance';
  let bucketId = Deno.env.get('B2_BUCKET_ID') ?? '404827ba818ce26ba0150e16';
  let endpoint =
    Deno.env.get('B2_ENDPOINT') ??
    Deno.env.get('B2_PUBLIC_BASE_URL') ??
    'https://f003.backblazeb2.com';
  let evidencePrefix = 'evidence/';

  try {
    const { data: cfg } = await adminClient
      .from('storage_providers_config')
      .select('*')
      .eq('id', 'active')
      .maybeSingle();

    if (cfg) {
      if (!keyId && cfg.b2_key_id) keyId = String(cfg.b2_key_id);
      if (cfg.b2_bucket_name) bucketName = String(cfg.b2_bucket_name);
      if (cfg.b2_bucket_id) bucketId = String(cfg.b2_bucket_id);
      if (cfg.b2_download_url) endpoint = String(cfg.b2_download_url);
      if (cfg.evidence_prefix) evidencePrefix = String(cfg.evidence_prefix);
    }

    if (!appKey) {
      const { data: sec } = await adminClient
        .from('storage_secrets')
        .select('b2_application_key')
        .eq('id', 'backblaze_b2')
        .maybeSingle();
      if (sec?.b2_application_key) {
        appKey = String(sec.b2_application_key);
      }
    }
  } catch (_) {
    // Fallback to environment secrets if storage tables are unavailable
  }

  return {
    keyId: keyId.trim(),
    appKey: appKey.trim(),
    bucketName: bucketName.trim(),
    bucketId: bucketId.trim(),
    endpoint: endpoint.trim().replace(/\/+$/, ''),
    evidencePrefix: evidencePrefix.endsWith('/')
      ? evidencePrefix
      : `${evidencePrefix}/`,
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

    if (!supabaseUrl || !secretKey) {
      return jsonResponse(
        { error: 'Missing SUPABASE_URL or SUPABASE_SECRET_KEY.' },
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

    const { data: userData, error: userErr } = await adminClient.auth.getUser(jwt);
    if (userErr || !userData.user) {
      return jsonResponse({ error: 'Unauthorized session token.' }, 401);
    }

    const callerId = userData.user.id;
    const creds = await resolveB2Credentials(adminClient);
    if (!creds.keyId || !creds.appKey) {
      return jsonResponse(
        {
          error:
            'Missing Backblaze credentials (B2_KEY_ID / B2_APPLICATION_KEY in Edge Secrets or storage_providers_config/storage_secrets).',
        },
        500,
      );
    }

    const body = (await req.json()) as {
      action?: string;
      fileName?: string;
      contentType?: string;
      dataBase64?: string;
      reportId?: string;
      objectKey?: string;
      objectKeys?: string[];
      includeDataUrls?: boolean;
    };

    // Authorize Backblaze B2 Native API
    const basicToken = btoa(`${creds.keyId}:${creds.appKey}`);
    const authRes = await fetch(
      'https://api.backblazeb2.com/b2api/v2/b2_authorize_account',
      {
        headers: { Authorization: `Basic ${basicToken}` },
      },
    );
    if (!authRes.ok) {
      const errTxt = await authRes.text();
      return jsonResponse(
        { error: `Backblaze authorization failed: ${errTxt}` },
        502,
      );
    }
    const authData = (await authRes.json()) as {
      accountId: string;
      authorizationToken: string;
      apiUrl: string;
      downloadUrl: string;
      allowed?: { bucketId?: string; bucketName?: string };
    };

    const bucketId = creds.bucketId || authData.allowed?.bucketId || '';
    const bucketName =
      creds.bucketName || authData.allowed?.bucketName || 'JC-Best-Compliance';
    const authDownloadBase = authData.downloadUrl.replace(/\/+$/, '');
    const isNativeB2DownloadEndpoint = /^https?:\/\/f\d+\.backblazeb2\.com$/i.test(
      creds.endpoint,
    );
    const downloadBase = isNativeB2DownloadEndpoint
      ? creds.endpoint
      : authDownloadBase || creds.endpoint;

    const bytesToBase64 = (bytes: Uint8Array): string => {
      let binary = '';
      const chunk = 0x8000;
      for (let i = 0; i < bytes.length; i += chunk) {
        binary += String.fromCharCode(...bytes.subarray(i, i + chunk));
      }
      return btoa(binary);
    };

    const authorizePrefixToken = async (fileNamePrefix: string): Promise<string> => {
      const dlAuthRes = await fetch(
        `${authData.apiUrl}/b2api/v2/b2_get_download_authorization`,
        {
          method: 'POST',
          headers: {
            Authorization: authData.authorizationToken,
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({
            bucketId,
            fileNamePrefix,
            validDurationInSeconds: 3600,
          }),
        },
      );
      if (!dlAuthRes.ok) {
        const errTxt = await dlAuthRes.text();
        throw new Error(`Download authorization failed: ${errTxt}`);
      }
      const dlData = (await dlAuthRes.json()) as { authorizationToken: string };
      return dlData.authorizationToken;
    };

    const buildSignedUrl = (key: string, token: string): string => {
      const encodedKey = key
        .split('/')
        .map((seg) => encodeURIComponent(seg))
        .join('/');
      return `${downloadBase}/file/${bucketName}/${encodedKey}?Authorization=${encodeURIComponent(token)}`;
    };

    // Batch download authorization (uses a single B2 token for all `avatars/` keys)
    if (body.action === 'authorize_downloads' && Array.isArray(body.objectKeys)) {
      const cleanKeys = Array.from(
        new Set(
          body.objectKeys
            .map((k) => String(k ?? '').trim().replace(/^\/+/, ''))
            .filter(Boolean),
        ),
      );
      const urls: Record<string, string> = {};
      const dataUrls: Record<string, string> = {};
      if (cleanKeys.length > 0) {
        const avatarKeys = cleanKeys.filter((k) => k.startsWith('avatars/'));
        const otherKeys = cleanKeys.filter((k) => !k.startsWith('avatars/'));

        if (avatarKeys.length > 0) {
          const avatarToken = await authorizePrefixToken('avatars/');
          for (const key of avatarKeys) {
            urls[key] = buildSignedUrl(key, avatarToken);
          }

          if (body.includeDataUrls === true) {
            const maxAvatarBytes = 200 * 1024;
            await Promise.all(
              avatarKeys.slice(0, 40).map(async (key) => {
                try {
                  const res = await fetch(urls[key]);
                  if (!res.ok) return;
                  const lenHeader = Number(res.headers.get('content-length') ?? '0');
                  if (lenHeader > maxAvatarBytes) return;
                  const buf = new Uint8Array(await res.arrayBuffer());
                  if (buf.byteLength === 0 || buf.byteLength > maxAvatarBytes) return;
                  const mime = (res.headers.get('content-type') ?? 'image/jpeg')
                    .split(';')[0]
                    .trim();
                  const safeMime = mime.startsWith('image/') ? mime : 'image/jpeg';
                  dataUrls[key] = `data:${safeMime};base64,${bytesToBase64(buf)}`;
                } catch (_) {}
              }),
            );
          }
        }
        for (const key of otherKeys) {
          try {
            const tok = await authorizePrefixToken(key);
            urls[key] = buildSignedUrl(key, tok);
          } catch (_) {}
        }
      }
      return jsonResponse({
        urls,
        ...(body.includeDataUrls === true ? { dataUrls } : {}),
        expiresInSeconds: 3600,
      });
    }

    // Optional download authorization for `allPrivate` B2 buckets
    if (body.action === 'authorize_download' && body.objectKey) {
      const cleanKey = body.objectKey.trim().replace(/^\/+/, '');
      const tok = await authorizePrefixToken(cleanKey);
      return jsonResponse({
        signedUrl: buildSignedUrl(cleanKey, tok),
        expiresInSeconds: 3600,
      });
    }

    // Upload & sync user profile avatar into shared B2 bucket + public.user_roles + auth user_metadata
    if (body.action === 'upload_avatar') {
      const contentType = body.contentType ?? 'image/jpeg';
      const dataBase64 = body.dataBase64 ?? '';
      if (!dataBase64) {
        return jsonResponse({ error: 'Missing dataBase64 payload.' }, 400);
      }

      const fileBytes = decodeBase64Bytes(dataBase64);
      const sha1Hex = toHex(await crypto.subtle.digest('SHA-1', fileBytes));
      if (!bucketId) {
        return jsonResponse(
          { error: 'Could not determine Backblaze B2 bucketId.' },
          500,
        );
      }

      const upUrlRes = await fetch(
        `${authData.apiUrl}/b2api/v2/b2_get_upload_url`,
        {
          method: 'POST',
          headers: {
            Authorization: authData.authorizationToken,
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({ bucketId }),
        },
      );
      if (!upUrlRes.ok) {
        const errTxt = await upUrlRes.text();
        return jsonResponse(
          { error: `Failed to obtain B2 upload URL: ${errTxt}` },
          502,
        );
      }
      const upData = (await upUrlRes.json()) as {
        uploadUrl: string;
        authorizationToken: string;
      };

      const safeName = `avatar_${Date.now()}.jpg`;
      const objectKey = `avatars/${callerId}/${safeName}`;
      const encodedPath = objectKey
        .split('/')
        .map((seg) => encodeURIComponent(seg))
        .join('/');

      const uploadRes = await fetch(upData.uploadUrl, {
        method: 'POST',
        headers: {
          Authorization: upData.authorizationToken,
          'X-Bz-File-Name': encodedPath,
          'Content-Type': contentType,
          'Content-Length': String(fileBytes.byteLength),
          'X-Bz-Content-Sha1': sha1Hex,
        },
        body: fileBytes,
      });

      if (!uploadRes.ok) {
        const errTxt = await uploadRes.text();
        return jsonResponse(
          { error: `Backblaze B2 avatar upload rejected: ${errTxt}` },
          502,
        );
      }

      const b2FileMeta = (await uploadRes.json()) as { fileId?: string };
      const publicUrl = `${downloadBase}/file/${bucketName}/${encodedPath}`;
      const nowIso = new Date().toISOString();

      try {
        await adminClient.from('storage_objects').insert({
          provider: 'backblaze',
          bucket_name: bucketName,
          bucket_id: bucketId,
          object_key: objectKey,
          b2_file_id: b2FileMeta.fileId ?? '',
          file_name: safeName,
          content_type: contentType,
          size_bytes: fileBytes.byteLength,
          sha1_hash: sha1Hex,
          category: 'avatar',
          uploaded_by: callerId,
          public_url: publicUrl,
          is_deleted: false,
        });
      } catch (_) {}

      // Persist to public.user_roles so Compliance Web & Android show it immediately
      const { data: existingRole } = await adminClient
        .from('user_roles')
        .select('user_id')
        .eq('user_id', callerId)
        .maybeSingle();

      if (existingRole) {
        await adminClient
          .from('user_roles')
          .update({
            avatar_url: objectKey,
            avatar_updated_at: nowIso,
            updated_at: nowIso,
          })
          .eq('user_id', callerId);
      } else {
        const existingMeta = (userData.user.user_metadata ?? {}) as Record<string, unknown>;
        const displayName = String(
          existingMeta.display_name ??
            existingMeta.full_name ??
            (userData.user.email ?? 'User').split('@')[0],
        );
        await adminClient.from('user_roles').insert({
          user_id: callerId,
          email: (userData.user.email ?? '').toLowerCase(),
          display_name: displayName,
          role: 'standard',
          avatar_url: objectKey,
          avatar_updated_at: nowIso,
          updated_at: nowIso,
        });
      }

      // Mirror avatar_url into auth.users.user_metadata preserving existing fields
      const existingMeta = (userData.user.user_metadata ?? {}) as Record<string, unknown>;
      await adminClient.auth.admin.updateUserById(callerId, {
        user_metadata: {
          ...existingMeta,
          avatar_url: objectKey,
        },
      });

      const avatarToken = await authorizePrefixToken('avatars/');
      const signedUrl = buildSignedUrl(objectKey, avatarToken);

      return jsonResponse({
        objectKey,
        url: publicUrl,
        signedUrl,
        avatarUpdatedAt: nowIso,
      });
    }

    const rawFileName = (body.fileName ?? `evidence_${Date.now()}.bin`)
      .replace(/[^a-zA-Z0-9._-]/g, '_');
    const contentType = body.contentType ?? 'application/octet-stream';
    const dataBase64 = body.dataBase64 ?? '';

    if (!dataBase64) {
      return jsonResponse({ error: 'Missing dataBase64 payload.' }, 400);
    }

    const fileBytes = decodeBase64Bytes(dataBase64);
    const sha1Hex = toHex(await crypto.subtle.digest('SHA-1', fileBytes));

    if (!bucketId) {
      return jsonResponse(
        { error: 'Could not determine Backblaze B2 bucketId.' },
        500,
      );
    }

    const upUrlRes = await fetch(
      `${authData.apiUrl}/b2api/v2/b2_get_upload_url`,
      {
        method: 'POST',
        headers: {
          Authorization: authData.authorizationToken,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ bucketId }),
      },
    );
    if (!upUrlRes.ok) {
      const errTxt = await upUrlRes.text();
      return jsonResponse(
        { error: `Failed to obtain B2 upload URL: ${errTxt}` },
        502,
      );
    }
    const upData = (await upUrlRes.json()) as {
      uploadUrl: string;
      authorizationToken: string;
    };

    const objectKey = `${creds.evidencePrefix}${callerId}/${Date.now()}_${rawFileName}`;
    const encodedPath = objectKey
      .split('/')
      .map((seg) => encodeURIComponent(seg))
      .join('/');

    const uploadRes = await fetch(upData.uploadUrl, {
      method: 'POST',
      headers: {
        Authorization: upData.authorizationToken,
        'X-Bz-File-Name': encodedPath,
        'Content-Type': contentType,
        'Content-Length': String(fileBytes.byteLength),
        'X-Bz-Content-Sha1': sha1Hex,
      },
      body: fileBytes,
    });

    if (!uploadRes.ok) {
      const errTxt = await uploadRes.text();
      return jsonResponse(
        { error: `Backblaze B2 upload rejected: ${errTxt}` },
        502,
      );
    }

    const b2FileMeta = (await uploadRes.json()) as { fileId?: string };
    const publicUrl = `${downloadBase}/file/${bucketName}/${encodedPath}`;

    // Register object in Compliance Management `public.storage_objects`
    try {
      const { error: objErr } = await adminClient.from('storage_objects').insert({
        provider: 'backblaze',
        bucket_name: bucketName,
        bucket_id: bucketId,
        object_key: objectKey,
        b2_file_id: b2FileMeta.fileId ?? '',
        file_name: rawFileName,
        content_type: contentType,
        size_bytes: fileBytes.byteLength,
        sha1_hash: sha1Hex,
        category: 'evidence',
        report_id: body.reportId ?? null,
        uploaded_by: callerId,
        public_url: publicUrl,
        is_deleted: false,
      });
      if (objErr && body.reportId) {
        // Retry without report_id when evidence is uploaded prior to inserting compliance_reports row
        await adminClient.from('storage_objects').insert({
          provider: 'backblaze',
          bucket_name: bucketName,
          bucket_id: bucketId,
          object_key: objectKey,
          b2_file_id: b2FileMeta.fileId ?? '',
          file_name: rawFileName,
          content_type: contentType,
          size_bytes: fileBytes.byteLength,
          sha1_hash: sha1Hex,
          category: 'evidence',
          report_id: null,
          uploaded_by: callerId,
          public_url: publicUrl,
          is_deleted: false,
        });
      }
    } catch (_) {}

    // Best-effort signed URL so private buckets can immediately preview uploaded evidence
    let signedUrl = '';
    try {
      const evToken = await authorizePrefixToken(objectKey);
      signedUrl = buildSignedUrl(objectKey, evToken);
    } catch (_) {}

    return jsonResponse({
      url: publicUrl,
      signedUrl: signedUrl || publicUrl,
      objectKey,
      b2FileId: b2FileMeta.fileId ?? '',
      sha1Hash: sha1Hex,
      fileName: rawFileName,
      contentType,
      sizeBytes: fileBytes.byteLength,
    });
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    return jsonResponse({ error: message }, 500);
  }
});
