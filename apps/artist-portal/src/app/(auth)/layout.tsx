import type { ReactNode } from "react";
import { config } from "@/lib/config";

/**
 * Layout for unauthenticated auth routes (sign-in / sign-up / recovery). These
 * render OUTSIDE the app shell (AppChrome lets public paths through bare), in a
 * centered card. The auth/upload build agent fills the pages inside this group.
 */
export default function AuthLayout({ children }: { children: ReactNode }) {
  return (
    <div className="auth-screen">
      <div className="auth-card">
        <div className="brand" aria-label={`${config.siteName} artist portal`}>
          <span className="brand__mark" aria-hidden="true" />
          <span className="brand__text">
            song.money <span className="brand__sub">Artist Portal</span>
          </span>
        </div>
        <main id="main">{children}</main>
      </div>
    </div>
  );
}
