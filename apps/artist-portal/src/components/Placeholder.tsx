import type { ReactNode } from "react";
import { Card, CardBody } from "@/components/ui";

/**
 * A clearly-labelled scaffold placeholder. Every route folder ships one so the
 * app builds and navigates; the owning Phase-6 build agent replaces it with the
 * real screen. This is NOT a silent mock — it states plainly that the feature
 * is not yet built (SPEC §24).
 */
export function Placeholder({
  title,
  owner,
  children,
}: {
  title: string;
  owner: string;
  children?: ReactNode;
}) {
  return (
    <div className="placeholder">
      <span className="placeholder__badge">Scaffold placeholder</span>
      <h1 style={{ fontSize: "clamp(1.5rem,4vw,2.1rem)", margin: "0 0 10px" }}>{title}</h1>
      <p className="lede" style={{ marginBottom: 20 }}>
        This screen is not built yet. It is owned by the <strong>{owner}</strong> Phase-6 build
        agent, which replaces this placeholder with the real implementation.
      </p>
      {children && (
        <Card>
          <CardBody>{children}</CardBody>
        </Card>
      )}
    </div>
  );
}
