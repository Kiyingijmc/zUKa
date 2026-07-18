-- Migration: gathering_poster_media
-- Session: S057 (poster-media-pipeline) — the backend home for a gathering poster.
-- Authority: LIVING_DOC §5 A-08 (poster = own-photo door) · ADR-009 (Media ≠ Memory:
--   this stores a REFERENCE to the bytes, never the bytes) · ADR-014 (human takedown)
--   · ADR-027 (one seam, not a generic media engine).
--
-- WHY: A gathering poster is Media (bytes) and had NO backend home — no Storage
--   bucket, no reference on `gathering`, no write path (premise confirmed at build:
--   only a commented `[storage.buckets.images]` stub in config.toml; zero storage
--   objects in the migration tree). This gives it exactly one home so the A-08 "own
--   photo" door and the F-track client upload can land on top of it.
--
-- SHAPE (deliberately minimal — ADR-027 Rule-of-Three): ONE seam, not a generic
--   `gathering_media` table. Today there is one real media kind on a gathering (the
--   poster). The video-moment kind is a separate future session; when a THIRD kind
--   is real, promote to a table then. Until then: a pointer column + a per-purpose
--   bucket named for its purpose.
--
-- BUDGET (two distinct limits, on purpose):
--   * bucket file_size_limit = 98304 bytes (96 KiB) — a hard STORAGE backstop so an
--     un-compressed client cannot upload a huge object at all.
--   * the ≤ 80 KB (81920 B) PRODUCT hero budget is enforced separately, in the
--     attach RPC (20260718120001), so the budget is a testable backend invariant and
--     not merely a Storage config value. The 16 KiB gap is deliberate headroom for
--     container/format overhead below the storage cap but above the product target.
--
-- READ POSTURE: public-READ bucket (zero-login discovery — Proof 2 — and CDN/3G
--   edge-cache; a poster advertises a public gathering). WRITE is locked to the
--   organiser of the gathering whose id the object path encodes. Object paths are
--   `<gathering_id>/<uuid>.<ext>` — unguessable, and the write-gate binds them to the
--   owning organiser. Byte-lifecycle (orphan cleanup after a clear/replace) is left
--   to the F-track upload session + a future janitor; this session owns the home,
--   the reference, and the write-gate.
--
--   Serve happens via the bucket's PUBLIC endpoint (`/object/public/...`), which does
--   NOT consult storage.objects RLS for a `public = true` bucket. So the SELECT policy
--   below is intentionally NOT granted to `anon`: a public anon SELECT would add zero
--   serve capability and only enable path ENUMERATION — listing every poster key,
--   including those of unpublished/DRAFT gatherings, defeating the unguessable-UUID
--   protection (zuka-security finding, S057). Direct table SELECT is organiser-only;
--   the public serve of a known poster is unaffected.
--
-- Forward-only. No rollback migration.

-- ── 1 · the bucket ───────────────────────────────────────────────────────────
-- Idempotent: a fresh `supabase db reset` (CI's clean-apply grant oracle) provisions
-- it; a re-apply reconciles the config. Declared in config.toml too (local dev), but
-- the migration is the source of truth that reaches every environment.
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
    'gathering-poster',
    'gathering-poster',
    true,                                       -- public READ (see header)
    98304,                                      -- 96 KiB hard storage backstop
    ARRAY['image/jpeg','image/webp','image/png']
)
ON CONFLICT (id) DO UPDATE
    SET public             = EXCLUDED.public,
        file_size_limit    = EXCLUDED.file_size_limit,
        allowed_mime_types = EXCLUDED.allowed_mime_types;

-- ── 2 · the media reference on gathering ─────────────────────────────────────
-- ADR-009: `poster_object_path` is a POINTER to the Storage object key
-- (`<gathering_id>/<uuid>.<ext>`), never the bytes. NULL = no poster.
ALTER TABLE public.gathering
    ADD COLUMN IF NOT EXISTS poster_object_path TEXT,
    ADD COLUMN IF NOT EXISTS poster_updated_at  TIMESTAMPTZ;

