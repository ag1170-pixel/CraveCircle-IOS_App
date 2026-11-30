-- 2026-11-30 — Community: what one person does, everyone sees.
-- Additive only (new column, new table, new functions). Safe to re-run.
--
-- 1. comments.image_url  — a comment's photo ("here's how mine turned out"), stored in the public
--    recipe-thumbnails bucket under comments/. Before this, photos stayed on the poster's phone.
-- 2. comment_likes       — likes on comments, shared. Before this, they were counted on one phone.
-- 3. recipe_like_counts  — how many people liked each recipe (rows were stored, never counted).
-- 4. comment_like_counts — likes per comment on one recipe, and whether the caller liked each.

SET search_path = cravecircle, public;

ALTER TABLE cravecircle.comments ADD COLUMN IF NOT EXISTS image_url text;

-- A comment needs text OR a photo. The old rule required 1+ characters of text, so a photo-only
-- comment was refused.
ALTER TABLE cravecircle.comments DROP CONSTRAINT IF EXISTS comments_body_check;
ALTER TABLE cravecircle.comments ADD CONSTRAINT comments_body_check
    CHECK (char_length(body) <= 2000 AND (char_length(body) >= 1 OR image_url IS NOT NULL));

CREATE TABLE IF NOT EXISTS cravecircle.comment_likes (
    comment_id uuid NOT NULL REFERENCES cravecircle.comments(id) ON DELETE CASCADE,
    user_id    uuid NOT NULL DEFAULT auth.uid(),
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (comment_id, user_id)
);
ALTER TABLE cravecircle.comment_likes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS comment_likes_select ON cravecircle.comment_likes;
CREATE POLICY comment_likes_select ON cravecircle.comment_likes FOR SELECT USING (true);
DROP POLICY IF EXISTS comment_likes_insert_own ON cravecircle.comment_likes;
CREATE POLICY comment_likes_insert_own ON cravecircle.comment_likes FOR INSERT TO authenticated
    WITH CHECK (user_id = auth.uid());
DROP POLICY IF EXISTS comment_likes_delete_own ON cravecircle.comment_likes;
CREATE POLICY comment_likes_delete_own ON cravecircle.comment_likes FOR DELETE TO authenticated
    USING (user_id = auth.uid());

GRANT SELECT ON cravecircle.comment_likes TO anon;
GRANT SELECT, INSERT, DELETE ON cravecircle.comment_likes TO authenticated;

CREATE OR REPLACE FUNCTION cravecircle.recipe_like_counts(p_ids text[])
RETURNS TABLE (recipe_id text, likes bigint)
LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = cravecircle, public
AS $$
    SELECT l.recipe_id, count(*)::bigint
      FROM cravecircle.recipe_likes l
     WHERE l.recipe_id = ANY (p_ids)
     GROUP BY l.recipe_id;
$$;

CREATE OR REPLACE FUNCTION cravecircle.comment_like_counts(p_recipe text)
RETURNS TABLE (comment_id uuid, likes bigint, liked_by_me boolean)
LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = cravecircle, public
AS $$
    SELECT c.id,
           count(cl.user_id)::bigint,
           coalesce(bool_or(cl.user_id = auth.uid()), false)
      FROM cravecircle.comments c
      LEFT JOIN cravecircle.comment_likes cl ON cl.comment_id = c.id
     WHERE c.recipe_id = p_recipe
     GROUP BY c.id;
$$;

GRANT EXECUTE ON FUNCTION cravecircle.recipe_like_counts(text[]) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION cravecircle.comment_like_counts(text) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
