/**
 * @songmoney/contracts — THE source of truth for every shape crossing a
 * boundary in song.money Rhythm: the chart format, enums, domain models, and
 * the Phase-1 endpoint DTOs. Zod schemas + inferred TS types. The Godot client
 * and the Python chart-worker consume mirrors of these definitions (SPEC §17).
 */

// Shared primitives + API error envelope.
export * from "./common.js";

// Domain contracts.
export * from "./chart.js";
export * from "./canonical.js";
export * from "./jobs.js";
export * from "./tokens.js";
export * from "./entitlements.js";
export * from "./visualizer.js";
export * from "./visualizer-analysis.js";
export * from "./external-links.js";

// Phase-5 domain contracts (progression, achievements, challenges).
export * from "./progression.js";

// Phase-6 domain contracts (artist campaigns + analytics).
export * from "./campaign.js";
export * from "./analytics.js";

// Endpoint DTOs.
export * from "./dto/index.js";
