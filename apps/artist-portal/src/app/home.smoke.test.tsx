import { describe, expect, it } from "vitest";
import { render, screen } from "@testing-library/react";
import { DashboardHome } from "@/components/DashboardHome";
import { SECTIONS } from "@/components/nav";
import { ApiClient, isSessionExpired } from "@/lib/api";
import { config } from "@/lib/config";
import { isPublicPath, PUBLIC_PATH_PREFIXES } from "@/lib/session";

/**
 * Scaffold smoke test (mirrors apps/leaderboards' home.smoke.test): proves the
 * portal shell renders end-to-end and the shared scaffold primitives the three
 * build agents depend on (nav map, API client, config, route guard) resolve.
 */
describe("artist-portal scaffold smoke", () => {
  it("renders the dashboard shell with a link to every portal section", () => {
    render(<DashboardHome username="rhythmsmith" />);

    // Welcome header reflects the signed-in user.
    expect(screen.getByRole("heading", { level: 1 })).toHaveTextContent(/rhythmsmith/i);

    // One navigable card per section, each labelled by the section.
    const links = screen.getAllByRole("link");
    expect(links).toHaveLength(SECTIONS.length);
    for (const section of SECTIONS) {
      expect(screen.getByText(section.label)).toBeInTheDocument();
      expect(screen.getByRole("link", { name: new RegExp(`Open ${section.label}`, "i") })).toHaveAttribute(
        "href",
        section.href,
      );
    }
  });

  it("renders a generic welcome when no user is signed in", () => {
    render(<DashboardHome />);
    expect(screen.getByRole("heading", { level: 1 })).toHaveTextContent(/welcome to your artist portal/i);
  });

  it("exposes a usable API client + config for the build agents", () => {
    expect(config.apiBaseUrl).toMatch(/^https?:\/\//);
    expect(config.apiBaseUrl.endsWith("/")).toBe(false);

    const client = new ApiClient(() => "token-123");
    expect(client).toBeInstanceOf(ApiClient);

    // Session expiry is epoch-seconds based.
    expect(isSessionExpired({ expires_at: Math.floor(Date.now() / 1000) - 60 })).toBe(true);
    expect(isSessionExpired({ expires_at: Math.floor(Date.now() / 1000) + 3600 })).toBe(false);
  });

  it("route guard treats auth routes as public and the dashboard as protected", () => {
    expect(PUBLIC_PATH_PREFIXES).toContain("/sign-in");
    expect(isPublicPath("/sign-in")).toBe(true);
    expect(isPublicPath("/sign-in?next=%2Fupload")).toBe(false); // query is matched by the caller, not here
    expect(isPublicPath("/recover/step-2")).toBe(true);
    expect(isPublicPath("/")).toBe(false);
    expect(isPublicPath("/analytics")).toBe(false);
  });
});
