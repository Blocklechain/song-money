"use client";

/**
 * A top-of-viewport indeterminate progress bar. Build agents wrap an async
 * action with `useLoadingBar().track(promise)` (or call `start()`/`done()`) so
 * long server round-trips (uploads, publishes, analytics queries) show motion.
 */
import { createContext, useCallback, useContext, useMemo, useState, type ReactNode } from "react";

interface LoadingBarContextValue {
  start: () => void;
  done: () => void;
  track: <T>(promise: Promise<T>) => Promise<T>;
  active: boolean;
}

const LoadingBarContext = createContext<LoadingBarContextValue | null>(null);

export function LoadingBarProvider({ children }: { children: ReactNode }) {
  const [count, setCount] = useState(0);

  const start = useCallback(() => setCount((c) => c + 1), []);
  const done = useCallback(() => setCount((c) => Math.max(0, c - 1)), []);
  const track = useCallback(
    async <T,>(promise: Promise<T>): Promise<T> => {
      start();
      try {
        return await promise;
      } finally {
        done();
      }
    },
    [start, done],
  );

  const active = count > 0;
  const value = useMemo(() => ({ start, done, track, active }), [start, done, track, active]);

  return (
    <LoadingBarContext.Provider value={value}>
      <div className={`loading-bar ${active ? "is-active" : ""}`} role="progressbar" aria-hidden={!active}>
        <span className="loading-bar__fill" />
      </div>
      {children}
    </LoadingBarContext.Provider>
  );
}

export function useLoadingBar(): LoadingBarContextValue {
  const ctx = useContext(LoadingBarContext);
  if (!ctx) throw new Error("useLoadingBar must be used within <LoadingBarProvider>");
  return ctx;
}
