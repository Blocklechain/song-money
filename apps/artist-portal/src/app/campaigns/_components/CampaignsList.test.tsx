import { describe, expect, it, vi } from "vitest";
import { screen } from "@testing-library/react";
import type { CampaignSummary } from "@songmoney/contracts";
import { CampaignsList } from "./CampaignsList";
import { makeFakeGateway, renderWithProviders } from "./test-utils";

vi.mock("next/navigation", () => ({
  useRouter: () => ({ push: vi.fn() }),
  usePathname: () => "/campaigns",
}));

const CAMPAIGNS: CampaignSummary[] = [
  {
    id: "11111111-1111-4111-8111-111111111111",
    artist_id: "99999999-9999-4999-8999-999999999999",
    title: "Active EP",
    cover_asset_id: null,
    effective_status: "active",
    featured: true,
    starts_at: "2026-01-01T00:00:00.000Z",
    ends_at: "2026-02-01T00:00:00.000Z",
    track_count: 3,
  },
  {
    id: "22222222-2222-4222-8222-222222222222",
    artist_id: "99999999-9999-4999-8999-999999999999",
    title: "Old Single",
    cover_asset_id: null,
    effective_status: "expired",
    featured: false,
    starts_at: null,
    ends_at: "2025-12-01T00:00:00.000Z",
    track_count: 1,
  },
];

describe("CampaignsList (SPEC §11/§16)", () => {
  it("renders a row per campaign with the SERVER-provided status chip", async () => {
    const gateway = makeFakeGateway({
      listMyCampaigns: vi.fn().mockResolvedValue({ items: CAMPAIGNS, nextCursor: null }),
    });
    renderWithProviders(<CampaignsList gateway={gateway} />);

    expect(await screen.findByText("Active EP")).toBeInTheDocument();
    expect(screen.getByText("Old Single")).toBeInTheDocument();

    // The chip label comes straight from effective_status — not computed here.
    const active = screen.getByText("Active EP").closest("a")!;
    expect(active).toHaveAttribute("href", "/campaigns/11111111-1111-4111-8111-111111111111");
    expect(active.querySelector("[data-status='active']")).not.toBeNull();

    const expired = screen.getByText("Old Single").closest("a")!;
    expect(expired.querySelector("[data-status='expired']")).not.toBeNull();
  });

  it("shows an empty state with entry points when the artist has no campaigns", async () => {
    renderWithProviders(<CampaignsList gateway={makeFakeGateway()} />);
    expect(await screen.findByText(/no campaigns yet/i)).toBeInTheDocument();
    expect(screen.getByRole("link", { name: /new campaign/i })).toHaveAttribute("href", "/campaigns/new");
  });
});
