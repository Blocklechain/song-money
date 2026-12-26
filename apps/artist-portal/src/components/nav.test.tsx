import { describe, expect, it } from "vitest";
import { render, screen } from "@testing-library/react";
import { DashboardHome } from "@/components/DashboardHome";
import { SECTIONS } from "@/components/nav";

/**
 * Nav map — Phase-7 reachability (SPEC §14/§15; App Store 5.1.1(v)). The
 * Account & Privacy route (terms/consent, data export, and account DELETION)
 * must be in the portal's single nav source of truth so it renders in the
 * sidebar + dashboard and is reachable; before Phase-7 the /account screens
 * existed but were wired into no nav.
 */
describe("portal nav map — account reachability", () => {
  it("includes an /account section with a label + description", () => {
    const account = SECTIONS.find((s) => s.href === "/account");
    expect(account, "an /account section is in the nav map").toBeDefined();
    expect(account!.label).toBeTruthy();
    expect(account!.description).toMatch(/delet/i);
  });

  it("keeps every section href unique (no clobbered routes)", () => {
    const hrefs = SECTIONS.map((s) => s.href);
    expect(new Set(hrefs).size).toBe(hrefs.length);
  });

  it("renders a navigable Account card in the dashboard", () => {
    render(<DashboardHome username="rhythmsmith" />);
    expect(screen.getByRole("link", { name: /Open Account/i })).toHaveAttribute("href", "/account");
  });
});
