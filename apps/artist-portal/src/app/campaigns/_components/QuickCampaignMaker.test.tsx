import { describe, expect, it, vi } from "vitest";
import { fireEvent, screen, waitFor } from "@testing-library/react";
import { QuickCampaignMaker } from "./QuickCampaignMaker";
import { makeFakeGateway, renderWithProviders } from "./test-utils";

const { push } = vi.hoisted(() => ({ push: vi.fn() }));
vi.mock("next/navigation", () => ({
  useRouter: () => ({ push }),
  usePathname: () => "/campaigns/new",
}));

describe("QuickCampaignMaker (SPEC §11)", () => {
  it("renders the guided steps and loads the artist's published songs", async () => {
    const gateway = makeFakeGateway();
    renderWithProviders(<QuickCampaignMaker gateway={gateway} />);

    expect(screen.getByRole("heading", { level: 1 })).toHaveTextContent(/quick campaign/i);
    expect(screen.getByText(/select songs/i)).toBeInTheDocument();
    expect(screen.getByText(/visualizer & palette/i)).toBeInTheDocument();
    expect(screen.getByText(/cost summary/i)).toBeInTheDocument();
    expect(screen.getByTestId("visualizer-preview")).toBeInTheDocument();

    // Only published songs appear in the picker.
    expect(await screen.findByLabelText(/select midnight pulse/i)).toBeInTheDocument();
    expect(gateway.listPublishedSongs).toHaveBeenCalledTimes(1);
  });

  it("shows a zero token cost before publish and blocks publish until valid", async () => {
    renderWithProviders(<QuickCampaignMaker gateway={makeFakeGateway()} />);
    await screen.findByLabelText(/select midnight pulse/i);

    // Cost is shown up front: launching a campaign charges 0 tokens (SPEC §11).
    expect(screen.getByTestId("token-charge")).toHaveTextContent("0");

    // No title / no songs yet → publish disabled.
    expect(screen.getByRole("button", { name: /publish campaign/i })).toBeDisabled();
  });

  it("validates that the end date cannot precede the start date", async () => {
    renderWithProviders(<QuickCampaignMaker gateway={makeFakeGateway()} />);
    await screen.findByLabelText(/select midnight pulse/i);

    fireEvent.change(screen.getByLabelText("Starts"), { target: { value: "2026-05-02T10:00" } });
    fireEvent.change(screen.getByLabelText("Ends"), { target: { value: "2026-05-01T10:00" } });

    expect(screen.getByRole("alert")).toHaveTextContent(/end must not precede its start/i);
    expect(screen.getByRole("button", { name: /publish campaign/i })).toBeDisabled();
  });

  it("submits a parsed QuickCampaignInput and routes to the new campaign on publish", async () => {
    const gateway = makeFakeGateway();
    renderWithProviders(<QuickCampaignMaker gateway={gateway} />);

    fireEvent.click(await screen.findByLabelText(/select midnight pulse/i));
    fireEvent.change(screen.getByLabelText(/campaign title/i), { target: { value: "Midnight EP launch" } });
    // Free-unlock promo for the selected tracks.
    fireEvent.click(screen.getByLabelText(/make every selected track free to unlock/i));
    expect(screen.getByText(/1 of 1 track will be free to unlock/i)).toBeInTheDocument();

    fireEvent.click(screen.getByRole("button", { name: /publish campaign/i }));

    await waitFor(() => expect(gateway.createQuick).toHaveBeenCalledTimes(1));
    const arg = (gateway.createQuick as unknown as { mock: { calls: unknown[][] } }).mock.calls[0]![0] as {
      title: string;
      song_ids: string[];
      publish_mode: string;
      free_unlock_all: boolean;
    };
    expect(arg.title).toBe("Midnight EP launch");
    expect(arg.song_ids).toHaveLength(1);
    expect(arg.publish_mode).toBe("publish");
    expect(arg.free_unlock_all).toBe(true);

    await waitFor(() =>
      expect(push).toHaveBeenCalledWith("/campaigns/cccccccc-cccc-4ccc-8ccc-cccccccccccc"),
    );
  });
});
