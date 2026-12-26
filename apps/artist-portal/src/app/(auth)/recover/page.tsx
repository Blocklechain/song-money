import "@/components/auth-upload/portal.css";
import { EmailActionForm } from "@/components/auth-upload/EmailActionForm";

export const metadata = { title: "Recover password" };

export default function RecoverPage() {
  return (
    <EmailActionForm
      path="/auth/recover"
      title="Reset your password"
      lede="Enter your account email and we'll send a reset link."
      submitLabel="Send reset link"
      successMessage="If that email has an account, a reset link is on its way."
    />
  );
}
