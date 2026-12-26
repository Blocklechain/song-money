import { describe, expect, it } from "vitest";
import { render, screen } from "@testing-library/react";
import { LeaderboardTable } from "./LeaderboardTable";
import { fixtureLeaderboard } from "@/lib/fixtures";

describe("<LeaderboardTable>", () => {
  it("renders ranked rows with formatted scores and player links", () => {
    const board = fixtureLeaderboard({ scope: "global", limit: 5 });
    render(<LeaderboardTable entries={board.entries} showSong />);

    // The top player and their score are shown.
    const top = board.entries[0]!;
    expect(screen.getByText(top.handle)).toBeInTheDocument();
    expect(screen.getByText(top.score.toLocaleString("en-US"))).toBeInTheDocument();

    // Player handle links to the profile page.
    const link = screen.getByRole("link", { name: top.handle });
    expect(link).toHaveAttribute("href", `/players/${top.handle}`);

    // Grade badge is labelled for accessibility.
    expect(screen.getAllByLabelText(`Grade ${top.grade}`).length).toBeGreaterThan(0);
  });

  it("shows an empty state when there are no ranked scores", () => {
    render(<LeaderboardTable entries={[]} />);
    expect(screen.getByText(/no ranked scores yet/i)).toBeInTheDocument();
  });
});
