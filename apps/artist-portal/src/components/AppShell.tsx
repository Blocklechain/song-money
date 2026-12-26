"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { type ReactNode } from "react";
import { config } from "@/lib/config";
import { useSession } from "@/lib/session";
import { SECTIONS } from "./nav";
import { ThemeToggle } from "./ThemeToggle";

/**
 * The authenticated portal chrome: top bar + sidebar nav + content well.
 * Rendered by {@link AppChrome} for every signed-in route; the (auth) group is
 * excluded and uses its own centered layout.
 */
export function AppShell({ children }: { children: ReactNode }) {
  const pathname = usePathname();
  const { user, signOut } = useSession();

  return (
    <div className="shell">
      <header className="topbar">
        <div className="topbar__inner">
          <Link href="/" className="brand" aria-label={`${config.siteName} artist portal home`}>
            <span className="brand__mark" aria-hidden="true" />
            <span className="brand__text">
              song.money <span className="brand__sub">Artist Portal</span>
            </span>
          </Link>
          <div className="topbar__right">
            <ThemeToggle />
            {user && (
              <span className="topbar__user" title={user.email}>
                @{user.username}
              </span>
            )}
            <button type="button" className="btn btn--subtle btn--sm" onClick={() => void signOut()}>
              Sign out
            </button>
          </div>
        </div>
      </header>

      <div className="shell__body">
        <nav className="sidebar" aria-label="Portal sections">
          <Link href="/" className={`sidebar__link ${pathname === "/" ? "is-active" : ""}`}>
            <span className="sidebar__glyph" aria-hidden="true">
              ⌂
            </span>
            Dashboard
          </Link>
          {SECTIONS.map((s) => {
            const active = pathname === s.href || pathname.startsWith(`${s.href}/`);
            return (
              <Link
                key={s.href}
                href={s.href}
                className={`sidebar__link ${active ? "is-active" : ""}`}
                aria-current={active ? "page" : undefined}
              >
                <span className="sidebar__glyph" aria-hidden="true">
                  {s.glyph}
                </span>
                {s.label}
              </Link>
            );
          })}
        </nav>

        <main id="main" className="content">
          {children}
        </main>
      </div>
    </div>
  );
}
