import "@/components/auth-upload/portal.css";
import { EmailActionForm } from "@/components/auth-upload/EmailActionForm";

export const metadata = { title: "Verify email" };

export default function VerifyEmailPage() {
  return (
    <EmailActionForm
      path="/auth/verify-email/resend"
      title="Resend verification email"
      lede="Enter your account email to receive a new verification link."
      submitLabel="Resend verification"
      successMessage="If that email needs verifying, a new link is on its way."
    />
  );
}
