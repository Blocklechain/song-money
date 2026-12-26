"use client";

import { type ReactNode } from "react";
import { SessionProvider } from "@/lib/session";
import { ThemeProvider } from "@/lib/theme";
import { ToastProvider, LoadingBarProvider } from "@/components/ui";
import { AppChrome } from "./AppChrome";

/**
 * Client provider tree for the whole portal, mounted once by the root layout:
 * theme → loading bar → toasts → session → route gate / chrome.
 */
export function Providers({ children }: { children: ReactNode }) {
  return (
    <ThemeProvider>
      <LoadingBarProvider>
        <ToastProvider>
          <SessionProvider>
            <AppChrome>{children}</AppChrome>
          </SessionProvider>
        </ToastProvider>
      </LoadingBarProvider>
    </ThemeProvider>
  );
}
