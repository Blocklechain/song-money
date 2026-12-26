"use client";

import { useRouter } from "next/navigation";
import { useCallback, useEffect, useState } from "react";
import { ArtistProfileResponse, type ArtistProfile } from "@songmoney/contracts";
import {
  Button,
  Card,
  CardBody,
  CardHeader,
  Input,
  Textarea,
  useToast,
} from "@/components/ui";
import { ApiError } from "@/lib/api";
import { useApi, useSession } from "@/lib/session";
import { AccountDeletionResponse } from "./contracts";
import { ExternalLinksEditor, toExternalLinkInputs, type LinkRow } from "./ExternalLinksEditor";
import { PasskeyManager } from "./PasskeyManager";
import { canConfirmDeletion } from "./logic";

/**
 * Artist profile + account settings (SPEC §14). One account is both player and
 * artist. Covers profile edit (incl. pasted Spotify/SoundCloud profile links),
 * email-verification status, passkeys, and account deletion. The server owns
 * identity; this screen only reflects and edits it.
 */
export function ProfileManager() {
  const api = useApi();
  const { user, signOut } = useSession();
  const toast = useToast();
  const router = useRouter();

  const [profile, setProfile] = useState<ArtistProfile | null>(null);
  const [noProfile, setNoProfile] = useState(false);
  const [loadError, setLoadError] = useState<string | null>(null);

  const [displayName, setDisplayName] = useState("");
  const [bio, setBio] = useState("");
  const [linkRows, setLinkRows] = useState<LinkRow[]>([]);
  const [saving, setSaving] = useState(false);

  const [confirmText, setConfirmText] = useState("");
  const [deleting, setDeleting] = useState(false);

  const hydrate = useCallback((p: ArtistProfile) => {
    setProfile(p);
    setDisplayName(p.display_name);
    setBio(p.bio ?? "");
    setLinkRows(p.external_links.map((l) => ({ url: l.url })));
  }, []);

  useEffect(() => {
    let cancelled = false;
    void (async () => {
      try {
        const res = await api.request("/artist/profile", { method: "GET", schema: ArtistProfileResponse });
        if (!cancelled) hydrate(res.profile);
      } catch (err) {
        if (cancelled) return;
        if (err instanceof ApiError && err.status === 404) setNoProfile(true);
        else setLoadError(err instanceof ApiError ? err.message : "Could not load your profile.");
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [api, hydrate]);

  const save = useCallback(async () => {
    setSaving(true);
    try {
      const body = {
        display_name: displayName.trim(),
        bio: bio.trim(),
        external_links: toExternalLinkInputs(linkRows),
      };
      // Create the profile on first save, otherwise patch it.
      const method = noProfile ? "POST" : "PATCH";
      const res = await api.request("/artist/profile", { method, body, schema: ArtistProfileResponse });
      hydrate(res.profile);
      setNoProfile(false);
      toast.show("Profile saved.", { tone: "success" });
    } catch (err) {
      const msg =
        err instanceof ApiError && err.code === "validation_failed"
          ? "One or more links are invalid — only public Spotify/SoundCloud URLs are allowed."
          : err instanceof ApiError
            ? err.message
            : "Could not save your profile.";
      toast.show(msg, { tone: "error" });
    } finally {
      setSaving(false);
    }
  }, [api, displayName, bio, linkRows, noProfile, hydrate, toast]);

  const onDelete = useCallback(async () => {
    if (!user || !canConfirmDeletion(confirmText, user.username)) return;
    setDeleting(true);
    try {
      await api.request("/auth/me", {
        method: "DELETE",
        body: { confirm_username: confirmText },
        schema: AccountDeletionResponse,
      });
      await signOut();
      router.replace("/sign-in");
    } catch (err) {
      toast.show(err instanceof ApiError ? err.message : "Could not delete the account.", { tone: "error" });
      setDeleting(false);
    }
  }, [api, user, confirmText, signOut, router, toast]);

  if (loadError) {
    return (
      <p className="field__error" role="alert">
        {loadError}
      </p>
    );
  }

  return (
    <div className="profile">
      <Card>
        <CardHeader
          title="Artist profile"
          subtitle={noProfile ? "Create your public artist profile." : "Your public artist profile."}
        />
        <CardBody>
          <Input
            label="Display name"
            value={displayName}
            onChange={(e) => setDisplayName(e.target.value)}
            maxLength={60}
            required
          />
          <Textarea
            label="Bio"
            value={bio}
            onChange={(e) => setBio(e.target.value)}
            maxLength={1000}
            rows={4}
          />
          <label className="field__label">Profile links (Spotify / SoundCloud)</label>
          <ExternalLinksEditor rows={linkRows} onChange={setLinkRows} />
          <Button loading={saving} disabled={!displayName.trim()} onClick={save}>
            {noProfile ? "Create profile" : "Save profile"}
          </Button>
        </CardBody>
      </Card>

      <Card>
        <CardHeader title="Account" subtitle="One account is both player and artist." />
        <CardBody>
          {user && (
            <dl className="account-facts">
              <div>
                <dt>Username</dt>
                <dd>@{user.username}</dd>
              </div>
              <div>
                <dt>Email</dt>
                <dd>
                  {user.email}{" "}
                  {user.email_verified ? (
                    <span className="status-badge status-badge--success">Verified</span>
                  ) : (
                    <span className="status-badge status-badge--muted">Unverified</span>
                  )}
                </dd>
              </div>
            </dl>
          )}
          {user && !user.email_verified && (
            <a href="/verify-email" className="btn btn--ghost btn--sm">
              Resend verification email
            </a>
          )}
        </CardBody>
      </Card>

      <PasskeyManager />

      <Card>
        <CardHeader title="Delete account" subtitle="This permanently deletes your account (SPEC §14)." />
        <CardBody>
          <p className="lede">
            Type your username <strong>@{user?.username}</strong> to confirm. This cannot be undone.
          </p>
          <Input
            label="Confirm username"
            aria-label="Confirm username to delete"
            value={confirmText}
            onChange={(e) => setConfirmText(e.target.value)}
          />
          <Button
            variant="danger"
            loading={deleting}
            disabled={!user || !canConfirmDeletion(confirmText, user.username)}
            onClick={onDelete}
          >
            Delete my account
          </Button>
        </CardBody>
      </Card>
    </div>
  );
}
