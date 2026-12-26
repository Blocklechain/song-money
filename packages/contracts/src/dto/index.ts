/** Phase-1 endpoint request/response DTOs. */
export * from "./auth.js";
export * from "./artist.js";
export * from "./upload.js";
export * from "./songs.js";
export * from "./bulk.js";
export * from "./processing.js";
export * from "./external-links.js";
export * from "./moderation.js";

// Phase-3 endpoint DTOs (catalog & economy).
export * from "./catalog.js";
export * from "./wallet.js";
export * from "./unlocks.js";
export * from "./store.js";
export * from "./entitlements.js";

// Phase-4 endpoint DTOs (ranked sessions, scores, leaderboards).
export * from "./sessions.js";
export * from "./scores.js";
export * from "./leaderboards.js";

// Phase-5 endpoint DTOs (progression, achievements, challenges, award hook).
export * from "./progression.js";

// Phase-6 endpoint DTOs (artist campaigns + analytics).
export * from "./campaign.js";
export * from "./analytics.js";

// Phase-7 endpoint DTOs (account lifecycle + policy/consent; moderation
// extensions are additive within ./moderation.js).
export * from "./account.js";
export * from "./policy.js";
