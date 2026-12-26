import { describe, expect, it, vi } from "vitest";
import { fireEvent, screen, waitFor } from "@testing-library/react";
import { AdvancedCampaignConsole } from "./AdvancedCampaignConsole";
import { makeFakeGateway, renderWithProviders } from "./test-utils";

const { push } = vi.hoisted(() => ({ push: vi.fn() }));
vi.mock("next/navigation", () => ({
  useRouter: () => ({ push }),
  usePathname: () => "/campaigns/advanced",
}));

type CreateArg = {
  title: string;
  songs: Array<{ song_id: string; position: number; free_unlock: boolean }>;
  goals: unknown[];
  request_featured: boolean;
  publish_mode: string;
};

function createArg(gateway: ReturnType<typeof makeFakeGateway>): CreateArg {
  return (gateway.createAdvanced as unknown as { mock: { calls: unknown[][] } }).mock.calls[0]![0] as CreateArg;
}

describe("AdvancedCampaignConsole (SPEC §11)", () => {
  it("renders the full editor sections and the campaign leaderboard read view", async () => {
    renderWithProviders(<AdvancedCampaignConsole gateway={makeFakeGateway()} />);

    expect(screen.getByRole("heading", { level: 1 })).toHaveTextContent(/advanced console/i);
    expect(screen.getByText("Tracklist")).toBeInTheDocument();
    expect(screen.getByText("Goals")).toBeInTheDocument();
    expect(screen.getByText("Featured placement")).toBeInTheDocument();
    expect(screen.getByText("Campaign visualizer defaults")).toBeInTheDocument();
    expect(screen.getByTestId("campaign-leaderboard")).toBeInTheDocument();

    expect(await screen.findByLabelText(/select midnight pulse/i)).toBeInTheDocument();
  });

  it("builds an ordered tracklist with reordering and submits it to createAdvanced", async () => {
    const gateway = makeFakeGateway();
    renderWithProviders(<AdvancedCampaignConsole gateway={gateway} />);

    fireEvent.click(await screen.findByLabelText(/select midnight pulse/i));
    fireEvent.click(screen.getByLabelText(/select neon drift/i));

    // Reorder: push the first track (Midnight Pulse) below Neon Drift.
    fireEvent.click(screen.getByLabelText(/move midnight pulse down/i));

    fireEvent.change(screen.getByLabelText(/campaign title/i), { target: { value: "Neon Dreams album" } });
    fireEvent.click(screen.getByRole("button", { name: /add goal/i }));
    fireEvent.click(screen.getByLabelText(/request featured placement/i));

    fireEvent.click(screen.getByRole("button", { name: /publish campaign/i }));

    await waitFor(() => expect(gateway.createAdvanced).toHaveBeenCalledTimes(1));
    const arg = createArg(gateway);
    expect(arg.title).toBe("Neon Dreams album");
    expect(arg.songs.map((s) => s.position)).toEqual([0, 1]);
    // Neon Drift was moved to the top.
    expect(arg.songs[0]!.song_id).toBe("bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb");
    expect(arg.goals).toHaveLength(1);
    expect(arg.request_featured).toBe(true);
    expect(arg.publish_mode).toBe("publish");

    await waitFor(() => expect(push).toHaveBeenCalled());
  });

  it("blocks submission when the schedule window is invalid", async () => {
    renderWithProviders(<AdvancedCampaignConsole gateway={makeFakeGateway()} />);
    fireEvent.click(await screen.findByLabelText(/select midnight pulse/i));
    fireEvent.change(screen.getByLabelText(/campaign title/i), { target: { value: "Bad window" } });

    fireEvent.change(screen.getByLabelText("Starts"), { target: { value: "2026-05-10T10:00" } });
    fireEvent.change(screen.getByLabelText("Ends"), { target: { value: "2026-05-01T10:00" } });

    expect(screen.getByText(/end must not precede its start/i)).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /publish campaign/i })).toBeDisabled();
  });
});
