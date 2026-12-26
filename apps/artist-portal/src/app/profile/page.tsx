"use client";

import "@/components/auth-upload/portal.css";

import { ProfileManager } from "@/components/auth-upload/ProfileManager";

/**
 * Profile & account (SPEC §14): artist profile edit, account facts, passkeys,
 * and account deletion. One account is both player and artist.
 */
export default function ProfilePage() {
  return (
    <div className="profile-page">
      <header className="page-head">
        <h1 className="page-head__title">Profile &amp; account</h1>
        <p className="lede">Your public artist profile, passkeys, and account settings.</p>
      </header>
      <ProfileManager />
    </div>
  );
}
