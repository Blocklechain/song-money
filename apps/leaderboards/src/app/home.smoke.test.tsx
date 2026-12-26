import { describe, expect, it } from "vitest";
import { render, screen } from "@testing-library/react";
import HomePage from "./page";
import { getPlayer, getShare } from "@/lib/api";
import { fixturePlayerHandles, fixtureShareIds } from "@/lib/fixtures";

/**
 * Route smoke test: the home server component renders a ranked board end-to-end
 * through the API layer (in DEV FIXTURES mode), and the data layer resolves the
 * player-profile and shareable-result reads the other routes depend on.
 */
describe("home route (server component) smoke", () => {
  it("renders the global leaderboard with real rows", async () => {
    const ui = await HomePage();
    render(ui);
    expect(screen.getByRole("heading", { name: /top players/i })).toBeInTheDocument();
    expect(screen.getByText(/world's best rhythm runs/i)).toBeInTheDocument();
    // A known fixture player appears somewhere on the page.
    const handle = fixturePlayerHandles()[0]!;
    expect(screen.getAllByText(handle).length).toBeGreaterThan(0);
  });

  it("resolves player and share reads used by the other routes", async () => {
    const player = await getPlayer(fixturePlayerHandles()[0]!);
    expect(player?.handle).toBe(fixturePlayerHandles()[0]);

    const share = await getShare(fixtureShareIds()[0]!);
    expect(share?.score).toBeGreaterThan(0);

    expect(await getPlayer("nobody-here")).toBeNull();
  });
});
