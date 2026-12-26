"use client";

import { usePathname, useRouter } from "next/navigation";
import { useEffect, type ReactNode } from "react";
import { isPublicPath, useSession } from "@/lib/session";
import { AppShell } from "./AppShell";

/**
 * Route gate + chrome selector (SPEC §16: the server is the authority; this
 * only reflects it).
 *
 * - Public paths ({@link isPublicPath}, e.g. the (auth) group) render bare, so
 *   the auth build agent's centered sign-in layout shows without the app shell.
 * - Every other route requires a session: while loading it shows a spinner;
 *   when unauthenticated it redirects to `/sign-in?next=…`; when authenticated
 *   it wraps the page in {@link AppShell}.
 */
export function AppChrome({ children }: { children: ReactNode }) {
  const pathname = usePathname();
  const router = useRouter();
  const { status } = useSession();
  const publicPath = isPublicPath(pathname);

  useEffect(() => {
    if (!publicPath && status === "unauthenticated") {
      const next = encodeURIComponent(pathname);
      router.replace(`/sign-in?next=${next}`);
    }
  }, [publicPath, status, pathname, router]);

  if (publicPath) return <>{children}</>;

  if (status === "loading") {
    return (
      <div className="gate" role="status" aria-live="polite">
        <span className="gate__spinner" aria-hidden="true" />
        <p>Checking your session…</p>
      </div>
    );
  }

  if (status === "unauthenticated") {
    return (
      <div className="gate" role="status" aria-live="polite">
        <p>Redirecting to sign in…</p>
      </div>
    );
  }

  return <AppShell>{children}</AppShell>;
}
