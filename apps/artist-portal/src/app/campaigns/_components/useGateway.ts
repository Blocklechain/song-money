"use client";

import { useMemo } from "react";
import { useApi } from "@/lib/session";
import { httpGateway, type CampaignsGateway } from "./gateway";

/**
 * Bind a {@link CampaignsGateway} to the current session's API client. The
 * optional `override` is the render-test seam (mirrors lib/session.tsx's
 * `initialSession`): production always builds the real {@link httpGateway}.
 */
export function useGateway(override?: CampaignsGateway): CampaignsGateway {
  const api = useApi();
  return useMemo(() => override ?? httpGateway(api), [override, api]);
}
