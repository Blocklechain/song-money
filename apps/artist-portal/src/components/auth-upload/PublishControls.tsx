"use client";

import { useCallback, useEffect, useState } from "react";
import {
  PublishEligibility,
  PublishResult,
  type PublishResult as PublishResultT,
} from "@songmoney/contracts";
import { Button, useToast } from "@/components/ui";
import { ApiError } from "@/lib/api";
import { useApi } from "@/lib/session";

/**
 * Publish a `ready` song (SPEC §10). The server decides eligibility and the
 * token cost: publishing consumes exactly one upload token, once per song; a
 * failed song never reaches here. This reflects the server's eligibility
 * verdict and never grants a publish or mutates a balance client-side.
 */
export function PublishControls({
  songId,
  onPublished,
}: {
  songId: string;
  onPublished?: (result: PublishResultT) => void;
}) {
  const api = useApi();
  const toast = useToast();
  const [eligibility, setEligibility] = useState<PublishEligibility | null>(null);
  const [loading, setLoading] = useState(true);
  const [publishing, setPublishing] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const refresh = useCallback(async () => {
    setLoading(true);
    try {
      const el = await api.request(`/entitlements/publish-eligibility/${songId}`, {
        method: "GET",
        schema: PublishEligibility,
      });
      setEligibility(el);
      setError(null);
    } catch (err) {
      setError(err instanceof ApiError ? err.message : "Could not check publish eligibility.");
    } finally {
      setLoading(false);
    }
  }, [api, songId]);

  useEffect(() => {
    void refresh();
  }, [refresh]);

  const onPublish = useCallback(async () => {
    setPublishing(true);
    try {
      const result = await api.request("/entitlements/publish", {
        method: "POST",
        body: { song_id: songId },
        schema: PublishResult,
      });
      toast.show(
        result.token_consumed ? "Published — 1 upload token spent." : "Published.",
        { tone: "success" },
      );
      onPublished?.(result);
      await refresh();
    } catch (err) {
      const msg =
        err instanceof ApiError && err.code === "unprocessable"
          ? "Not enough upload tokens to publish. Buy more in the iOS app."
          : err instanceof ApiError
            ? err.message
            : "Publishing failed.";
      toast.show(msg, { tone: "error" });
    } finally {
      setPublishing(false);
    }
  }, [api, songId, onPublished, refresh, toast]);

  if (loading) return <p className="lede">Checking publish eligibility…</p>;
  if (error) {
    return (
      <p className="field__error" role="alert">
        {error}
      </p>
    );
  }
  if (!eligibility) return null;

  if (!eligibility.can_publish) {
    return <p className="lede">{eligibility.reason ?? "This song is not ready to publish yet."}</p>;
  }

  const shortTokens = eligibility.requires_token && eligibility.upload_balance.total < 1;

  return (
    <div className="publish-controls">
      <Button onClick={onPublish} loading={publishing} disabled={shortTokens}>
        {eligibility.requires_token ? "Publish (1 upload token)" : "Publish"}
      </Button>
      {eligibility.requires_token && (
        <p className="publish-controls__meta">
          You have {eligibility.upload_balance.total} upload token
          {eligibility.upload_balance.total === 1 ? "" : "s"}.
          {shortTokens && " Buy more in the iOS app to publish."}
        </p>
      )}
    </div>
  );
}
