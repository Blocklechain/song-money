"use client";

import "@/components/auth-upload/portal.css";

import { AccountSettings } from "./AccountSettings";
import { useAccountGateway } from "./useAccountGateway";

/**
 * Account & privacy (SPEC §14, §15): terms/privacy acceptance, privacy consent,
 * data export, and account deletion. One account is both player and artist.
 */
export default function AccountPage() {
  const gateway = useAccountGateway();
  return (
    <div className="account-page">
      <header className="page-head">
        <h1 className="page-head__title">Account &amp; privacy</h1>
        <p className="lede">Manage your policies, privacy choices, data export, and account deletion.</p>
      </header>
      <AccountSettings gateway={gateway} />
    </div>
  );
}