COMMENT ON COLUMN public.gathering.poster_object_path IS
    'Storage object key in the gathering-poster bucket (ADR-009: reference to Media '
    'bytes, never the bytes). Set only via attach_gathering_poster; NULL = no poster.';

-- ── 3 · Storage RLS on storage.objects ───────────────────────────────────────
-- RLS is already enabled on storage.objects (Supabase default). We add ONLY policies
-- scoped to this bucket; nothing here widens any other bucket's surface.
--
-- Ownership predicate (write policies): the caller must be the organiser of the
-- gathering whose id is the first path segment. auth.uid() (never current_user) →
-- person → gathering.organiser_id. A path whose first segment is not a gathering the
-- caller organises fails the check, so one organiser cannot write under another's id.

-- 3a · organiser-only direct table SELECT (NOT anon — see READ POSTURE header).
--   Public serve of a known poster is via the bucket's public endpoint and needs no
--   policy; granting anon SELECT here would only enable enumeration of unpublished
--   poster paths. An older permissive `..._public_read` policy is dropped if present.
DROP POLICY IF EXISTS "gathering_poster_public_read" ON storage.objects;
DROP POLICY IF EXISTS "gathering_poster_owner_select" ON storage.objects;
CREATE POLICY "gathering_poster_owner_select"
    ON storage.objects FOR SELECT
    TO authenticated
    USING (
        bucket_id = 'gathering-poster'
        AND EXISTS (
            SELECT 1
              FROM public.gathering g
              JOIN public.person p ON p.id = g.organiser_id
             WHERE p.auth_user_id = auth.uid()
               AND g.id::text = (storage.foldername(name))[1]
        )
    );

-- 3b · organiser-only INSERT (upload). WITH CHECK gates the new row.
DROP POLICY IF EXISTS "gathering_poster_owner_insert" ON storage.objects;
CREATE POLICY "gathering_poster_owner_insert"
    ON storage.objects FOR INSERT
    TO authenticated
    WITH CHECK (
        bucket_id = 'gathering-poster'
        AND EXISTS (
            SELECT 1
              FROM public.gathering g
              JOIN public.person p ON p.id = g.organiser_id
             WHERE p.auth_user_id = auth.uid()
               AND g.id::text = (storage.foldername(name))[1]
        )
    );

-- 3c · organiser-only UPDATE (replace-in-place). Guards both old and new row.
DROP POLICY IF EXISTS "gathering_poster_owner_update" ON storage.objects;
CREATE POLICY "gathering_poster_owner_update"
    ON storage.objects FOR UPDATE
    TO authenticated
    USING (
        bucket_id = 'gathering-poster'
        AND EXISTS (
            SELECT 1
              FROM public.gathering g
              JOIN public.person p ON p.id = g.organiser_id
             WHERE p.auth_user_id = auth.uid()
               AND g.id::text = (storage.foldername(name))[1]
        )
    )
    WITH CHECK (
        bucket_id = 'gathering-poster'
        AND EXISTS (
            SELECT 1
              FROM public.gathering g
              JOIN public.person p ON p.id = g.organiser_id
             WHERE p.auth_user_id = auth.uid()
               AND g.id::text = (storage.foldername(name))[1]
        )
    );

-- 3d · organiser-only DELETE (takedown via the Storage API; ADR-014 human-initiated).
--   Note: storage.protect_delete() still requires the object be removed through the
--   Storage API path, not a raw SQL DELETE — this policy gates WHO, the trigger gates HOW.
DROP POLICY IF EXISTS "gathering_poster_owner_delete" ON storage.objects;
CREATE POLICY "gathering_poster_owner_delete"
    ON storage.objects FOR DELETE
    TO authenticated
    USING (
        bucket_id = 'gathering-poster'
        AND EXISTS (
            SELECT 1
              FROM public.gathering g
              JOIN public.person p ON p.id = g.organiser_id
             WHERE p.auth_user_id = auth.uid()
               AND g.id::text = (storage.foldername(name))[1]
        )
    );
