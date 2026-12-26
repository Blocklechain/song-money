/**
 * Upload terms gate (SPEC §15). A mandatory upload requirement is that the
 * uploading artist has accepted the CURRENT Terms + Privacy versions. This wraps
 * the single server-owned acceptance record (account module) so the song
 * create / bulk-upload routes enforce the same gate and re-gate automatically on
 * a policy version bump. Pure delegation + an injectable store for tests.
 */
import { assertTermsAccepted } from "../account/service.js";
import { supabaseAccountStore, type AccountStore } from "../account/store.js";

/** Throw 403 unless the uploading user has accepted every current policy version. */
export async function assertUploadTermsAccepted(
  userId: string,
  store: AccountStore = supabaseAccountStore(),
): Promise<void> {
  await assertTermsAccepted(store, userId);
}
