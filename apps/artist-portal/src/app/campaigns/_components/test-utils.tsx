import { render, type RenderResult } from "@testing-library/react";
import { vi } from "vitest";
import type { ReactElement } from "react";
import type { AuthSession, AuthUser } from "@songmoney/contracts";
import { LoadingBarProvider, ToastProvider } from "@/components/ui";
import { SessionProvider } from "@/lib/session";
import type { CampaignsGateway, PortalSong } from "./gateway";

/**
 * Test-only providers for the campaign screens. Seeds SessionProvider with a
 * known session (its `initialSession` seam) so `useApi()` resolves without a
 * network round-trip — the screens are driven by an injected fake gateway, so
 * the real client is never actually called.
 */
const FAKE_USER: AuthUser = {
  user_id: "11111111-1111-4111-8111-111111111111",
  username: "rhythmsmith",
  email: "artist@example.com",
  email_verified: true,
  is_artist: true,
  created_at: "2026-01-01T00:00:00.000Z",
};

const FAKE_SESSION: AuthSession = {
  access_token: "test-token",
  refresh_token: "test-refresh",
  token_type: "bearer",
  expires_at: Math.floor(Date.now() / 1000) + 3600,
};

export function renderWithProviders(ui: ReactElement): RenderResult {
  return render(
    <LoadingBarProvider>
      <ToastProvider>
        <SessionProvider initialSession={{ session: FAKE_SESSION, user: FAKE_USER }}>{ui}</SessionProvider>
      </ToastProvider>
    </LoadingBarProvider>,
  );
}

export const SAMPLE_SONGS: PortalSong[] = [
  {
    song_id: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
    title: "Midnight Pulse",
    status: "published",
    duration_ms: 185000,
    visualizer_mode: "bars",
    visualizer_intensity: "standard",
    published_at: "2026-01-01T00:00:00.000Z",
  },
  {
    song_id: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
    title: "Neon Drift",
    status: "published",
    duration_ms: 203000,
    visualizer_mode: "radial",
    visualizer_intensity: "intense",
    published_at: "2026-01-02T00:00:00.000Z",
  },
];

/** A fake gateway whose methods are vi.fn spies with sensible defaults. */
export function makeFakeGateway(overrides: Partial<CampaignsGateway> = {}): CampaignsGateway {
  const publishResult = {
    campaign: {
      id: "cccccccc-cccc-4ccc-8ccc-cccccccccccc",
      artist_id: FAKE_USER.user_id,
      title: "Untitled",
      description: null,
      cover_asset_id: null,
      starts_at: null,
      ends_at: null,
      visualizer: { mode: null, intensity: null, palette: null },
      free_unlock_window: { starts_at: null, ends_at: null },
      featured: false,
      status: "draft",
      created_at: "2026-02-01T00:00:00.000Z",
      updated_at: "2026-02-01T00:00:00.000Z",
    },
    effective_status: "draft",
    server_time: "2026-02-01T00:00:00.000Z",
    featured_request: null,
  } as Awaited<ReturnType<CampaignsGateway["createQuick"]>>;

  return {
    listPublishedSongs: vi.fn().mockResolvedValue(SAMPLE_SONGS),
    listMyCampaigns: vi.fn().mockResolvedValue({ items: [], nextCursor: null }),
    getCampaign: vi.fn().mockRejectedValue(new Error("not configured")),
    createQuick: vi.fn().mockResolvedValue(publishResult),
    createAdvanced: vi.fn().mockResolvedValue(publishResult),
    updateSchedule: vi.fn().mockResolvedValue(publishResult),
    requestFeatured: vi.fn().mockResolvedValue({
      id: "dddddddd-dddd-4ddd-8ddd-dddddddddddd",
      campaign_id: publishResult.campaign.id,
      artist_id: FAKE_USER.user_id,
      status: "pending",
      note: null,
      decision_note: null,
      requested_at: "2026-02-01T00:00:00.000Z",
      decided_at: null,
      decided_by: null,
    }),
    presignArtwork: vi.fn().mockResolvedValue("eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee"),
    ...overrides,
  };
}
