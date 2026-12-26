-- =============================================================================
-- song.money — 0003_seed.sql
-- Reference / catalog seed data (SPEC §10 economy). Deterministic, idempotent
-- (ON CONFLICT upserts), safe to re-run and safe in production — this is config
-- data, not user data. Prices are in USD cents.
--
-- Economy constants (SPEC §10):
--   * Upload tokens (artists): 10 FREE on account creation; 1 per published
--     song; $1.00 = 1 token.
--   * Unlock tokens (players): 100 FREE on account creation; 1 per unlock;
--     $1.00 = 10 tokens.
--   * Super-Upload: one-time $19.99 bulk-publish entitlement.
--
-- HOW FREE GRANTS ARE ISSUED ONCE PER ACCOUNT
-- -------------------------------------------
-- Free grants are NOT applied by this seed. This table only *defines* them. On
-- account creation the API (service-role) inserts one token_transactions row
-- per free_grant_definitions row, using a DETERMINISTIC idempotency_key:
--
--     'signup_grant:' || kind || ':' || <user_id>
--
-- token_transactions has UNIQUE(idempotency_key), so a retried / duplicated
-- signup can never grant the free tokens twice (exactly-once, SPEC §10). The
-- BEFORE INSERT trigger token_tx_apply() then credits the account's FREE bucket
-- and derives balance_after. Example (service-role):
--
--     insert into token_transactions
--       (user_id, kind, source, reason, delta, balance_after, idempotency_key)
--     select :user_id, g.kind, 'free', 'signup_grant', g.amount, 0,
--            'signup_grant:' || g.kind || ':' || :user_id
--     from free_grant_definitions g where g.active
--     on conflict (idempotency_key) do nothing;
--
-- (balance_after is passed as 0; the trigger overwrites it with the derived
-- bucket balance.)
-- =============================================================================

-- --- Free signup grants (SPEC §10) ------------------------------------------
insert into public.free_grant_definitions (kind, amount, reason, active) values
  ('upload',  10, 'signup_grant', true),   -- 10 free upload tokens on signup
  ('unlock', 100, 'signup_grant', true)    -- 100 free unlock tokens on signup
on conflict (kind, reason) do update
  set amount = excluded.amount,
      active = excluded.active;

-- --- IAP products (SPEC §10; Apple product ids finalized in Phase 3) --------
insert into public.token_products
  (sku, apple_product_id, kind, entitlement, token_amount, price_usd_cents, active) values
  -- Upload tokens: $1.00 = 1 token.
  ('upload_token_1',  'song.money.alienbeing.tokens.upload.1',  'upload', null,   1,  100, true),
  -- Unlock tokens: $1.00 = 10 tokens.
  ('unlock_token_10', 'song.money.alienbeing.tokens.unlock.10', 'unlock', null,  10,  100, true),
  -- Super-Upload: one-time $19.99 bulk-publish entitlement (non-consumable).
  ('super_upload',    'song.money.alienbeing.entitlement.super_upload', null, 'super_upload', null, 1999, true)
on conflict (sku) do update
  set apple_product_id = excluded.apple_product_id,
      kind             = excluded.kind,
      entitlement      = excluded.entitlement,
      token_amount     = excluded.token_amount,
      price_usd_cents  = excluded.price_usd_cents,
      active           = excluded.active,
      updated_at       = now();

-- --- Baseline achievements catalog (SPEC §9; cosmetic/noncompetitive) -------
insert into public.achievements (code, title, description, category) values
  ('first_play',      'First Steps',     'Complete your first song.',                 'milestone'),
  ('first_unlock',    'Collector',       'Unlock your first song.',                   'milestone'),
  ('first_full_combo','Unbroken',        'Land your first full combo.',               'skill'),
  ('first_perfect',   'Flawless',        'Achieve your first perfect play.',          'skill'),
  ('first_s_grade',   'S-Rank',          'Earn your first S grade.',                  'skill'),
  ('first_publish',   'Debut',           'Publish your first song as an artist.',     'artist')
on conflict (code) do update
  set title       = excluded.title,
      description = excluded.description,
      category    = excluded.category;
