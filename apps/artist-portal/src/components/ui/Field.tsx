import { forwardRef, useId, type InputHTMLAttributes, type ReactNode, type SelectHTMLAttributes, type TextareaHTMLAttributes } from "react";

function cx(...parts: Array<string | false | undefined>): string {
  return parts.filter(Boolean).join(" ");
}

export interface FieldProps {
  label: ReactNode;
  htmlFor?: string;
  hint?: ReactNode;
  /** A validation error message; sets aria-invalid on the described control. */
  error?: ReactNode;
  required?: boolean;
  children: ReactNode;
}

/**
 * Accessible labelled form row. Wrap an {@link Input}/{@link Textarea}/
 * {@link Select} (or any control) and pass a stable `htmlFor`/id pair, or use
 * the control components which accept `label` directly.
 */
export function Field({ label, htmlFor, hint, error, required, children }: FieldProps) {
  return (
    <div className={cx("field", !!error && "field--error")}>
      <label className="field__label" htmlFor={htmlFor}>
        {label}
        {required && <span className="field__required" aria-hidden="true"> *</span>}
      </label>
      {children}
      {hint && !error && <p className="field__hint">{hint}</p>}
      {error && (
        <p className="field__error" role="alert">
          {error}
        </p>
      )}
    </div>
  );
}

interface ControlExtras {
  label?: ReactNode;
  hint?: ReactNode;
  error?: ReactNode;
}

export const Input = forwardRef<HTMLInputElement, InputHTMLAttributes<HTMLInputElement> & ControlExtras>(
  function Input({ label, hint, error, id, className, required, ...rest }, ref) {
    const autoId = useId();
    const fieldId = id ?? autoId;
    const control = (
      <input
        ref={ref}
        id={fieldId}
        className={cx("input", !!error && "input--error", className)}
        aria-invalid={error ? true : undefined}
        required={required}
        {...rest}
      />
    );
    if (!label) return control;
    return (
      <Field label={label} htmlFor={fieldId} hint={hint} error={error} required={required}>
        {control}
      </Field>
    );
  },
);

export const Textarea = forwardRef<
  HTMLTextAreaElement,
  TextareaHTMLAttributes<HTMLTextAreaElement> & ControlExtras
>(function Textarea({ label, hint, error, id, className, required, ...rest }, ref) {
  const autoId = useId();
  const fieldId = id ?? autoId;
  const control = (
    <textarea
      ref={ref}
      id={fieldId}
      className={cx("input", "textarea", !!error && "input--error", className)}
      aria-invalid={error ? true : undefined}
      required={required}
      {...rest}
    />
  );
  if (!label) return control;
  return (
    <Field label={label} htmlFor={fieldId} hint={hint} error={error} required={required}>
      {control}
    </Field>
  );
});

export const Select = forwardRef<HTMLSelectElement, SelectHTMLAttributes<HTMLSelectElement> & ControlExtras>(
  function Select({ label, hint, error, id, className, required, children, ...rest }, ref) {
    const autoId = useId();
    const fieldId = id ?? autoId;
    const control = (
      <select
        ref={ref}
        id={fieldId}
        className={cx("input", "select", !!error && "input--error", className)}
        aria-invalid={error ? true : undefined}
        required={required}
        {...rest}
      >
        {children}
      </select>
    );
    if (!label) return control;
    return (
      <Field label={label} htmlFor={fieldId} hint={hint} error={error} required={required}>
        {control}
      </Field>
    );
  },
);
