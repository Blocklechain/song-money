import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen } from "@testing-library/react";
import { StatusBadge } from "./StatusBadge";
import { PipelineSteps } from "./PipelineSteps";
import { RightsAttestationFields, EMPTY_ATTESTATION } from "./RightsAttestationFields";
import { ExternalLinksEditor } from "./ExternalLinksEditor";
import { VisualizerPicker, DEFAULT_VISUALIZER } from "./VisualizerPicker";

describe("StatusBadge", () => {
  it("renders a human label and tone for a status", () => {
    render(<StatusBadge status="published" />);
    const badge = screen.getByText("Published");
    expect(badge).toHaveAttribute("data-tone", "success");
  });
});

describe("PipelineSteps", () => {
  it("shows the current step out of 15 for an in-progress job", () => {
    render(<PipelineSteps state="audio_analysis" step={8} />);
    expect(screen.getByText("Step 8 of 15")).toBeInTheDocument();
    expect(screen.getByRole("progressbar")).toHaveAttribute("aria-valuenow", String(Math.round((8 / 15) * 100)));
  });

  it("surfaces a failure honestly and offers retry when eligible", () => {
    const onRetry = vi.fn();
    render(
      <PipelineSteps
        state="failed"
        step={null}
        failureReason="transcode_failed"
        retryEligible
        onRetry={onRetry}
      />,
    );
    expect(screen.getByRole("alert")).toHaveTextContent(/no upload token was consumed/i);
    fireEvent.click(screen.getByRole("button", { name: /retry processing/i }));
    expect(onRetry).toHaveBeenCalledOnce();
  });

  it("announces readiness to publish", () => {
    render(<PipelineSteps state="ready_for_publication" step={14} />);
    expect(screen.getByText(/auto-charting complete/i)).toBeInTheDocument();
  });
});

describe("RightsAttestationFields (SPEC §15)", () => {
  it("renders all three mandatory confirmations and reports changes", () => {
    const onChange = vi.fn();
    render(<RightsAttestationFields value={EMPTY_ATTESTATION} onChange={onChange} />);
    const boxes = screen.getAllByRole("checkbox");
    expect(boxes).toHaveLength(3);
    fireEvent.click(boxes[0]!);
    expect(onChange).toHaveBeenCalledWith({ ...EMPTY_ATTESTATION, owns_rights: true });
  });
});

describe("ExternalLinksEditor (SPEC §13)", () => {
  it("detects the provider for a pasted allowlisted URL", () => {
    render(
      <ExternalLinksEditor rows={[{ url: "https://open.spotify.com/track/x" }]} onChange={() => {}} />,
    );
    expect(screen.getByText("spotify")).toBeInTheDocument();
  });

  it("flags a non-allowlisted host inline without crashing", () => {
    render(<ExternalLinksEditor rows={[{ url: "https://evil.example.com/x" }]} onChange={() => {}} />);
    expect(screen.getByText(/not an allowlisted/i)).toBeInTheDocument();
  });

  it("adds a new empty row via the add button", () => {
    const onChange = vi.fn();
    render(<ExternalLinksEditor rows={[]} onChange={onChange} />);
    fireEvent.click(screen.getByRole("button", { name: /add link/i }));
    expect(onChange).toHaveBeenCalledWith([{ url: "" }]);
  });
});

describe("VisualizerPicker (SPEC §7)", () => {
  it("renders all ten visualizer modes and the palette swatches", () => {
    render(<VisualizerPicker value={DEFAULT_VISUALIZER} onChange={() => {}} />);
    const modeSelect = screen.getByLabelText("Visualizer") as HTMLSelectElement;
    expect(modeSelect.querySelectorAll("option")).toHaveLength(10);
    expect(screen.getByLabelText("primary color")).toBeInTheDocument();
  });
});
