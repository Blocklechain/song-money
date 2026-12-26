"use client";

import { useMemo } from "react";
import { useApi } from "@/lib/session";
import { httpAccountGateway, type AccountGateway } from "./gateway";

/**
 * Bind an {@link AccountGateway} to the current session's API client. The
 * optional `override` is the render-test seam; production always builds the real
 * {@link httpAccountGateway}.
 */
export function useAccountGateway(override?: AccountGateway): AccountGateway {
  const api = useApi();
  return useMemo(() => override ?? httpAccountGateway(api), [override, api]);
}
