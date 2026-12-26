import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen } from "@testing-library/react";
import { SessionProvider } from "@/lib/session";
import SignInPage from "./sign-in/page";
import SignUpPage from "./sign-up/page";

// The auth routes use the App Router navigation hooks; stub them so the pages
// render in jsdom without a real router context. (vi.mock is hoisted.)
vi.mock("next/navigation", () => ({
  useRouter: () => ({ replace: vi.fn(), push: vi.fn(), prefetch: vi.fn() }),
  usePathname: () => "/sign-in",
  useSearchParams: () => new URLSearchParams(),
}));

function renderRoute(ui: React.ReactElement) {
  // initialSession=null → unauthenticated, so the pages render their forms and
  // never hit the network on mount.
  return render(<SessionProvider initialSession={null}>{ui}</SessionProvider>);
}

describe("auth routes smoke", () => {
  it("renders the sign-in form with username/email + password", () => {
    renderRoute(<SignInPage />);
    expect(screen.getByRole("heading", { name: /sign in/i })).toBeInTheDocument();
    expect(screen.getByLabelText(/username or email/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/password/i)).toBeInTheDocument();
    // Submit is disabled until both fields are filled.
    expect(screen.getByRole("button", { name: /^sign in$/i })).toBeDisabled();
  });

  it("renders the sign-up form and validates the username format live", () => {
    renderRoute(<SignUpPage />);
    expect(screen.getByRole("heading", { name: /create your account/i })).toBeInTheDocument();
    const username = screen.getByLabelText(/username/i);
    // An invalid username surfaces inline feedback (format/uniqueness seam).
    fireEvent.change(username, { target: { value: "ab" } });
    expect(screen.getByText(/3–30 chars/i)).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /create account/i })).toBeDisabled();
  });
});
