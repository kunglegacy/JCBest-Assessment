/// Client-safe Supabase configuration.
///
/// SECURITY: Never place or bundle any `sb_secret_...` or `service_role` key
/// in Flutter client code. Privileged Admin user operations run inside the
/// `admin-manage-user` Supabase Edge Function.
class SupabaseConfig {
  const SupabaseConfig._();

  static const String url = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://fprxrgddvzjvfwvhmfee.supabase.co',
  );

  static const String publishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
    defaultValue: 'sb_publishable_C_9-6ttg6OwOiKdSz5mi0w_4XgRLBqw',
  );
}
