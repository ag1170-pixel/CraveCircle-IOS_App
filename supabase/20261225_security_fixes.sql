-- Security review 2026-12-25 ("what would a hacker try"). Each hole was proven on the live
-- database inside a rolled-back transaction before this fix.
--
-- 1. admin_delete_user let a LOGGED-OUT caller delete any account: `caller_role <> 'admin'` is
--    NULL (not true) when there is no profile, so the check was skipped. Guardrail G26.
CREATE OR REPLACE FUNCTION cravecircle.admin_delete_user(p_user_id uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'cravecircle', 'public', 'auth'
AS $function$
DECLARE
    caller_role text;
BEGIN
    SELECT role::text INTO caller_role FROM cravecircle.profiles WHERE id = auth.uid();
    IF caller_role IS DISTINCT FROM 'admin' THEN
        RAISE EXCEPTION 'admin only' USING ERRCODE = '42501';
    END IF;
    IF p_user_id IS NULL THEN
        RAISE EXCEPTION 'user id required' USING ERRCODE = '22004';
    END IF;
    DELETE FROM auth.users WHERE id = p_user_id;
    RETURN true;
END;
$function$;
REVOKE EXECUTE ON FUNCTION cravecircle.admin_delete_user(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION cravecircle.decide_creator_request(uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION cravecircle.admin_delete_user(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION cravecircle.decide_creator_request(uuid, boolean) TO authenticated;

-- 2. Anyone with the public app key could rewrite or empty the nutrition tables
--    (policy ALL to anon with `true`). The app only reads them.
DROP POLICY IF EXISTS ifct_db_nutrition_write ON cravecircle.ifct_db_nutrition;
DROP POLICY IF EXISTS food_retention_write ON cravecircle.food_retention;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON cravecircle.ifct_db_nutrition, cravecircle.food_retention FROM anon, authenticated;

-- 3. A logged-out visitor never writes: guests keep everything on the phone.
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON ALL TABLES IN SCHEMA cravecircle FROM anon;
ALTER DEFAULT PRIVILEGES IN SCHEMA cravecircle REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON TABLES FROM anon;

-- 4. Photos: any signed-in user could overwrite anyone's cover, and upload any file of any size
--    (an .html page served from our domain, a huge video). Pictures only, 5 MB, and you
--    replace only your own.
UPDATE storage.buckets
   SET allowed_mime_types = ARRAY['image/jpeg', 'image/png', 'image/heic', 'image/webp'],
       file_size_limit = 5242880
 WHERE id = 'recipe-thumbnails';
DROP POLICY IF EXISTS recipe_thumbs_auth_update ON storage.objects;
CREATE POLICY recipe_thumbs_auth_update ON storage.objects FOR UPDATE TO authenticated
    USING (bucket_id = 'recipe-thumbnails' AND owner_id = auth.uid()::text)
    WITH CHECK (bucket_id = 'recipe-thumbnails' AND owner_id = auth.uid()::text);

-- 5. founder_elevate_me made the caller admin if their sign-in email matched. Sign-ups are
--    auto-confirmed (no email check), so an email alone proves nothing. The founder is already
--    admin and the app never calls it: nobody may call it now.
REVOKE EXECUTE ON FUNCTION cravecircle.founder_elevate_me() FROM PUBLIC, anon, authenticated;

NOTIFY pgrst, 'reload schema';
