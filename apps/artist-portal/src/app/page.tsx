"use client";

import { useSession } from "@/lib/session";
import { DashboardHome } from "@/components/DashboardHome";

/**
 * Dashboard home. Guarded + wrapped in {@link AppShell} by AppChrome; here it
 * just reflects the signed-in user into the presentational shell.
 */
export default function HomePage() {
  const { user } = useSession();
  return <DashboardHome username={user?.username} />;
}
